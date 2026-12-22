#!/usr/bin/env python3
"""Test Cocoa reset ordering and real libspectrum replay diagnostics."""
import pathlib
import subprocess
import tempfile

from test_host_diagnostics import compile_ui, diagnostic_adapter

ROOT = pathlib.Path(__file__).resolve().parents[2]


def function(source, signature):
  start = source.index(signature)
  pos = source.index('{', start)
  depth, end = 1, pos + 1
  while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
  return source[start:end]


PREFIX = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libspectrum.h>
extern libspectrum_error ui_libspectrum_error(libspectrum_error, const char *, va_list);
extern void attach_diagnostics(NSMutableArray *inbox);
extern void cocoa_detach_diagnostics(void);
static int stopped, reset_count, fail_stop, last_hard;
static int rzx_playback, rzx_recording;
static libspectrum_rzx *recording;

static int emit(libspectrum_error error, const char *format, ...) {
  va_list ap; va_start(ap, format); ui_libspectrum_error(error, format, ap); va_end(ap); return 0;
}
static int fuse_host_stop_rzx(void) {
  if(!rzx_recording && !rzx_playback) return 0;
  if(fail_stop) return 1;
  if(rzx_playback) {
    assert(recording);
    libspectrum_rzx_free(recording); recording = NULL; rzx_playback = 0;
  } else {
    rzx_recording = 0;
  }
  stopped++;
  return 0;
}
typedef int fuse_host_operation_result;
enum { FUSE_HOST_RESET_SOFT, FUSE_HOST_RESET_HARD };
static int fuse_exiting;
static int fuse_host_reset(int hard) {
  assert(!rzx_playback && !rzx_recording);
  reset_count++; last_hard = hard; return 0;
}
static _Thread_local NSMutableArray *selectionErrors;
static _Thread_local NSUInteger selectionStart;
enum { FUSE_DIAGNOSTIC_ERROR = 2 };
BOOL cocoa_capture_machine_error(const char *message);
static NSDictionary *pendingEdits;
static struct { unsigned long generation; int question; void *candidate; } pendingSettings;
enum { FUSE_HOST_OPERATION_OK, FUSE_HOST_OPERATION_CANCELLED, FUSE_HOST_OPERATION_STALE,
       FUSE_HOST_OPERATION_NEEDS_RESET, FUSE_HOST_OPERATION_FAILED, FUSE_HOST_OPERATION_BUSY, WORKER_SETTINGS_SELECT_MACHINE };
