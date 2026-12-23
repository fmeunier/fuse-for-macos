#!/usr/bin/env python3
"""Exercise the actual Cocoa disk-save method and core driver without panels.

Requires make fuse first for the staged libraries. All disk images are synthetic
and live in a temporary directory. AddressSanitizer checks save/eject ownership.
"""
import argparse
import os
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]


def method(source):
  start = source.index("-(int) diskWrite:(int)which saveAs:(bool)saveas")
  opening = source.index("{", start)
  depth, end = 1, opening + 1
  while depth:
    depth += (source[end] == "{") - (source[end] == "}")
    end += 1
  lookup = source.index('static BOOL\ncopy_native_drive(')
  return source[lookup:source.index('\n}', lookup) + 2] + '\n' + source[start:end]


PREFIX = r'''
#include <config.h>
#import <Foundation/Foundation.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include "fuse.h"
#include "fuse-engine.h"
#include "fuse-host-media.h"
#include "settings.h"
#include "settings_cocoa.h"
#include "peripherals/disk/fdd.h"
#include "ui/uimedia.h"
#undef NDEBUG
#include <assert.h>

settings_info settings_current;
int fuse_emulation_paused;
static fdd_t floppy;
static disk_drive_info_t drive;
static const char *chosen_path;
static int chooser_calls, save_calls;
static ui_confirm_save_t eject_choice = UI_CONFIRM_SAVE_SAVE;
static id controller;

int fuse_emulation_pause(void) { fuse_emulation_paused++; return 0; }
int fuse_emulation_unpause(void) {
  assert(fuse_emulation_paused > 0); fuse_emulation_paused--; return 0;
}
int auto_load_is_enabled(void) { return 0; }
void fuse_engine_retire_decision(fuse_decision_owner owner) { }
void ui_media_drive_update_menus(const disk_drive_info_t *d, unsigned flags) { }
ui_confirm_save_t ui_media_confirm_dirty(const char *name) { return eject_choice; }
int ui_media_confirm_overwrite(const char *name) { assert(0); return 1; }
/* Motor/event timing is not under test; the real driver still owns disk_close. */
void fdd_unload(fdd_t *d) { d->loaded = d->ready = 0; }
int ui_error(ui_error_level level, const char *format, ...) {
  va_list args; va_start(args, format); vfprintf(stderr, format, args);
  va_end(args); fputc('\n', stderr); return 0;
}
int ui_query(const char *format, ...) { assert(0); return 0; }
libspectrum_word utils_read_le16(const libspectrum_byte *p) {
  return p[0] | ((libspectrum_word)p[1] << 8);
}
void utils_file_init(utils_file *file, const char *name) {
  libspectrum_file_init(file);
  if(name) file->filename = utils_safe_strdup(name);
}
void utils_file_free(utils_file *file) { libspectrum_file_clear(file); }
int utils_file_read(utils_file *file) {
  char *name = utils_safe_strdup(file->filename);
  int result = libspectrum_file_open(file, name);
  free(name);
  return result;
}
static int busy;
static int available(void) { return 1; }
fuse_host_operation_result fuse_engine_check_operation(void) {
  return busy ? FUSE_HOST_OPERATION_BUSY : FUSE_HOST_OPERATION_OK;
}
void fuse_engine_begin_operation(void) { assert(!busy); busy = 1; }
void fuse_engine_end_operation(void) { assert(busy); busy = 0; }
@interface DiskSaveController : NSObject {
@public
  NSMutableArray *recents;
}
- (int)diskWrite:(int)which saveAs:(bool)saveas;
@end
@implementation DiskSaveController
#define proxy_session self
- (BOOL)canPerformPausedOperation { return fuse_emulation_paused > 0; }
- (NSString *)chooseDiskPath:(NSString *)title types:(NSArray *)types {
  assert([title isEqualToString:@"Write +3 Drive A As"]);
  assert(fuse_emulation_paused > 0);
  assert([types isEqualToArray:@[@"dsk"]]);
  chooser_calls++;
  return chosen_path ? @(chosen_path) : nil;
}
- (void)diskSaved:(NSString *)filename {
  assert(filename); [recents addObject:filename];
}
'''

