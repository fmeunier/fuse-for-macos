#!/usr/bin/env python3
"""Exercise Fuse ui.c and the Cocoa diagnostic tap during a simulated session."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


PREFIX = r'''
#include <config.h>
#import "HostDiagnostics.h"
#include "automation/automation.h"
#include <assert.h>
const char *fuse_progname = "diagnostics";
static int fail, active, closed;
int fuse_host_resources_active(void) { return active; }
void fuse_engine_notify_diagnostic(fuse_diagnostic_level level, const char *message) {}
int ui_error_specific(ui_error_level level, const char *message) { assert(0); return 1; }
static int acquire(void *context, const char *name, fuse_host_rom *rom) { return 1; }
void fuse_shutdown(void) {
  ui_error(UI_ERROR_INFO, "cleanup");
  active = 0;
  closed = 1;
}
fuse_init_result fuse_host_prepare_settings(const settings_info *settings,
                                            const fuse_host_resources *resources) {
  if(closed) return FUSE_INIT_CLOSED;
  if(active) return FUSE_INIT_BUSY;
  if(settings->snapshot) return FUSE_INIT_INVALID_ARGUMENT;
  ui_error_console(UI_ERROR_INFO, "before resources");
  active = 1;
  char message[] = "startup";
  ui_error(UI_ERROR_WARNING, "%s", message);
  message[0] = 'X';
  if(fail) fuse_shutdown();
  return fail ? FUSE_INIT_FAILED : FUSE_INIT_READY;
}
'''
TEST = r'''
static int delivered;
int main(int argc, char **argv) {
  @autoreleasepool {
    fail = argc > 1;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      @autoreleasepool {
        NSMutableArray *inbox = [NSMutableArray array];
        settings_info settings = { 0 };
        fuse_host_resources resources = { NULL, acquire };
        settings.start_machine = "48";
        settings.start_scaler_mode = "normal";
        settings.snapshot = "unapproved.szx";
        assert(cocoa_prepare_with_inbox(&settings, &resources, inbox) == FUSE_INIT_INVALID_ARGUMENT);
        assert(!diagnostic_inbox && !inbox.count);
        settings.snapshot = NULL;
        assert(cocoa_prepare_with_inbox(&settings, &resources, inbox) ==
               (fail ? FUSE_INIT_FAILED : FUSE_INIT_READY));
        if(!fail) {
          assert(cocoa_prepare_with_inbox(&settings, &resources, nil) == FUSE_INIT_BUSY);
          ui_error(UI_ERROR_ERROR, "runtime");
          ui_error_console(UI_ERROR_ERROR,
            "libspectrum: libspectrum_rzx_playback_frame: wrong number of INs in frame 4");
          fuse_shutdown();
          cocoa_detach_diagnostics();
        }
        assert(!diagnostic_inbox);
        assert(cocoa_prepare_with_inbox(&settings, &resources, nil) == FUSE_INIT_CLOSED);
        cocoa_deliver_host_diagnostics(inbox, ^(NSArray *batch) {
          assert([NSThread isMainThread] && !delivered);
          assert(batch.count == (fail ? 2 : 3));
          assert([batch[0][@"message"] isEqual:@"startup"]);
          assert([batch[0][@"level"] intValue] == FUSE_DIAGNOSTIC_WARNING);
          if(!fail) assert([batch[1][@"message"] isEqual:@"runtime"] &&
                           [batch[1][@"level"] intValue] == FUSE_DIAGNOSTIC_ERROR);
          assert([batch.lastObject[@"level"] intValue] == FUSE_DIAGNOSTIC_INFO);
          assert([batch.lastObject[@"message"] isEqual:@"cleanup"]);
          delivered = 1;
        });
        assert(!inbox.count);
      }
      dispatch_semaphore_signal(done);
    });
    assert(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5*NSEC_PER_SEC)));
    dispatch_release(done);
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:2];
    while(!delivered && limit.timeIntervalSinceNow > 0)
      [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:limit];
    assert(delivered);
  }
  return 0;
}
'''


def diagnostic_adapter():
  adapter = (ROOT / 'fusepb/cocoa/cocoaerror.m').read_text()
  return PREFIX + adapter[adapter.index('static _Thread_local'):adapter.index('static int\naqua_verror')]


def compile_ui(ui, *flags):
  deps = ROOT / 'fusepb/build/Fuse.build/DerivedSources/deps'
  compiler = ['xcrun', 'clang', '-fblocks', '-flto', *flags,
              '-Ifusepb/build/Fuse.build/Deployment/Fuse.build/DerivedSources/generated',
              '-Ifusepb/models', '-Ifusepb', '-Ifusepb/deps/fuse',
              '-I' + str(deps / 'libgcrypt-prefix/include'),
              '-I' + str(deps / 'libgpg-error-prefix/include')]
  subprocess.run(compiler + ['-DENABLE_AUTOMATION', '-c', 'fusepb/deps/fuse/ui.c', '-o', str(ui)],
                 cwd=ROOT, check=True)
  return compiler


def main():
  source = diagnostic_adapter() + TEST
  with tempfile.TemporaryDirectory(prefix='fuse-diag-') as directory:
    path = Path(directory) / 'test.m'
    path.write_text(source)
    binary = path.with_suffix('')
    ui = path.with_suffix('.o')
    compiler = compile_ui(ui)
    subprocess.run(compiler + [str(path), str(ui), '-Wl,-dead_strip', '-framework',
                               'Foundation', '-o', str(binary)], cwd=ROOT, check=True)
    for args in ([], ['fail']):
      subprocess.run([str(binary), *args], timeout=10, check=True)
  print('host-diagnostics: passed (simulated startup, runtime and cleanup)')


if __name__ == '__main__':
  main()
