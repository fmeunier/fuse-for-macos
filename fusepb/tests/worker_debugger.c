/* Linked against the same null frontend and core as check-legacy-lifecycle. */
#include "config.h"
#undef NDEBUG
#include <assert.h>
#include <string.h>
#include "fuse.h"
#include "fuse-legacy.h"
#include "memory.h"
#include "machine.h"
#include "WorkerDebugger.h"

void send_worker_display( const worker_debugger_stop *stop );

int
run_worker_debugger( int argc, char **argv )
{
  worker_debugger worker = { 0 };
  worker_debugger_stop first, second, edited, moved, pending;
  fuse_host_operation_result parsed;
  libspectrum_dword before;
  int edge = !strcmp( argv[1], "frame" );

  assert( fuse_legacy_prepare( argc - 1, argv + 1 ) == FUSE_INIT_READY );
  z80.pc.w = 0x8000;
  z80.sp.w = edge ? 0xffff : 0x9000;
  writebyte_internal( z80.sp.w, 0x34 );
  if( !edge ) writebyte_internal( 0x9001, 0x12 );
  z80.iff1 = z80.iff2 = 0;
  z80.af.b.h = 0x42;
  writebyte_internal( 0x8000, edge ? 0xfb : 0x3c ); /* EI or INC A */
  writebyte_internal( 0x8001, 0 );
  if( edge ) tstates = machine_current->timings.tstates_per_frame - 4;
  assert( fuse_host_debugger_break() == FUSE_HOST_OPERATION_OK );
  assert( worker_debugger_turn( &worker, 0, 1 ) == FUSE_RUN_DEBUGGER_STOPPED );
  assert( worker_debugger_park( &worker, &first ) == FUSE_HOST_OPERATION_OK );
  assert( worker.stopped && first.registers.pc.w == 0x8000 );
  assert( first.stack[0] == ( edge ? 0x34 | ( readbyte_internal( 0 ) << 8 ) : 0x1234 ) );
  assert( first.instructions[0].address == 0x8000 && first.instructions[0].text[0] );
  assert( first.instructions[1].address == 0x8001 );
  assert( first.views->page_count && first.views->event_count );
  assert( worker_debugger_command( &worker, first.generation, "break 0x8123 if 1",
            0x8000, &parsed, &edited ) == FUSE_HOST_OPERATION_OK );
  assert( parsed == FUSE_HOST_OPERATION_OK && edited.views->breakpoint_count == 1 );
  assert( worker_debugger_command( &worker, first.generation, "continue",
            0x8000, &parsed, &pending ) == FUSE_HOST_OPERATION_NOT_READY );
  assert( worker.stopped && parsed == FUSE_HOST_OPERATION_NOT_READY );
  assert( worker_debugger_command( &worker, edited.generation, "disassemble 0x8123",
            0x8000, &parsed, &moved ) == FUSE_HOST_OPERATION_OK );
  assert( moved.instructions[0].address == 0x8123 && parsed == FUSE_HOST_OPERATION_OK );
  assert( worker_debugger_park( &worker, &second ) == FUSE_HOST_OPERATION_BUSY );
  before = tstates;
  assert( worker_debugger_turn( &worker, 1, 0 ) == FUSE_RUN_DEBUGGER_STOPPED );
  assert( worker_debugger_turn( &worker, 0, 100 ) == FUSE_RUN_DEBUGGER_STOPPED );
  if( edge ) {
    assert( worker_debugger_command( &worker, moved.generation, "step", 0x8123,
              &parsed, &pending ) == FUSE_HOST_OPERATION_OK );
    assert( parsed == FUSE_HOST_OPERATION_OK );
  } else {
    assert( worker_debugger_resume( &worker, moved.generation, 1 ) == FUSE_HOST_OPERATION_OK );
  }
  assert( !worker.stopped && tstates == before && z80.pc.w == 0x8000 );
  assert( worker_debugger_resume( &worker, first.generation, 0 ) == FUSE_HOST_OPERATION_NOT_READY );
  /* The first scheduled turn can end before the step stop. */
  assert( worker_debugger_turn( &worker, edge, 1 ) == FUSE_RUN_COMPLETED );
  assert( worker_debugger_turn( &worker, 0, 100 ) == FUSE_RUN_DEBUGGER_STOPPED );
  assert( worker_debugger_park( &worker, &second ) == FUSE_HOST_OPERATION_OK );
  assert( second.registers.pc.w == 0x8001 && second.generation != first.generation );
  assert( second.views->breakpoint_count == 1 && !first.views->breakpoint_count );
  assert( second.instructions[0].address == 0x8001 );
  send_worker_display( &second );
  assert( worker_debugger_resume( &worker, first.generation, 0 ) == FUSE_HOST_OPERATION_NOT_READY );
  assert( worker.stopped );
  assert( fuse_host_set_paused( 1 ) == FUSE_HOST_OPERATION_OK );
  assert( worker_debugger_resume( &worker, second.generation, 0 ) == FUSE_HOST_OPERATION_OK );
  assert( !worker.stopped && fuse_run_frame() == FUSE_RUN_PAUSED );
  assert( fuse_host_set_paused( 0 ) == FUSE_HOST_OPERATION_OK );
  assert( fuse_run_tstates( 100 ) == FUSE_RUN_COMPLETED );
  assert( fuse_host_debugger_break() == FUSE_HOST_OPERATION_OK );
  assert( worker_debugger_turn( &worker, 0, 100 ) == FUSE_RUN_DEBUGGER_STOPPED );
  assert( worker_debugger_park( &worker, &pending ) == FUSE_HOST_OPERATION_OK );
  worker_debugger_stop_clear( &pending );
  if( !edge ) {
    /* A failed command must leave a usable stop, not resume execution. */
    assert( worker_debugger_command( &worker, pending.generation, "", 0x8000,
              &parsed, &pending ) == FUSE_HOST_OPERATION_OK );
    assert( parsed == FUSE_HOST_OPERATION_INVALID_ARGUMENT && worker.stopped );
    worker_debugger_stop_clear( &pending );
    assert( worker_debugger_command( &worker, pending.generation,
              "set 0x8100 0x76\nset z80:pc 0x8100\nset z80:sp 0x9000", 0x8100,
              &parsed, &pending ) == FUSE_HOST_OPERATION_OK );
    assert( parsed == FUSE_HOST_OPERATION_OK && pending.registers.pc.w == 0x8100 );
    worker_debugger_stop_clear( &pending );
    /* 1.10.2 bypasses the execute check only at the original stop PC.
       Editing PC therefore stops at the new boundary before executing it. */
    before = tstates;
    assert( worker_debugger_resume( &worker, pending.generation, 1 ) == FUSE_HOST_OPERATION_OK );
    assert( worker_debugger_turn( &worker, 0, 100 ) == FUSE_RUN_DEBUGGER_STOPPED );
    assert( worker_debugger_park( &worker, &pending ) == FUSE_HOST_OPERATION_OK );
    assert( !pending.registers.halted && pending.registers.pc.w == 0x8100 && tstates == before );
    worker_debugger_stop_clear( &pending );
    /* HALT repeats the same opcode address until an interrupt arrives. */
    for( int i = 0; i < 2; i++ ) {
      before = tstates;
      assert( worker_debugger_resume( &worker, pending.generation, 1 ) == FUSE_HOST_OPERATION_OK );
      assert( worker_debugger_turn( &worker, 0, 100 ) == FUSE_RUN_DEBUGGER_STOPPED );
      assert( worker_debugger_park( &worker, &pending ) == FUSE_HOST_OPERATION_OK );
      assert( pending.registers.halted && pending.registers.pc.w == 0x8100 && tstates == before + 4 );
      worker_debugger_stop_clear( &pending );
    }
    assert( fuse_host_nmi() == FUSE_HOST_OPERATION_OK );
    assert( worker_debugger_resume( &worker, pending.generation, 1 ) == FUSE_HOST_OPERATION_OK );
    assert( worker_debugger_turn( &worker, 0, 100 ) == FUSE_RUN_DEBUGGER_STOPPED );
    assert( worker_debugger_park( &worker, &pending ) == FUSE_HOST_OPERATION_OK );
    assert( !pending.registers.halted && pending.registers.pc.w == 0x0066 );
    assert( pending.registers.sp.w == 0x8ffe && pending.stack[0] == 0x8101 );
    worker_debugger_stop_clear( &pending );
  }
  assert( worker_debugger_command( &worker, pending.generation, "exit 0", 0,
            &parsed, &pending ) == FUSE_HOST_OPERATION_EXITING );
  assert( !worker.stopped && parsed == FUSE_HOST_OPERATION_OK );
  fuse_shutdown();
  assert( first.registers.pc.w == 0x8000 && first.registers.af.b.h == 0x42 );
  assert( first.views->pages[0].source && first.views->events[0].name );
  assert( second.views->breakpoints[0].condition[0] );
  assert( ( first.stack[0] & 0xff ) == 0x34 );
  worker_debugger_stop_clear( &edited );
  worker_debugger_stop_clear( &moved );
  worker_debugger_stop_clear( &first );
  worker_debugger_stop_clear( &second );
  return 0;
}