SUFFIX = r'''
@end
#if COCOA_PINNED_SETTINGS
int ui_disk_write(int which, int saveas) {
  save_calls++;
  return [controller diskWrite:which saveAs:saveas != 0];
}
#else
/* The release's legacy driver owns its write and frees the chooser result.
   Native explicit saves below exercise the same worker on both layouts. */
char *ui_media_choose_save_path(const char *name) {
  assert(!strcmp(name, drive.name) && fuse_emulation_paused == 2);
  chooser_calls++;
  return chosen_path ? utils_safe_strdup(chosen_path) : NULL;
}
#endif
static void setup(void) {
  disk_close(&floppy.disk);
  memset(&floppy, 0, sizeof(floppy));
  assert(disk_open(&floppy.disk, "fixture.dsk", 0, 0) == DISK_OK);
  libspectrum_free(floppy.disk.filename);
  floppy.disk.filename = NULL;
  floppy.type = FDD_SHUGART;
  floppy.loaded = floppy.disk.dirty = 1;
  chosen_path = NULL; chooser_calls = save_calls = 0;
  eject_choice = UI_CONFIRM_SAVE_SAVE;
  [((DiskSaveController *)controller)->recents removeAllObjects];
}
static void check_image(const char *path) {
  disk_t disk = {0};
  assert(disk_open(&disk, path, 0, 0) == DISK_OK);
  assert(disk.sides == 2 && disk.cylinders == 80 && disk.data);
  DISK_SET_TRACK(&disk, 0, 0);
  int found = 0;
  for(int i = 3; i + 1 < disk.c_bpt; i++) {
    if(disk.track[i] == 0xfb && disk.track[i - 1] == 0xa1 &&
       disk.track[i - 2] == 0xa1 && disk.track[i - 3] == 0xa1) {
      assert(disk.track[i + 1] == 0x5a); found = 1; break;
    }
  }
  assert(found);
  disk_close(&disk);
}
static void check_empty(void) {
  assert(!floppy.loaded && !floppy.disk.data && !floppy.disk.filename);
  assert(fuse_emulation_paused == 1 && !busy);
}
static int unavailable(void) { return 0; }
static void check_routing(void) {
  disk_drive_info_t drives[FUSE_DISK_CONTROLLER_DIDAKTIK + 1] = {0};
  fuse_disk_drive_info *info;
  assert(copy_native_drive(0, &info) && !info);
  for(int i = FUSE_DISK_CONTROLLER_DIDAKTIK; i >= (int)FUSE_DISK_CONTROLLER_PLUS3; i--) {
    drives[i].name = "Drive B";
    drives[i].controller_index = i;
    drives[i].drive_index = 1;
    drives[i].is_available = available;
    assert(!disk_drive_register(&drives[i]));
    assert(copy_native_drive(1, &info) && info && info->controller == i && !info->enabled);
    fuse_disk_drive_info_free(info);
  }
  for(int i = FUSE_DISK_CONTROLLER_PLUS3; i <= FUSE_DISK_CONTROLLER_DIDAKTIK; i++) {
    assert(copy_native_drive(1, &info) && info && info->controller == i);
    fuse_disk_drive_info_free(info);
    drives[i].is_available = unavailable;
  }
  assert(copy_native_drive(1, &info) && !info);
  assert(!copy_native_drive(2, &info) && !info);
  disk_drive_end();
}
int main(void) {
  @autoreleasepool {
    assert(libspectrum_init() == LIBSPECTRUM_ERROR_NONE);
    check_routing();
    drive.is_available = available;
    drive.name = "+3 Drive A";
    drive.controller_index = FUSE_DISK_CONTROLLER_PLUS3;
    drive.drive_index = 0; drive.fdd = &floppy;
    assert(!disk_drive_register(&drive));
    controller = [DiskSaveController new];
    ((DiskSaveController *)controller)->recents = [NSMutableArray new];

    /* The reported crash: an unnamed modified disk needs a chooser on eject. */
    setup(); chosen_path = "eject-save.dsk";
    assert([controller diskWrite:0 saveAs:YES] && !chooser_calls);
    fuse_emulation_pause(); /* Native caller owns the pause. */
    busy = 1;
    assert([controller diskWrite:0 saveAs:YES]);
#if COCOA_PINNED_SETTINGS
    assert(disk_drive_eject(FUSE_DISK_CONTROLLER_PLUS3, 0));
#endif
    assert(floppy.loaded && floppy.disk.dirty && !chooser_calls && busy);
    busy = save_calls = 0;
    assert(!disk_drive_eject(FUSE_DISK_CONTROLLER_PLUS3, 0));
    check_empty(); check_image("eject-save.dsk");
    assert(chooser_calls == 1);
#if COCOA_PINNED_SETTINGS
    assert(save_calls == 1 && [((DiskSaveController *)controller)->recents count] == 1);
#endif

    /* Explicit Save As, overwrite without a chooser, and Save As to a new path. */
    setup(); chosen_path = "first.dsk";
    assert(![controller diskWrite:0 saveAs:YES]);
    assert(floppy.loaded && !floppy.disk.dirty);
    assert(!strcmp(floppy.disk.filename, "first.dsk"));
    floppy.disk.dirty = 1; chooser_calls = 0; chosen_path = NULL;
    assert(![controller diskWrite:0 saveAs:NO] && chooser_calls == 0);
    floppy.disk.dirty = 1; chosen_path = "renamed.dsk";
    assert(![controller diskWrite:0 saveAs:YES]);
    assert(!strcmp(floppy.disk.filename, "renamed.dsk"));
    assert([((DiskSaveController *)controller)->recents isEqualToArray:
            (@[@"first.dsk", @"first.dsk", @"renamed.dsk"])]);
    floppy.disk.dirty = 1; chooser_calls = 0; chosen_path = NULL;
    assert(!disk_drive_eject(FUSE_DISK_CONTROLLER_PLUS3, 0));
    assert(chooser_calls == 0);
    check_empty(); check_image("first.dsk"); check_image("renamed.dsk");

    /* Cancelling either the dirty question or chooser keeps the dirty image. */
    setup(); eject_choice = UI_CONFIRM_SAVE_CANCEL;
    assert(disk_drive_eject(FUSE_DISK_CONTROLLER_PLUS3, 0));
    assert(floppy.loaded && floppy.disk.dirty && !save_calls);
    eject_choice = UI_CONFIRM_SAVE_SAVE;
    assert(disk_drive_eject(FUSE_DISK_CONTROLLER_PLUS3, 0));
    assert(floppy.loaded && floppy.disk.dirty && !floppy.disk.filename);
    assert(![((DiskSaveController *)controller)->recents count]);
    assert(fuse_emulation_paused == 1);

    /* A real open failure must not eject or create a recent-file entry. */
    chosen_path = "missing-directory/failed.dsk";
    assert(disk_drive_eject(FUSE_DISK_CONTROLLER_PLUS3, 0));
    assert(floppy.loaded && floppy.disk.dirty && !floppy.disk.filename);
    assert(![((DiskSaveController *)controller)->recents count]);
    assert(fuse_emulation_paused == 1);

    /* Failure with an existing destination must also retain its owned name. */
    chosen_path = "retained.dsk";
    assert(![controller diskWrite:0 saveAs:YES]);
    floppy.disk.dirty = 1;
    [((DiskSaveController *)controller)->recents removeAllObjects];
    chosen_path = "missing-directory/failed.dsk";
    assert([controller diskWrite:0 saveAs:YES]);
    assert(floppy.loaded && floppy.disk.dirty);
    assert(!strcmp(floppy.disk.filename, "retained.dsk"));
    assert(![((DiskSaveController *)controller)->recents count]);
    assert(fuse_emulation_paused == 1);
    eject_choice = UI_CONFIRM_SAVE_DONTSAVE;
    assert(!disk_drive_eject(FUSE_DISK_CONTROLLER_PLUS3, 0));
    check_empty(); check_image("retained.dsk");

    fuse_emulation_unpause();
    disk_drive_end();
    [((DiskSaveController *)controller)->recents release];
    [controller release];
    libspectrum_end();
  }
  puts("cocoa-disk-save: passed (real driver, DSK roundtrips, AddressSanitizer)");
  return 0;
}
'''


