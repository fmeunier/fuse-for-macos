/* HostStartupActions.h: worker-owned launch inputs, separate from settings. */
#ifndef FUSE_COCOA_HOST_STARTUP_ACTIONS_H
#define FUSE_COCOA_HOST_STARTUP_ACTIONS_H

#include "fuse-host.h"
#include "settings.h"

/* In legacy execution order: Interface 1 endpoints, do_start_files(), then
   the debugger command. Keep the inventory aligned with the bulk validator. */
#define COCOA_STARTUP_THROUGH_SNAPSHOT(X) \
  X( RS232_RX, rs232_rx ) \
  X( RS232_TX, rs232_tx ) \
  X( SNET, snet ) \
  X( PLUS3, plus3disk_file ) \
  X( PLUSD, plusddisk_file ) \
  X( DIDAKTIK, didaktik80disk_file ) \
  X( DISCIPLE, discipledisk_file ) \
  X( OPUS, opusdisk_file ) \
  X( BETA, betadisk_file ) \
  X( DOCK, dck_file ) \
  X( IF2, if2_file ) \
  X( SNAPSHOT, snapshot )

#define COCOA_STARTUP_AFTER_SNAPSHOT(X) \
  X( TAPE, tape_file ) \
  X( MDR1, mdr_file ) \
  X( MDR2, mdr_file2 ) \
  X( MDR3, mdr_file3 ) \
  X( MDR4, mdr_file4 ) \
  X( MDR5, mdr_file5 ) \
  X( MDR6, mdr_file6 ) \
  X( MDR7, mdr_file7 ) \
  X( MDR8, mdr_file8 ) \
  X( SIMPLEIDE_MASTER, simpleide_master_file ) \
  X( SIMPLEIDE_SLAVE, simpleide_slave_file ) \
  X( ZXATASP_MASTER, zxatasp_master_file ) \
  X( ZXATASP_SLAVE, zxatasp_slave_file ) \
  X( ZXCF, zxcf_pri_file ) \
  X( DIVIDE_MASTER, divide_master_file ) \
  X( DIVIDE_SLAVE, divide_slave_file ) \
  X( DIVMMC, divmmc_file ) \
  X( ZXMMC, zxmmc_file ) \
  X( PLAYBACK, playback_file ) \
  X( RECORD, record_file ) \
  X( DEBUGGER, debugger_command )

#define COCOA_STARTUP_FIELDS(X) \
  COCOA_STARTUP_THROUGH_SNAPSHOT(X) \
  COCOA_STARTUP_AFTER_SNAPSHOT(X)

#define STARTUP_KIND( kind, field ) COCOA_START_##kind,
typedef enum {
  COCOA_STARTUP_THROUGH_SNAPSHOT( STARTUP_KIND )
  COCOA_START_SCREEN, /* Finder-only, after the snapshot selects its machine. */
  COCOA_STARTUP_AFTER_SNAPSHOT( STARTUP_KIND )
  COCOA_START_COUNT
} cocoa_startup_kind;
#undef STARTUP_KIND

typedef struct {
  char *argument[COCOA_START_COUNT];
  int ignored[COCOA_START_COUNT]; /* Retain conflicts for caller diagnostics. */
  cocoa_startup_kind cursor;
  int active;
  fuse_screenshot_format screen_format;
  int automatic_zxcf; /* Untyped hard disk with no active controller. */
  fuse_media_decision_id pending;
  fuse_host_operation_result error;
} cocoa_startup_actions;

static inline void
cocoa_startup_conflicts( cocoa_startup_actions *actions )
{
  char **arg = actions->argument;
  int disk = arg[COCOA_START_BETA] || arg[COCOA_START_PLUS3];
  actions->ignored[COCOA_START_RECORD] = arg[COCOA_START_PLAYBACK] && arg[COCOA_START_RECORD];
  actions->ignored[COCOA_START_PLUS3] = arg[COCOA_START_BETA] && arg[COCOA_START_PLUS3];
  actions->ignored[COCOA_START_DOCK] = disk && arg[COCOA_START_DOCK];
  actions->ignored[COCOA_START_IF2] = disk && arg[COCOA_START_IF2];
}

/* Move strings out of a detached launch copy. Never mutate the native
   preferences record. Even an empty string must become NULL before prepare. */
static inline cocoa_startup_actions
cocoa_extract_startup_actions( settings_info *host )
{
  cocoa_startup_actions actions = { 0 };
#define MOVE_ACTION( kind, field ) \
  actions.argument[COCOA_START_##kind] = host->field; \
  host->field = NULL;
  COCOA_STARTUP_FIELDS( MOVE_ACTION )
#undef MOVE_ACTION
  cocoa_startup_conflicts( &actions );
  return actions;
}

static inline void
cocoa_discard_startup_actions( cocoa_startup_actions *actions )
{
  size_t i;
  for( i = 0; i < COCOA_START_COUNT; i++ ) {
    if( actions->argument[i] ) libspectrum_free( actions->argument[i] );
  }
  *actions = (cocoa_startup_actions){ 0 };
}

/* Reserve before calling out. The caller must distinguish blocked/failed
   from completion (cursor == COUNT) and keep any full media request alive. */
static inline const char *
cocoa_begin_startup_action( cocoa_startup_actions *actions )
{
  if( actions->active || actions->error != FUSE_HOST_OPERATION_OK ) return NULL;
  while( actions->cursor < COCOA_START_COUNT ) {
    if( actions->argument[actions->cursor] && !actions->ignored[actions->cursor] ) {
      actions->active = 1;
      return actions->argument[actions->cursor];
    }
    actions->cursor++;
  }
  return NULL;
}

/* Report an initial result (id zero) or a consumed decision. A follow-up
   question stays on this action. Never retry a partially applied failure. */
static inline int
cocoa_finish_startup_action( cocoa_startup_actions *actions, fuse_media_decision_id id,
                             fuse_host_operation_result result, fuse_media_decision_id next )
{
  if( !actions->active || id != actions->pending ||
      ( result == FUSE_HOST_OPERATION_NEEDS_DECISION ) != ( next != 0 ) ||
      ( next && next == id ) ) return 1;
  actions->pending = next;
  if( !next ) {
    actions->active = 0;
    if( result == FUSE_HOST_OPERATION_OK ) actions->cursor++;
    else actions->error = result;
  }
  return 0;
}

#endif
