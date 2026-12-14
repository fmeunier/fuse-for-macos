/* Worker-owned Settings transaction. AppKit receives only the outcome and
   the question, never a settings_info pointer. Keep this state on the paused
   worker until the answer arrives, or discard it on shutdown. */
#ifndef FUSE_COCOA_WORKER_SETTINGS_H
#define FUSE_COCOA_WORKER_SETTINGS_H

#include <string.h>

#include "machine.h"
#include "settings_cocoa.h"

typedef enum {
  WORKER_SETTINGS_NONE,
  WORKER_SETTINGS_RESET,
  WORKER_SETTINGS_SELECT_MACHINE
} worker_settings_question;

typedef struct {
  worker_settings_question question;
  unsigned long generation;
  settings_info *before;
  settings_info *candidate;
} worker_settings_pending;

/* An applied batch and a failed readback are different from a rejected
   batch. Never retry a write just because its readback was unavailable. */
typedef struct {
  fuse_host_operation_result result;
  settings_info *actual; /* Caller releases with fuse_host_free_settings(). */
  int rzx_stop_failed;
} worker_settings_outcome;

static inline void
worker_settings_discard( worker_settings_pending *pending )
{
  fuse_host_free_settings( pending->before );
  fuse_host_free_settings( pending->candidate );
  pending->before = pending->candidate = NULL;
  pending->question = WORKER_SETTINGS_NONE;
}

static inline worker_settings_outcome
worker_settings_finish( worker_settings_pending *pending,
                        fuse_host_operation_result result )
{
  worker_settings_outcome outcome = { result, NULL, 0 };
  worker_settings_discard( pending );
  /* Printer failure can follow a successful settings replacement. FAILED,
     by contrast, is terminal: only release our own copies in that case. */
  if( result == FUSE_HOST_OPERATION_OK || result == FUSE_HOST_OPERATION_MEDIA_ERROR )
    fuse_host_copy_settings( &outcome.actual );
  return outcome;
}

static inline int
worker_settings_known_machine( const char *id )
{
  int i;
  if( !id || !*id ) return 0;
  for( i = 0; i < machine_count; i++ ) {
    if( !strcmp( machine_types[i]->id, id ) ) return 1;
  }
  return 0;
}

static inline worker_settings_outcome
worker_settings_submit( worker_settings_pending *pending,
                        const settings_info *baseline, const settings_info *edited )
{
  fuse_host_operation_result result;
  settings_info *candidate;
  int selecting;

  if( pending->candidate )
    return (worker_settings_outcome){ FUSE_HOST_OPERATION_BUSY, NULL, 0 };
  result = cocoa_build_runtime_candidate( baseline, edited, &candidate );
  if( result != FUSE_HOST_OPERATION_OK ) return worker_settings_finish( pending, result );
  pending->candidate = candidate;

  /* Even a non-resetting host apply can select a machine. Do not let a stale
     stored machine ID turn an unrelated edit into an implicit selection. */
  if( !candidate->start_machine || strcmp( candidate->start_machine, machine_current->id ) )
    return worker_settings_finish( pending, FUSE_HOST_OPERATION_STALE );
  if( !baseline->start_machine || !edited->start_machine )
    return worker_settings_finish( pending, FUSE_HOST_OPERATION_INVALID_ARGUMENT );
  selecting = strcmp( baseline->start_machine, edited->start_machine ) &&
              strcmp( edited->start_machine, machine_current->id );
  if( selecting ) {
    if( !worker_settings_known_machine( edited->start_machine ) )
      return worker_settings_finish( pending, FUSE_HOST_OPERATION_INVALID_ARGUMENT );
    settings_set_string( &candidate->start_machine, edited->start_machine );
  } else {
    result = fuse_host_apply_settings( candidate, 0 );
    if( result != FUSE_HOST_OPERATION_NEEDS_RESET )
      return worker_settings_finish( pending, result );
  }

  result = fuse_host_copy_settings( &pending->before );
  if( result != FUSE_HOST_OPERATION_OK ) return worker_settings_finish( pending, result );
  pending->generation++;
  pending->question = selecting ? WORKER_SETTINGS_SELECT_MACHINE : WORKER_SETTINGS_RESET;
  return (worker_settings_outcome){ FUSE_HOST_OPERATION_NEEDS_RESET, NULL, 0 };
}

/* An answer is single-use. A stale answer must never authorize a different
   machine, a different proposal, or edits made while the prompt was open. */
static inline worker_settings_outcome
worker_settings_reply( worker_settings_pending *pending, unsigned long generation,
                       int approve, int decision_pending, int (*stop_rzx)( void ) )
{
  fuse_host_operation_result result;
  settings_info *live;
  int unchanged, peripherals, rom_only, allow_reset;

  if( pending->question == WORKER_SETTINGS_NONE || generation != pending->generation )
    return (worker_settings_outcome){ FUSE_HOST_OPERATION_STALE, NULL, 0 };
  if( !approve ) return worker_settings_finish( pending, FUSE_HOST_OPERATION_CANCELLED );
  if( decision_pending ) return worker_settings_finish( pending, FUSE_HOST_OPERATION_BUSY );
  result = fuse_host_copy_settings( &live );
  if( result != FUSE_HOST_OPERATION_OK ) return worker_settings_finish( pending, result );
  unchanged = settings_equal( live, pending->before ) &&
              !strcmp( machine_current->id, pending->before->start_machine );
  fuse_host_free_settings( live );
  if( !unchanged ) return worker_settings_finish( pending, FUSE_HOST_OPERATION_STALE );
  if( !worker_settings_known_machine( pending->candidate->start_machine ) ||
      !settings_check_runtime( pending->candidate, 0, &peripherals, &rom_only ) )
    return worker_settings_finish( pending, FUSE_HOST_OPERATION_INVALID_ARGUMENT );

  /* Consume the answer before calling out. Keep candidate occupied so a
     nested submit cannot replace it during RZX teardown or host callbacks. */
  allow_reset = pending->question == WORKER_SETTINGS_RESET;
  pending->question = WORKER_SETTINGS_NONE;
  if( stop_rzx() ) {
    worker_settings_outcome outcome = worker_settings_finish( pending, FUSE_HOST_OPERATION_CANCELLED );
    outcome.rzx_stop_failed = 1;
    return outcome;
  }
  result = fuse_host_apply_settings( pending->candidate, allow_reset );
  return worker_settings_finish( pending, result );
}

#endif
