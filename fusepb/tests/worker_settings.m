/* Exercise the Deployment fuse-config.o transaction, not a replica. Simulate
   engine admission, peripherals and media so no live device is touched. */
#include <config.h>
#import <Cocoa/Cocoa.h>
#include <assert.h>
#include "fuse-engine.h"
#include "WorkerSettings.h"

static fuse_machine_info model48 = { .id = "48" }, model128 = { .id = "128" };
static fuse_machine_info *models[] = { &model48, &model128 };
fuse_machine_info **machine_types = models;
fuse_machine_info *machine_current = &model48;
int machine_count = 2;

static int operations, active, paused, stops, resets, selections, opens, closes;
static int stop_error, printer_error, reset_error, failed;
static worker_settings_pending *answering;
static fuse_decision_owner decision;

fuse_decision_owner fuse_engine_pending_decision( void ) { return decision; }
void fuse_engine_begin_operation( void ) { assert( !active && !failed ); active = 1; operations++; }
void fuse_engine_end_operation( void ) { assert( active ); active = 0; }
fuse_host_operation_result fuse_engine_end_machine_operation( int error )
{
  fuse_engine_end_operation();
  failed = error;
  return error ? FUSE_HOST_OPERATION_FAILED : FUSE_HOST_OPERATION_OK;
}
int fuse_emulation_pause( void ) { assert( active ); paused++; return 0; }
int fuse_emulation_unpause( void ) { assert( paused == 1 ); paused--; return 0; }
int periph_postcheck( void ) { assert( active && !paused ); return settings_current.interface1; }
int periph_update( void ) { assert( active && paused ); return settings_current.interface1; }
int machine_reset( int hard )
{
  assert( hard && active && paused && stops > resets + selections );
  resets++;
  return reset_error;
}
int machine_select_id( const char *name )
{
  assert( active && paused && stops > resets + selections && !strcmp( name, "128" ) );
  selections++;
  machine_current = &model128;
  return 0;
}
void printer_close_output( int graphics )
{
  assert( !graphics && !strcmp( settings_current.printer_text_filename, "printout.txt" ) );
  closes++;
}
int printer_open_output( int graphics )
{
  assert( !graphics && !strcmp( settings_current.printer_text_filename, "/bad.txt" ) );
  opens++;
  return printer_error;
}
static int stop_rzx( void )
{
  assert( !active && !paused && !failed );
  assert( worker_settings_reply( answering, answering->generation, 1, 0, stop_rzx ).result ==
          FUSE_HOST_OPERATION_STALE );
  assert( worker_settings_submit( answering, NULL, NULL ).result == FUSE_HOST_OPERATION_BUSY );
  if( stop_error ) return 1;
  stops++;
  return 0;
}

void
probe_worker_settings( void )
{
  worker_settings_pending pending = { 0 };
  worker_settings_outcome out;
  settings_info baseline = { 0 }, edited = { 0 };
  unsigned long previous;
  int attempts;

  assert( ![NSThread isMainThread] );
  answering = &pending;
  settings_copy( &baseline, &settings_current );
  settings_copy( &edited, &baseline );
  settings_set_string( settings_get_rom_setting( &edited, 1, 0 ), "/next-load.rom" );
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_OK && out.actual );
  assert( !strcmp( *settings_get_rom_setting( out.actual, 1, 0 ), "/next-load.rom" ) && !stops && !resets );
  fuse_host_free_settings( out.actual );
  settings_replace( &baseline, &settings_current );

  edited.interface1 = 1;
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_NEEDS_RESET && !out.actual );
  assert( pending.question == WORKER_SETTINGS_RESET && settings_equal( &settings_current, &baseline ) );
  previous = pending.generation;
  out = worker_settings_reply( &pending, previous, 0, 0, stop_rzx );
  assert( out.result == FUSE_HOST_OPERATION_CANCELLED && !stops && !pending.candidate );
  assert( settings_equal( &settings_current, &baseline ) );

  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_NEEDS_RESET );
  out = worker_settings_reply( &pending, previous, 1, 0, stop_rzx );
  assert( out.result == FUSE_HOST_OPERATION_STALE && pending.candidate && !stops );
  settings_current.emulation_speed++;
  out = worker_settings_reply( &pending, pending.generation, 1, 0, stop_rzx );
  assert( out.result == FUSE_HOST_OPERATION_STALE && !stops && !pending.candidate );
  settings_current.emulation_speed--;

  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_NEEDS_RESET );
  out = worker_settings_reply( &pending, pending.generation, 1, 1, stop_rzx );
  assert( out.result == FUSE_HOST_OPERATION_BUSY && !stops );
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_NEEDS_RESET );
  stop_error = 1;
  out = worker_settings_reply( &pending, pending.generation, 1, 0, stop_rzx );
  assert( out.rzx_stop_failed && !resets && !settings_current.interface1 );
  stop_error = 0;
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_NEEDS_RESET );
  out = worker_settings_reply( &pending, pending.generation, 1, 0, stop_rzx );
  assert( out.result == FUSE_HOST_OPERATION_OK && out.actual->interface1 && resets == 1 && stops == 1 );
  fuse_host_free_settings( out.actual );
  settings_replace( &baseline, &settings_current );

  attempts = operations;
  settings_set_string( &edited.start_machine, "invalid" );
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_INVALID_ARGUMENT && operations == attempts );
  settings_set_string( &edited.start_machine, "128" );
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_NEEDS_RESET && operations == attempts );
  assert( pending.question == WORKER_SETTINGS_SELECT_MACHINE && !selections );
  out = worker_settings_reply( &pending, pending.generation, 0, 0, stop_rzx );
  assert( out.result == FUSE_HOST_OPERATION_CANCELLED && operations == attempts && stops == 1 );
  assert( machine_current == &model48 && settings_equal( &baseline, &settings_current ) );
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_NEEDS_RESET && operations == attempts );
  out = worker_settings_reply( &pending, pending.generation, 1, 0, stop_rzx );
  assert( out.result == FUSE_HOST_OPERATION_OK && selections == 1 && stops == 2 && resets == 1 );
  assert( !strcmp( out.actual->start_machine, "128" ) );
  fuse_host_free_settings( out.actual );
  settings_replace( &baseline, &settings_current );

  printer_error = 1;
  settings_set_string( &edited.printer_text_filename, "/bad.txt" );
  edited.emulation_speed = 151;
  decision = FUSE_DECISION_TAPE;
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_BUSY && !opens && !closes && !out.actual );
  decision = FUSE_DECISION_NONE;
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_MEDIA_ERROR && opens == 1 && closes == 1 );
  assert( out.actual->emulation_speed == 151 && settings_equal( &settings_current, out.actual ) );
  fuse_host_free_settings( out.actual );

  /* Force a terminal reset. No readback or second apply is allowed. */
  settings_current.interface1 = 0;
  settings_replace( &baseline, &settings_current );
  reset_error = 1;
  out = worker_settings_submit( &pending, &baseline, &edited );
  assert( out.result == FUSE_HOST_OPERATION_NEEDS_RESET );
  out = worker_settings_reply( &pending, pending.generation, 1, 0, stop_rzx );
  assert( out.result == FUSE_HOST_OPERATION_FAILED && failed && !out.actual );
  assert( !pending.before && !pending.candidate && !active && !paused && resets == 2 );
  answering = NULL;
  settings_free( &edited );
  settings_free( &baseline );
  puts( "worker-settings: cancellation, reset, selection, RZX ordering, printer failure and terminal failure passed" );
}
