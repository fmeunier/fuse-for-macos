#!/usr/bin/env python3
"""Exercise actual Cocoa pause methods against host/legacy ownership stubs."""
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
@interface TestEmulator : NSObject { @public int isPaused; BOOL hostPauseOwned; id timer; }
- (void)pause;
- (void)unpause;
- (void)startEmulationTimer;
- (void)stopEmulationTimer;
@end
@implementation TestEmulator
- (id)init { if((self = [super init])) timer = self; return self; }
- (void)stopEmulationTimer { stops++; timer = nil; }
- (void)startEmulationTimer { starts++; timer = self; }
'''
SUFFIX = r'''
@end
int main(void) {
  @autoreleasepool {
    TestEmulator *e = [TestEmulator new];
    /* A separate core pause must survive the entire Cocoa pause lifetime. */
    core_pauses = 1;
    [e pause]; assert(e->isPaused == 1 && core_pauses == 2 && host_owned && stops == 1);
    [e pause]; assert(e->isPaused == 2 && core_pauses == 2 && stops == 1);
    [e unpause]; assert(e->isPaused == 1 && core_pauses == 2 && starts == 0);
    [e unpause]; assert(e->isPaused == 0 && core_pauses == 1 && starts == 1 && !host_owned);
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
    busy = 0; fail_resume = 1; [e unpause];
    assert(!e->isPaused && !core_pauses && !host_owned && starts == previous_starts + 1);
    /* Spurious unpause is harmless and cannot release another owner. */
    core_pauses = 1; [e unpause]; assert(core_pauses == 1);
    [e release];
  }
  puts("worker-pause: passed (host aggregation, fallback and nested ownership)");
  return 0;
}
'''


def main():
  source = (ROOT / 'fusepb/models/Emulator.m').read_text()
  harness = PREFIX + method(source, '-(void) pause\n') + '\n' + method(source, '-(void) unpause\n') + SUFFIX
  with tempfile.TemporaryDirectory(prefix='fuse-worker-pause-') as directory:
    path = pathlib.Path(directory) / 'test.m'
    binary = pathlib.Path(directory) / 'test'
    path.write_text(harness)
    subprocess.run(['xcrun', 'clang', '-Wall', '-Wextra', '-Werror',
                    '-framework', 'Foundation', str(path), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == '__main__':
  main()