typedef struct { int result; void *actual; int rzx_stop_failed; } worker_settings_outcome;
static int switches, terminal;
static worker_settings_outcome worker_settings_reply(void *pending, unsigned long generation,
                                                    int approve, int busy, int (*stop)(void)) {
  assert(!busy && generation == pendingSettings.generation);
  if(!approve) return (worker_settings_outcome){ FUSE_HOST_OPERATION_CANCELLED };
  if(stop()) return (worker_settings_outcome){ FUSE_HOST_OPERATION_CANCELLED, NULL, 1 };
  assert(!rzx_playback && !rzx_recording);
  if(terminal) {
    assert(cocoa_capture_machine_error("missing test ROM"));
    return (worker_settings_outcome){ FUSE_HOST_OPERATION_FAILED };
  }
  switches++;
  return (worker_settings_outcome){ FUSE_HOST_OPERATION_OK };
}
static void apply_adapter_edits(NSDictionary *edits) { assert(0); }
static void cocoa_merge_adapter_values(void *actual, NSDictionary *edits) { assert(0); }
static NSDictionary *cocoa_host_preference_values(void *actual) { assert(0); return nil; }
static void fuse_host_free_settings(void *actual) { assert(0); }
@interface TestEmulator : NSObject { @public NSString *machineFailure; NSMutableArray *hostDiagnostics; NSMutableSet *temporaryLaunchKeys; int isPaused, decisionPending; }
- (bycopy NSDictionary *)answerSettings:(unsigned long)generation approve:(BOOL)approve;
- (int)resetMachineHard:(BOOL)hard;
@end
@implementation TestEmulator
- (void)refreshStoppedDebugger { assert(!machineFailure); }
'''

SUFFIX = r'''
@end
static void start_replay(void) {
  libspectrum_snap *snap = NULL;
  libspectrum_byte input = 0x42;
  recording = libspectrum_rzx_alloc(); assert(recording);
  libspectrum_rzx_start_input(recording, 0);
  assert(!libspectrum_rzx_store_frame(recording, 12, 1, &input));
  assert(!libspectrum_rzx_stop_input(recording));
  assert(!libspectrum_rzx_start_playback(recording, 0, &snap));
  assert(libspectrum_rzx_playback_inputs_remaining(recording) == 1);
  rzx_playback = 1;
}
int main(void) {
  @autoreleasepool {
    assert(!libspectrum_init());
    libspectrum_error_function_t old = libspectrum_error_function;
    libspectrum_error_function = ui_libspectrum_error;
    NSMutableArray *inbox = [NSMutableArray array];
    attach_diagnostics(inbox);
    TestEmulator *emulator = [TestEmulator new];
    start_replay();
    assert([emulator resetMachineHard:NO] == FUSE_HOST_OPERATION_BUSY && rzx_playback);
    emulator->isPaused = 1;
    assert([emulator resetMachineHard:NO] == FUSE_HOST_OPERATION_OK);
    assert(stopped == 1 && reset_count == 1 && !last_hard);
    assert(!inbox.count);
    start_replay(); assert([emulator resetMachineHard:YES] == FUSE_HOST_OPERATION_OK);
    assert(stopped == 2 && reset_count == 2 && last_hard);
    assert(!inbox.count);
    start_replay(); fail_stop = 1; assert([emulator resetMachineHard:NO] == FUSE_HOST_OPERATION_CANCELLED);
    assert(rzx_playback && reset_count == 2); fail_stop = 0;
    /* Real library mismatch must still be an error; only the raw detail is
       console-only. This is not the deliberate-reset path above. */
    int finished; libspectrum_snap *snap;
    assert(libspectrum_rzx_playback_frame(recording, &finished, &snap) == LIBSPECTRUM_ERROR_CORRUPT);
    assert(!inbox.count);
    emit(LIBSPECTRUM_ERROR_CORRUPT, "unrelated error %d", 4);
    assert(inbox.count == 1 && [inbox[0][@"message"] isEqual:@"libspectrum: unrelated error 4"]);
    assert([inbox[0][@"level"] intValue] == FUSE_DIAGNOSTIC_ERROR);
    cocoa_detach_diagnostics();
    [emulator resetMachineHard:NO]; assert(!rzx_playback && reset_count == 3);
    rzx_recording = 1; [emulator resetMachineHard:YES];
    assert(!rzx_recording && reset_count == 4 && last_hard);
    fail_stop = 1; rzx_recording = 1; [emulator resetMachineHard:NO];
    assert(rzx_recording && reset_count == 4);
    rzx_recording = 0;
    fail_stop = 0; start_replay();
    emulator->isPaused = 1;
    pendingSettings.generation = 7;
    pendingEdits = [@{} copy];
    [emulator answerSettings:7 approve:NO]; assert(rzx_playback && !switches);
    pendingEdits = [@{} copy];
    [emulator answerSettings:7 approve:YES]; assert(!rzx_playback && switches == 1);
    rzx_recording = 1; fail_stop = 1;
    pendingEdits = [@{} copy];
    NSDictionary *reply = [emulator answerSettings:7 approve:YES];
    assert(rzx_recording && switches == 1 && reply[@"message"]);
    fail_stop = 0; terminal = 1;
    pendingEdits = [@{} copy];
    reply = [emulator answerSettings:7 approve:YES];
    assert([reply[@"result"] intValue] == FUSE_HOST_OPERATION_FAILED);
    assert([emulator->machineFailure containsString:@"missing test ROM"]);
    assert(!cocoa_capture_machine_error("unrelated"));
    [emulator->machineFailure release];
    [emulator release]; libspectrum_error_function = old; libspectrum_end();
  }
  puts("rzx-reset: passed (actual libspectrum mismatch, Cocoa reset ordering)");
  return 0;
}
'''


def main():
  emulator = (ROOT / 'fusepb/models/Emulator.m').read_text()
  source = (PREFIX +
            function(emulator, 'static int\nstop_rzx_before_reset(') + '\n' +
            function(emulator, 'static void\nbegin_settings_errors(') + '\n' +
            function(emulator, 'BOOL\ncocoa_capture_machine_error(') + '\n' +
            function(emulator, '-(NSArray *) finishMachineErrors:') + '\n' +
            function(emulator, '-(BOOL) canPerformPausedOperation') + '\n' +
            function(emulator, '-(NSDictionary *) finishSettings:') + '\n' +
            function(emulator, '-(bycopy NSDictionary *) answerSettings:') + '\n' +
            function(emulator, '-(int) resetMachineHard:') + SUFFIX)
  deps = ROOT / 'fusepb/build/Fuse.build/DerivedSources/deps'
  spectrum = deps / 'libspectrum-prefix'
  with tempfile.TemporaryDirectory(prefix='fuse-rzx-reset-') as directory:
    path = pathlib.Path(directory) / 'test.m'; binary = pathlib.Path(directory) / 'test'
    path.write_text(source)
    # Keep real host types separate from the reset and Settings test doubles.
    adapter = path.with_name('adapter.m')
    adapter.write_text(diagnostic_adapter() + '''
void attach_diagnostics(NSMutableArray *inbox) {
  active = 1;
  diagnostic_inbox = (__bridge void *)inbox;
}
''')
    ui = path.with_name('ui.o')
    compiler = compile_ui(ui, '-g', '-fsanitize=address', '-I' + str(spectrum / 'include'))
    subprocess.run(compiler + [str(path), str(adapter), str(ui), '-Wl,-dead_strip',
                    str(spectrum / 'lib/libspectrum.a'),
                    str(deps / 'libgcrypt-prefix/lib/libgcrypt.a'),
                    str(deps / 'libgpg-error-prefix/lib/libgpg-error.a'),
                    '-liconv', '-lbz2', '-lz', '-framework', 'Foundation',
                    '-o', str(binary)], cwd=ROOT, check=True)
    result = subprocess.run([str(binary)], stderr=subprocess.PIPE, text=True, timeout=20)
    if result.returncode:
      raise RuntimeError(result.stderr)
    mismatch = 'libspectrum: libspectrum_rzx_playback_frame: wrong number of INs in frame '
    if result.stderr.count(mismatch) != 1 or 'expected 1, got 0' not in result.stderr:
      raise RuntimeError(f'Expected exactly one console mismatch: {result.stderr}')


if __name__ == '__main__':
  main()
