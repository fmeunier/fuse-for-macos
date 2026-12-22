#!/usr/bin/env python3
"""Exercise the Cocoa 1.10.2 bridge with simulated engine init and teardown."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def function(source, signature):
  start = source.index(signature)
  return source[start:source.index('\n}', start) + 2] + '\n'


PREFIX = r'''
#import "HostDiagnostics.h"
#include "fuse-host-settings.h"
#include <assert.h>
struct fuse_host_config {
  fuse_host_diagnostic_fn diagnostic;
  void *diagnostic_context;
};
static fuse_host_diagnostic_fn host_diagnostic;
static void *host_diagnostic_context;
static struct {
  int phase, callback_owned, resource_failed;
  libspectrum_error_function_t previous_error_function;
} legacy_ownership;
enum { LEGACY_FRESH, LEGACY_STARTING, LEGACY_READY, LEGACY_CLOSED };
libspectrum_error_function_t libspectrum_error_function;
static int fail;
static void fuse_host_begin_resources(const fuse_host_resources *resources) {}
static int acquire(void *context, const char *name, fuse_host_rom *rom) { return 1; }
'''
STUBS = r'''
static int fuse_init(int argc, char **argv, const fuse_host_config *config,
                     const settings_info *settings, void *load) {
  char message[] = "startup";
  assert(!config && settings && !load);
  fuse_engine_notify_diagnostic(FUSE_DIAGNOSTIC_WARNING, message);
  message[0] = 'X';
  return fail;
}
static void fuse_end(void) {
  fuse_engine_notify_diagnostic(FUSE_DIAGNOSTIC_INFO, "cleanup");
  fuse_engine_set_host_diagnostics(NULL, NULL, NULL);
  legacy_ownership.phase = LEGACY_CLOSED;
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
        assert(cocoa_prepare_settings_with_diagnostics(&settings, &resources,
          cocoa_copy_host_diagnostic, inbox) == FUSE_INIT_INVALID_ARGUMENT);
        assert(!host_diagnostic && !inbox.count);
        settings.snapshot = NULL;
        assert(cocoa_prepare_settings_with_diagnostics(&settings, &resources,
          cocoa_copy_host_diagnostic, inbox) == (fail ? FUSE_INIT_FAILED : FUSE_INIT_READY));
        if(!fail) {
          assert(cocoa_prepare_settings_with_diagnostics(&settings, &resources,
            NULL, NULL) == FUSE_INIT_BUSY);
          fuse_engine_notify_diagnostic(FUSE_DIAGNOSTIC_ERROR, "runtime");
          fuse_engine_notify_diagnostic(FUSE_DIAGNOSTIC_ERROR,
            "libspectrum: libspectrum_rzx_playback_frame: wrong number of INs in frame 4");
          fuse_end();
        }
        assert(!host_diagnostic && !host_diagnostic_context);
        assert(cocoa_prepare_settings_with_diagnostics(&settings, &resources,
          NULL, NULL) == FUSE_INIT_CLOSED);
        cocoa_deliver_host_diagnostics(inbox, ^(NSArray *batch) {
          assert([NSThread isMainThread] && !delivered);
          assert(batch.count == (fail ? 2 : 3));
          assert([batch[0][@"message"] isEqual:@"startup"]);
          assert([batch[0][@"level"] intValue] == FUSE_DIAGNOSTIC_WARNING);
          if(!fail) assert([batch[1][@"message"] isEqual:@"runtime"]);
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


def main():
  core = (ROOT / 'fuse/fuse.c').read_text()
  config = (ROOT / 'fuse/fuse-config.c').read_text()
  assert 'fuse_engine_set_host_diagnostics( NULL, NULL, NULL );' in core[core.index('static int fuse_end(void)\n{'):]
  source = (PREFIX + function(config, 'void\nfuse_engine_set_host_diagnostics(') +
            function(config, 'void\nfuse_engine_notify_diagnostic(') + STUBS +
            function(core, 'static int\nsettings_request_startup_actions(') +
            function(core, 'static fuse_init_result\nprepare_host(') +
            function(core, 'fuse_init_result\ncocoa_prepare_settings_with_diagnostics(') + TEST)
  deps = ROOT / 'fusepb/build/Fuse.build/DerivedSources/deps'
  with tempfile.TemporaryDirectory(prefix='fuse-diag-') as directory:
    path = Path(directory) / 'test.m'
    path.write_text(source)
    binary = path.with_suffix('')
    subprocess.run(['xcrun', 'clang', '-fblocks', '-Ifusepb/build/Fuse.build/Deployment/Fuse.build/DerivedSources/generated',
                    '-Ifusepb/models', '-Ifusepb', '-Ifuse',
                    '-I' + str(deps / 'libgcrypt-prefix/include'),
                    '-I' + str(deps / 'libgpg-error-prefix/include'), str(path),
                    '-framework', 'Foundation', '-o', str(binary)], cwd=ROOT, check=True)
    for args in ([], ['fail']):
      subprocess.run([str(binary), *args], timeout=10, check=True)
  print('host-diagnostics: passed (simulated startup, runtime and cleanup)')


if __name__ == '__main__':
  main()