def write_fixture(path):
  """A fully formatted two-sided CPC DSK with synthetic sector contents."""
  header = bytearray(256)
  signature = b"MV - CPCEMU Disk-File\r\nDisk-Info\r\n"
  header[:len(signature)] = signature
  header[0x30:0x32] = bytes([80, 2])
  header[0x32:0x34] = (256 + 9 * 512).to_bytes(2, "little")
  with path.open("wb") as stream:
    stream.write(header)
    for cylinder in range(80):
      for side in range(2):
        track = bytearray(256)
        track[:12] = b"Track-Info\r\n"
        track[0x10:0x12] = bytes([cylinder, side])
        track[0x14:0x18] = bytes([2, 9, 0x4e, 0xe5])
        for sector in range(9):
          start = 0x18 + 8 * sector
          track[start:start + 4] = bytes([cylinder, side, sector + 1, 2])
        stream.write(track)
        stream.write(bytes([0x5a]) * (9 * 512))


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument("--controller", type=pathlib.Path,
                      default=ROOT / "fusepb/models/Emulator.m")
  args = parser.parse_args()
  core = ROOT / "fusepb/deps/fuse"
  build = ROOT / "fusepb/build/Fuse.build"
  deps = build / "DerivedSources/deps"
  generated = build / "Deployment/Fuse.build/DerivedSources/generated"
  if not (generated / "options.h").is_file():
    parser.error("generated options.h not found; run make fuse first")
  spectrum = deps / "libspectrum-prefix"
  if not (spectrum / "lib/libspectrum.a").is_file():
    parser.error("staged libspectrum not found; run make fuse first")
  sources = ["peripherals/disk/drive.c", "peripherals/disk/disk.c",
             "peripherals/disk/crc.c", "peripherals/disk/trdos.c",
             "fuse-filesystem.c", "utils_string.c"]
  with tempfile.TemporaryDirectory(prefix="fuse-disk-save-") as directory:
    directory = pathlib.Path(directory)
    write_fixture(directory / "fixture.dsk")
    harness = directory / "disk-save.m"
    questions = (ROOT / 'fusepb/models/HostStartupQuestions.h').read_text()
    start = questions.index('static inline NSArray *\ncocoa_disk_save_types')
    types = questions[start:questions.index('\n}', start) + 2]
    harness.write_text(PREFIX + types + '\n' + method(args.controller.read_text()) + SUFFIX)
    binary = directory / "disk-save"
    subprocess.run([
      "xcrun", "clang", "-g", "-O1", "-flto", "-fsanitize=address",
      "-fno-omit-frame-pointer", "-fobjc-exceptions", "-Wl,-dead_strip",
      "-I" + str(generated), "-I" + str(spectrum / "include"), "-I" + str(ROOT / "fusepb"),
      "-I" + str(core), "-I" + str(core / "peripherals/disk"),
      str(harness), *[str(core / p) for p in sources],
      str(spectrum / "lib/libspectrum.a"),
      str(deps / "libgcrypt-prefix/lib/libgcrypt.a"),
      str(deps / "libgpg-error-prefix/lib/libgpg-error.a"),
      "-liconv", "-lbz2", "-lz", "-framework", "Foundation", "-o", str(binary),
    ], check=True)
    environment = os.environ.copy()
    environment["ASAN_OPTIONS"] = "detect_leaks=0"
    subprocess.run([str(binary)], cwd=directory, env=environment,
                   check=True, timeout=30)


if __name__ == "__main__":
  main()
