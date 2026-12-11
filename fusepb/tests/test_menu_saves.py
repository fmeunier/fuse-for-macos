#!/usr/bin/env python3
"""Exercise actual native menu save methods and Microdrive filename ownership."""
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]


def function(source, signature):
  start = source.index(signature)
  opening = source.index('{', start)
  depth, end = 1, opening + 1
  while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
  return source[start:end]


PREFIX = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
typedef unsigned char libspectrum_byte;
typedef struct { char *filename; void *cartridge; } microdrive_t;
static microdrive_t microdrive[8];
static int fail_write, pause_count, chooser_count;
static const char *selected;
static char written[256];
static void libspectrum_microdrive_mdr_write(void *cart, unsigned char **buf, size_t *len) {
  *len = 4; *buf = malloc(*len); memcpy(*buf, "TEST", *len);
}
static int utils_write_file(const char *name, const unsigned char *buf, size_t len) {
  if(fail_write) return 1;
  assert(len == 4 && !memcmp(buf, "TEST", 4));
  snprintf(written, sizeof(written), "%s", name); return 0;
}
static void libspectrum_free(void *p) { free(p); }
static char *utils_safe_strdup(const char *s) { return s ? strdup(s) : NULL; }
'''

MIDDLE = r'''
static int tape_write(const char *name) { return fail_write; }
static char *cocoaui_savepanel_get_filename(NSString *title, NSArray *types) {
  assert(pause_count > 0); chooser_count++;
  return selected ? strdup(selected) : NULL;
}
@interface EmulationSessionController : NSObject
+ (instancetype)instance;
- (void)pause;
- (void)unpause;
@end
@implementation EmulationSessionController
+ (instancetype)instance { static id instance; if(!instance) instance = [self new]; return instance; }
- (void)pause { pause_count++; }
- (void)unpause { assert(pause_count > 0); pause_count--; }
@end
@interface TestController : NSObject { @public NSMutableArray *recents; }
- (int)tapeWrite;
- (int)if1MdrWrite:(int)which saveAs:(bool)saveas;
- (void)addRecentSnapshotWithString:(NSString *)file;
@end
@implementation TestController
- (void)addRecentSnapshotWithString:(NSString *)file { assert(file); [recents addObject:file]; }
'''

SUFFIX = r'''
@end
int main(void) {
  @autoreleasepool {
    TestController *c = [TestController new]; c->recents = [NSMutableArray new];
    selected = "first.mdr";
    assert(![c if1MdrWrite:0 saveAs:YES]);
    assert(!strcmp(microdrive[0].filename, "first.mdr"));
    assert(!strcmp(written, "first.mdr") && [c->recents count] == 1);
    selected = NULL; chooser_count = 0;
    assert(![c if1MdrWrite:0 saveAs:NO]);
    assert(chooser_count == 0 && !strcmp(written, "first.mdr"));
    assert([c->recents count] == 1);
    selected = "second.mdr";
    assert(![c if1MdrWrite:0 saveAs:YES]);
    assert(!strcmp(microdrive[0].filename, "second.mdr"));
    assert([c->recents count] == 2);
    fail_write = 1; selected = "failure.mdr";
    assert([c if1MdrWrite:0 saveAs:YES]);
    assert(!strcmp(microdrive[0].filename, "second.mdr"));
    assert([c->recents count] == 2);
    fail_write = 0;
    selected = NULL; assert([c if1MdrWrite:0 saveAs:YES]);
    assert(!strcmp(microdrive[0].filename, "second.mdr"));
    assert(pause_count == 0);
    selected = "tape.tzx"; fail_write = 1;
    assert([c tapeWrite] && [c->recents count] == 2);
    fail_write = 0; assert(![c tapeWrite] && [c->recents count] == 3);
    selected = NULL; assert([c tapeWrite]); assert(pause_count == 0);
    free(microdrive[0].filename); [c->recents release]; [c release];
  }
  puts("menu-saves: passed (Microdrive and tape, AddressSanitizer)");
  return 0;
}
'''


def main():
  controller = (ROOT / 'fusepb/controllers/FuseController.m').read_text()
  core = (ROOT / 'fuse/peripherals/if1.c').read_text()
  # Verify both menu callers consume a returned error, and both bridge layers
  # preserve it rather than silently converting back to void.
  for signature, selector in [('- (IBAction)save_as:', 'snapshotWrite:'),
                              ('- (IBAction)save_screen:', 'screenshotScrWrite:')]:
    body = function(controller, signature)
    assert 'if( ![[EmulationSessionController instance] ' + selector in body
    assert body.index(selector) < body.index('[self addRecentSnapshot:filename]')
  for name in ('Emulator', 'EmulationSessionController'):
    source = (ROOT / 'fusepb/models' / (name + '.m')).read_text()
    header = (ROOT / 'fusepb/models' / (name + '.h')).read_text()
    for selector in ('snapshotWrite:', 'screenshotScrWrite:'):
      assert '-(int) ' + selector in header
      assert 'return ' in function(source, '-(int) ' + selector)
  assert 'free( filename );' in function(controller, '- (void)openRecent:')
  rzx = function(controller, '- (IBAction)rzx_start_snap:')
  assert rzx.count('free( snap );') == 3
  harness = (PREFIX + function(core, 'int\nif1_mdr_write(') + MIDDLE +
             function(controller, '-(int) tapeWrite\n') + '\n' +
             function(controller, '-(int) if1MdrWrite:') + SUFFIX)
  with tempfile.TemporaryDirectory(prefix='fuse-menu-saves-') as directory:
    path = pathlib.Path(directory) / 'test.m'
    binary = pathlib.Path(directory) / 'test'
    path.write_text(harness)
    subprocess.run(['xcrun', 'clang', '-g', '-fsanitize=address',
                    '-fno-omit-frame-pointer', '-Wno-unused-parameter',
                    '-framework', 'Foundation', str(path), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == '__main__':
  main()
