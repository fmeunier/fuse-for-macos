#!/usr/bin/env python3
"""Run Cocoa worker scheduling and pause methods with a real run loop and stub host."""
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]


def method(source, signature):
  start = source.index(signature)
  opening = source.index('{', start)
  end, depth = opening + 1, 1
  while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
  return source[start:end]


PREFIX = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
typedef enum { FUSE_HOST_OPERATION_OK, FUSE_HOST_OPERATION_BUSY,
  FUSE_HOST_OPERATION_FAILED, FUSE_HOST_OPERATION_MEDIA_ERROR } fuse_host_operation_result;
static int core_pauses, stops, starts, busy, host_owned, media_error, fail_resume;
static int fuse_emulation_pause(void) { core_pauses++; return 0; }
static int fuse_emulation_unpause(void) { assert(core_pauses); core_pauses--; return 0; }
static fuse_host_operation_result fuse_host_set_paused(int pause) {
  if(busy) return FUSE_HOST_OPERATION_BUSY;
  if(pause && !host_owned) { host_owned = 1; core_pauses++; }
  if(!pause && host_owned) { host_owned = 0; core_pauses--; }
  if(pause && media_error) return FUSE_HOST_OPERATION_MEDIA_ERROR;
  if(!pause && fail_resume) return FUSE_HOST_OPERATION_FAILED;
  return FUSE_HOST_OPERATION_OK;
}
static int fuse_exiting, sound_enabled, turns, polls, errors, exit_captures;
#define fuse_emulation_paused core_pauses
#define UI_ERROR_ERROR 1
#define ui_error(...) (errors++)
typedef int worker_debugger_stop;
typedef struct { int stopped; } worker_debugger;
static worker_debugger workerDebugger;
static fuse_run_result outcome;
static void ui_joystick_poll(void) { polls++; }
static void cocoa_joystick_clear(void) {}
static fuse_run_result worker_debugger_turn(worker_debugger *worker, BOOL frame, unsigned long budget) {
  assert(!worker->stopped && (frame || budget)); turns++; return outcome;
}
static int worker_debugger_park(worker_debugger *worker, worker_debugger_stop *stop) {
  worker->stopped = 1; *stop = 1; return FUSE_HOST_OPERATION_OK;
}
@interface TestEmulator : NSObject {
@public
  int isPaused;
  BOOL hostPauseOwned, releasePending, decisionPending, audioWaiting, joystickFocused, rollbackPending;
  uint64_t rollbackGeneration;
  id timer, machineFailure, exitPreferences;
  CFAbsoluteTime time;
  double timerInterval;
}
- (void)pause;
- (void)unpause;
- (void)startEmulationTimer;
- (void)stopEmulationTimer;
@end
@implementation TestEmulator
- (id)init { if((self = [super init])) { timer = self; timerInterval = .005; } return self; }
- (id)exitPreferenceSnapshot { return nil; }
- (void)captureTurnExitPreferences { exit_captures++; }
- (void)refreshStoppedDebugger { assert(0); }
- (void)publishDebuggerStop:(worker_debugger_stop *)stop { assert(*stop); }
- (void)stopEmulationTimer { stops++; timer = nil; }
- (void)startEmulationTimer { starts++; timer = self; }
'''
SESSION = r'''
@end
@interface TestSession : NSObject {
@public
  TestEmulator *real_emulator;
  CFRunLoopRef emulator_run_loop;
  BOOL stop_requested;
}
@end
@implementation TestSession
- (BOOL)isEmulatorRunning { return real_emulator != nil; }
'''
SUFFIX = r'''
@end
int main(void) {
  @autoreleasepool {
    TestEmulator *e = [TestEmulator new];
    e->joystickFocused = YES;
    /* A separate core pause must survive the entire Cocoa pause lifetime. */
    core_pauses = 1;
    [e pause]; assert(e->isPaused == 1 && core_pauses == 2 && host_owned && stops == 1);
    [e pause]; assert(e->isPaused == 2 && core_pauses == 2 && stops == 1);
    e->time = 1;
    [e unpause]; assert(e->isPaused == 1 && core_pauses == 2 && starts == 0);
    assert(e->time == 1);
    CFAbsoluteTime resumed = CFAbsoluteTimeGetCurrent();
    [e unpause]; assert(e->isPaused == 0 && core_pauses == 1 && starts == 1 && !host_owned);
    assert(e->time >= resumed);
    core_pauses = 0;
    /* STARTING/RUNNING host rejection retains legacy nested semantics. */
    busy = 1; [e pause]; [e pause];
    assert(e->isPaused == 2 && core_pauses == 1 && !host_owned);
    [e unpause]; [e unpause]; assert(!core_pauses && !e->isPaused);
    busy = 0; media_error = 1; [e pause];
    assert(e->hostPauseOwned && host_owned && core_pauses == 1);
    /* A busy release keeps ownership and does not rearm the timer. */
    busy = 1; int previous_starts = starts; [e unpause];
    assert(e->isPaused == 1 && core_pauses == 1 && starts == previous_starts);
    /* A live source lets the owner loop wait even with its timer stopped. */
    NSPort *port = [NSMachPort port];
    [[NSRunLoop currentRunLoop] addPort:port forMode:NSDefaultRunLoopMode];
    [e serviceWorkerTurn]; assert(e->releasePending && !e->timer);
    busy = 0; fail_resume = 1; [e serviceWorkerTurn];
    assert(!e->isPaused && !core_pauses && !host_owned && starts == previous_starts + 1);
    /* Spurious unpause is harmless and cannot release another owner. */
    core_pauses = 1; [e unpause]; assert(core_pauses == 1);
    core_pauses = 0; fail_resume = media_error = 0;
    [e pause]; busy = 1; [e unpause]; [e pause]; busy = 0;
    assert(!e->releasePending && e->isPaused == 1 && core_pauses == 1);
    [e unpause]; assert(!e->isPaused && !core_pauses);

    sound_enabled = 1; outcome = FUSE_RUN_BUSY;
    [e serviceWorkerTurn]; assert(turns == 1 && e->audioWaiting);
    outcome = FUSE_RUN_COMPLETED;
    [e serviceWorkerTurn]; assert(turns == 2 && !e->audioWaiting);
    outcome = FUSE_RUN_PAUSED;
    assert(![e runWorkerFrame:YES budget:0]); core_pauses = 1;
    [e serviceWorkerTurn]; assert(turns == 3 && polls == 3);
    core_pauses = 0; outcome = FUSE_RUN_INTERRUPTED; e->time = 0;
    assert(![e runWorkerFrame:NO budget:100] && e->time > 0 && turns == 4);
    outcome = FUSE_RUN_NEEDS_DECISION;
    [e serviceWorkerTurn]; assert(e->decisionPending && !e->timer);
    for(int i = 0; i < 10; i++) assert(![e runWorkerFrame:NO budget:10]);
    assert(turns == 5 && polls == 5);
    [e resolveMediaDecision:^BOOL{ return NO; }];
    assert(e->decisionPending && !e->timer);
    outcome = FUSE_RUN_COMPLETED;
    TestSession *session = [TestSession new];
    session->real_emulator = e;
    CFRunLoopRef owner = CFRunLoopGetCurrent();
    session->emulator_run_loop = owner;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
      [session submitMediaDecision:^BOOL{
        assert(CFRunLoopGetCurrent() == owner);
        return YES;
      }];
    });
    [e serviceWorkerTurn]; assert(!e->decisionPending && e->timer && turns == 6);
    [session release];
    int previous_polls = polls;
    e->joystickFocused = NO;
    assert([e runWorkerFrame:NO budget:100] && polls == previous_polls);
    e->joystickFocused = YES;
    assert([e runWorkerFrame:YES budget:0] && polls == previous_polls + 1);
    outcome = FUSE_RUN_DEBUGGER_STOPPED;
    assert(![e runWorkerFrame:YES budget:0] && workerDebugger.stopped && !e->timer);
    workerDebugger.stopped = 0;
    fuse_run_result terminal[] = {FUSE_RUN_EXITING, FUSE_RUN_NOT_READY, FUSE_RUN_INVALID_ARGUMENT};
    for(int i = 0; i < 3; i++) {
      outcome = terminal[i]; fuse_exiting = 0; int before = turns;
      assert(![e runWorkerFrame:YES budget:0] && fuse_exiting);
      assert(![e runWorkerFrame:YES budget:0] && turns == before + 1);
    }
    assert(errors == 2 && exit_captures == 1);
    fuse_exiting = 0; outcome = FUSE_RUN_NEEDS_DECISION;
    assert(![e runWorkerFrame:YES budget:0]); int before = turns;
    CFRunLoopPerformBlock(CFRunLoopGetCurrent(), kCFRunLoopDefaultMode, ^{
      [e stop]; CFRunLoopStop(CFRunLoopGetCurrent());
    });
    [e serviceWorkerTurn];
    [e resolveMediaDecision:^BOOL{ assert(0); return YES; }];
    assert(fuse_exiting && turns == before && !core_pauses && !e->timer);
    [port invalidate];
    [e release];
  }
  puts("worker-pause: passed (nested ownership, deferred release, turns, decisions and shutdown)");
  return 0;
}
'''


def main():
  source = (ROOT / 'fusepb/models/Emulator.m').read_text()
  header = (ROOT / 'fusepb/deps/fuse/fuse-host.h').read_text()
  enum = header[header.index('typedef enum fuse_run_result'):header.index('} fuse_run_result;')] + '} fuse_run_result;\n'
  signatures = ('-(void) pause\n', '-(void) unpause\n', '-(void) stop\n',
                '-(void) resolveMediaDecision:', '-(BOOL) runWorkerFrame:',
                '-(BOOL) audioTurnReady\n', '-(void) serviceWorkerTurn\n')
  session = (ROOT / 'fusepb/models/EmulationSessionController.m').read_text()
  harness = enum + PREFIX + '\n'.join(method(source, s) for s in signatures)
  harness += SESSION + method(session, '-(void) submitMediaDecision:') + SUFFIX
  with tempfile.TemporaryDirectory(prefix='fuse-worker-pause-') as directory:
    path = pathlib.Path(directory) / 'test.m'
    binary = pathlib.Path(directory) / 'test'
    path.write_text(harness)
    subprocess.run(['xcrun', 'clang', '-Wall', '-Wextra', '-Werror',
                    '-framework', 'Foundation', str(path), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == '__main__':
  main()
