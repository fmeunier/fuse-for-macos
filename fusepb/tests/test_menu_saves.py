#!/usr/bin/env python3
"""Exercise actual native menu save methods and Microdrive filename ownership."""
import pathlib
import subprocess
import tempfile
import xml.etree.ElementTree as ET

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
/* Exercise the worker against the actual writer on both layouts. The host
   returns a separate filename copy, not a borrowed drive pointer. */
typedef struct { int available, inserted; char *filename; } fuse_microdrive_info;
#define FUSE_HOST_OPERATION_OK 0
static int fuse_host_copy_microdrive_info(int drive, fuse_microdrive_info **info) {
  *info = malloc(sizeof(**info));
  **info = (fuse_microdrive_info){1, 1, utils_safe_strdup(microdrive[drive].filename)};
  return 0;
}
static void fuse_microdrive_info_free(fuse_microdrive_info *info) {
  free(info->filename); free(info);
}
static int fuse_host_save_microdrive(int drive, const char *path) {
  return if1_mdr_write(drive, path);
}
static int tape_write(const char *name) { return fail_write; }
static char *cocoaui_savepanel_get_filename(NSString *title, NSArray *types) {
  assert(pause_count > 0); chooser_count++;
  return selected ? strdup(selected) : NULL;
}
@interface EmulationSessionController : NSObject
+ (instancetype)instance;
- (void)pause;
- (void)unpause;
- (int)tapeWrite:(const char *)filename;
@end
@implementation EmulationSessionController
+ (instancetype)instance { static id instance; if(!instance) instance = [self new]; return instance; }
- (int)tapeWrite:(const char *)filename { assert(pause_count); return tape_write(filename); }
- (void)pause { pause_count++; }
- (void)unpause { assert(pause_count > 0); pause_count--; }
@end
@interface TestController : NSObject {
@public
  NSMutableArray *recents;
  NSString *microdriveTargets[8];
  uint64_t microdriveGeneration[8];
}
- (int)tapeWrite;
- (int)if1MdrWrite:(int)which saveAs:(bool)saveas;
- (void)addRecentSnapshotWithString:(NSString *)file;
@end
#define proxy_session self
static BOOL tapeDirty;
static void fuse_emulation_pause(void) { pause_count++; }
static void fuse_emulation_unpause(void) { pause_count--; }
@implementation TestController
- (BOOL)canPerformPausedOperation { return pause_count > 0; }
- (NSString *)chooseDiskPath:(NSString *)title types:(NSArray *)types {
  assert(pause_count > 0); chooser_count++;
  return selected ? @(selected) : nil;
}
- (void)diskSaved:(NSString *)path { [self addRecentSnapshotWithString:path]; }
- (void)addRecentSnapshotWithString:(NSString *)file { assert(file); [recents addObject:file]; }
'''

SUFFIX = r'''
@end
int main(void) {
  @autoreleasepool {
    TestController *c = [TestController new]; c->recents = [NSMutableArray new];
    /* CHECK_ROUTING */
    pause_count = 1;
    selected = "failed-first.mdr"; fail_write = 1;
    [c if1MdrCartSave:0 saveAs:YES];
    assert(!microdrive[0].filename && !c->microdriveTargets[0] && !c->recents.count);
    fail_write = 0; selected = "first.mdr";
    [c if1MdrCartSave:0 saveAs:YES];
    assert(microdrive[0].filename ? !strcmp(microdrive[0].filename, "first.mdr") :
           [c->microdriveTargets[0] isEqual:@"first.mdr"]);
    assert(!strcmp(written, "first.mdr") && [c->recents count] == 1);
    selected = NULL; chooser_count = 0;
    written[0] = 0;
    [c if1MdrCartSave:0 saveAs:NO];
    assert(chooser_count == 0 && !strcmp(written, "first.mdr"));
    assert([c->recents count] == 1);
    selected = "second.mdr";
    [c if1MdrCartSave:0 saveAs:YES];
    assert(!strcmp(written, "second.mdr"));
    assert([c->recents count] == 2);
    fail_write = 1; selected = "failure.mdr";
    [c if1MdrCartSave:0 saveAs:YES];
    assert([c->recents count] == 2);
    fail_write = 0; selected = NULL;
    [c if1MdrCartSave:0 saveAs:YES];
    chooser_count = 0; written[0] = 0;
    [c if1MdrCartSave:0 saveAs:NO];
    assert(!chooser_count && !strcmp(written, "second.mdr"));
    [c forgetMicrodriveTarget:0];
    assert(pause_count == 1);
    pause_count = 0;
    /* The pinned nested callback still handles named saves and cancellation. */
    microdrive[1].filename = strdup("named.mdr");
    assert(![c if1MdrWrite:1 saveAs:NO] && !strcmp(written, "named.mdr"));
    assert([c if1MdrWrite:1 saveAs:YES]);
    assert(!strcmp(microdrive[1].filename, "named.mdr"));
    free(microdrive[1].filename);
    assert(pause_count == 0);
    selected = "tape.tzx"; fail_write = 1;
    assert([c tapeWrite] && [c->recents count] == 2);
    fail_write = 0; assert(![c tapeWrite] && [c->recents count] == 3);
    selected = NULL; assert([c tapeWrite]); assert(pause_count == 0);
    selected = "nested.tzx"; assert(![c nestedTapeWrite] && tapeDirty && c->recents.count == 4);
    selected = NULL; assert([c nestedTapeWrite] && pause_count == 0);
    free(microdrive[0].filename); [c->recents release]; [c release];
  }
  puts("menu-saves: passed (Microdrive and tape, AddressSanitizer)");
  return 0;
}
'''


def main():
  controller = (ROOT / 'fusepb/controllers/FuseController.m').read_text()
  core = (ROOT / 'fusepb/deps/fuse/peripherals/if1.c').read_text()
  # Verify both menu callers consume a returned error, and both bridge layers
  # preserve it rather than silently converting back to void.
  for signature, selector in [('- (IBAction)save_as:', 'snapshotWrite:'),
                              ('- (IBAction)open_screen:', 'screenshotScrRead:'),
                              ('- (IBAction)save_screen:', 'screenshotScrWrite:')]:
    body = function(controller, signature)
    assert 'if( ![[EmulationSessionController instance] ' + selector in body
    assert body.index(selector) < body.index('[self addRecentSnapshot:filename]')
  for name in ('Emulator', 'EmulationSessionController'):
    source = (ROOT / 'fusepb/models' / (name + '.m')).read_text()
    header = (ROOT / 'fusepb/models' / (name + '.h')).read_text()
    for selector in ('snapshotWrite:', 'screenshotScrRead:', 'screenshotScrWrite:', 'tapeWrite:'):
      assert '-(int) ' + selector in header
      assert 'return ' in function(source, '-(int) ' + selector)
  recent = function(controller, '- (void)openRecent:')
  assert 'file.fileSystemRepresentation' in recent and 'strdup(' not in recent
  assert 'addRecentSnapshot' not in recent
  rzx = function(controller, '- (IBAction)rzx_start_snap:')
  assert rzx.count('free( snap );') == 2 and 'free( recording );' in rzx
  assert 'rzxRecord:recording fromSnapshot:snap' in rzx and 'snapshot_read(' not in rzx
  menu = ET.parse(ROOT / 'fusepb/xibs/MainMenu.xib')
  checks = []
  for slot, base in enumerate((30, 80)):
    submenu = menu.find(f".//menu[@title='Microdrive {slot + 1}']")
    for offset, action in enumerate(('insert_new', 'insert', 'eject', 'save', 'save_as', 'writep')):
      item = next(item for item in submenu.findall('items/menuItem')
                  if item.find(f"connections/action[@selector='mdr_{action}:']") is not None)
      tag = int(item.get('tag', '0'))
      assert tag == base + offset, (slot, action, tag)
      checks.append(f'    assert(get_microdrive_no({tag}) == {slot});')
  routing = function(controller, 'static int\nget_microdrive_no(')
  worker = (ROOT / 'fusepb/models/Emulator.m').read_text()
  nested = function(worker, '-(int) tapeWrite\n').replace('-(int) tapeWrite', '-(int) nestedTapeWrite')
  harness = (PREFIX + routing + '\n' + function(core, 'int\nif1_mdr_write(') + MIDDLE +
             function(controller, '-(int) tapeWrite\n') + '\n' +
             nested + '\n' + function(worker, '-(int) if1MdrWrite:') + '\n' +
             function(worker, '-(void) forgetMicrodriveTarget:') + '\n' +
             function(worker, '-(void) if1MdrCartSave:') +
             SUFFIX.replace('    /* CHECK_ROUTING */', '\n'.join(checks)))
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
