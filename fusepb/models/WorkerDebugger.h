/* Worker-only debugger gate. Include config.h first. No AppKit callbacks or
   nested execution: the scheduler supplies the next turn after a resume. */
#ifndef COCOA_WORKER_DEBUGGER_H
#define COCOA_WORKER_DEBUGGER_H

#include "fuse-host-debugger.h"

typedef struct {
  unsigned long long generation;
  int stopped;
} worker_debugger;

enum { WORKER_DEBUGGER_ROWS = 20 };

typedef struct {
  libspectrum_word address;
  char text[40];
} worker_debugger_instruction;

/* The recipient owns views. Do not shallow-copy an owned stop. */
typedef struct {
  unsigned long long generation;
  processor registers;
  libspectrum_word stack[WORKER_DEBUGGER_ROWS]; /* SP first */
  worker_debugger_instruction instructions[WORKER_DEBUGGER_ROWS];
  fuse_debugger_views *views;
} worker_debugger_stop;

static inline void
worker_debugger_stop_clear( worker_debugger_stop *stop )
{
  fuse_debugger_views_free( stop->views );
  stop->views = NULL;
}

/* The host rejects wrapping memory ranges. Split a stack crossing 0xffff,
   including the case where the two bytes of a single word straddle it. */
static inline fuse_host_operation_result
worker_debugger_copy_stack( worker_debugger_stop *stop )
{
  libspectrum_byte bytes[2 * WORKER_DEBUGGER_ROWS];
  size_t sp = stop->registers.sp.w, first = 0x10000 - sp, i;
  fuse_host_operation_result result;

  if( first > sizeof( bytes ) ) first = sizeof( bytes );
  result = fuse_host_copy_memory( sp, first, bytes );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  if( first < sizeof( bytes ) ) {
    result = fuse_host_copy_memory( 0, sizeof( bytes ) - first, bytes + first );
    if( result != FUSE_HOST_OPERATION_OK ) return result;
  }
  for( i = 0; i < WORKER_DEBUGGER_ROWS; i++ )
    stop->stack[i] = bytes[2*i] | ( bytes[2*i+1] << 8 );
  return FUSE_HOST_OPERATION_OK;
}

static inline fuse_host_operation_result
worker_debugger_copy_instructions( worker_debugger_stop *stop,
                                   libspectrum_word address )
{
  size_t i, length;
  fuse_host_operation_result result;

  for( i = 0; i < WORKER_DEBUGGER_ROWS; i++ ) {
    worker_debugger_instruction *row = &stop->instructions[i];
    row->address = address;
    result = fuse_host_debugger_disassemble( address, row->text,
                                             sizeof( row->text ), &length );
    if( result != FUSE_HOST_OPERATION_OK ) return result;
    address += length;
  }
  return FUSE_HOST_OPERATION_OK;
}

/* Startup commands require a host stop, but must run before the first
   opcode. Use a private manual stop, not a published debugger generation.
   The command may itself have continued, stepped or requested exit. */
static inline fuse_host_operation_result
worker_debugger_startup_command( const char *command )
{
  fuse_host_operation_result result;
  fuse_run_result turn;
  if( !command || !*command ) return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  result = fuse_host_debugger_break();
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  turn = fuse_run_tstates( 1 );
  if( turn == FUSE_RUN_EXITING ) return FUSE_HOST_OPERATION_EXITING;
  if( turn != FUSE_RUN_DEBUGGER_STOPPED ) return FUSE_HOST_OPERATION_NOT_READY;
  result = fuse_host_debugger_command( command, NULL );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  result = fuse_host_debugger_continue();
  return result == FUSE_HOST_OPERATION_NOT_READY ? FUSE_HOST_OPERATION_OK : result;
}

/* A parked scheduler returns to its run loop without entering the core. */
static inline fuse_run_result
worker_debugger_turn( const worker_debugger *worker, int frame,
                      unsigned long budget )
{
  if( worker->stopped ) return FUSE_RUN_DEBUGGER_STOPPED;
  return frame ? fuse_run_frame() : fuse_run_tstates( budget );
}

/* Each successful refresh supersedes actions from the previous display. */
static inline fuse_host_operation_result
worker_debugger_snapshot( worker_debugger *worker, worker_debugger_stop *stop,
                          int address )
{
  fuse_host_operation_result result;

  stop->views = NULL;
  result = fuse_host_debugger_copy_registers( &stop->registers );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  result = worker_debugger_copy_stack( stop );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  if( address < 0 ) address = stop->registers.pc.w;
  result = worker_debugger_copy_instructions( stop, address );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  result = fuse_host_debugger_copy_views( &stop->views );
  if( result == FUSE_HOST_OPERATION_OK ) stop->generation = ++worker->generation;
  return result;
}

/* Park even if copying fails. Report that failure instead of spinning. */
static inline fuse_host_operation_result
worker_debugger_park( worker_debugger *worker, worker_debugger_stop *stop )
{
  if( worker->stopped ) return FUSE_HOST_OPERATION_BUSY;
  worker->stopped = 1;
  /* Invalidate the previous stop even if capture fails. */
  ++worker->generation;
  return worker_debugger_snapshot( worker, stop, -1 );
}

/* Command parsing can fail after changing state. Report the parser result
   separately from the resulting stop, resume or exit. OK with stopped set
   transfers a new display; OK with stopped clear means execution resumed. */
static inline fuse_host_operation_result
worker_debugger_command( worker_debugger *worker, unsigned long long generation,
                         const char *command, libspectrum_word top,
                         fuse_host_operation_result *parsed,
                         worker_debugger_stop *next )
{
  int address = -1;
  fuse_host_operation_result result;

  *parsed = FUSE_HOST_OPERATION_NOT_READY;
  if( !worker->stopped || generation != worker->generation ) return *parsed;
  *parsed = fuse_host_debugger_command( command, &address );
  result = worker_debugger_snapshot( worker, next, address < 0 ? top : address );
  if( result == FUSE_HOST_OPERATION_NOT_READY ) {
    worker->stopped = 0;
    return FUSE_HOST_OPERATION_OK;
  }
  if( result == FUSE_HOST_OPERATION_EXITING ) worker->stopped = 0;
  return result;
}

/* A queued click from an earlier stop must not release a later one. Neither
   operation touches Cocoa pause ownership or runs the CPU inline. */
static inline fuse_host_operation_result
worker_debugger_resume( worker_debugger *worker, unsigned long long generation,
                        int step )
{
  fuse_host_operation_result result;

  if( !worker->stopped || generation != worker->generation )
    return FUSE_HOST_OPERATION_NOT_READY;
  result = step ? fuse_host_debugger_step() : fuse_host_debugger_continue();
  if( result == FUSE_HOST_OPERATION_OK ) worker->stopped = 0;
  return result;
}

#endif
