#!/usr/bin/env python3
"""Exercise FuseController's Open Recent methods with AppKit menus and temporary files."""
import os
from pathlib import Path
import subprocess
import tempfile

PB = Path(__file__).resolve().parents[1]

PREFIX = r'''
#import <Cocoa/Cocoa.h>
#include <assert.h>

static NSString *opened;
static int pauses;
@interface EmulationSessionController : NSObject
@end
@implementation EmulationSessionController
+ (instancetype)instance { return [[[self alloc] init] autorelease]; }
- (BOOL)isStopping { return NO; }
- (void)pause { pauses++; }
- (void)unpause { pauses--; }
@end

@interface Controller : NSObject {
@public NSMenu *recentSnaps;
}
@end
@implementation Controller
- (id)init {
  if ((self = [super init])) recentSnaps = [[NSMenu alloc] initWithTitle:@"Open Recent"];
  return self;
}
- (void)dealloc { [recentSnaps release]; [super dealloc]; }
- (void)openFile:(const char *)path {
  assert(pauses == 1);
  opened = [NSString stringWithUTF8String:path];
}
'''

SUFFIX = r'''
@end
int main(void) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    NSUserDefaults *prefs = [NSUserDefaults standardUserDefaults];
    NSString *home = [[NSFileManager defaultManager] currentDirectoryPath];
    NSString *first = [home stringByAppendingPathComponent:@"one/same.szx"];
    NSString *second = [home stringByAppendingPathComponent:@"two/same.szx"];
    NSString *other = [home stringByAppendingPathComponent:@"0.ezx"];
    [prefs setBool:NO forKey:@"autosavesettings"];
    NSArray *original = @[first, @"", @"relative", @"/missing-test-file", other, second, first];
    [prefs setObject:original forKey:@"recentsnapshots"];
    Controller *controller = [Controller new];
    [controller awakeFromNib];
    NSMenu *menu = controller->recentSnaps;
    assert(menu.numberOfItems == 3);
    assert([[prefs stringArrayForKey:@"recentsnapshots"] isEqual:original]);
    assert([[menu itemAtIndex:0].representedObject isEqual:first]);
    assert([[menu itemAtIndex:1].title isEqual:@"0.ezx"]);
    assert([[menu itemAtIndex:0].title containsString:@"one"]);
    assert([[menu itemAtIndex:2].title containsString:@"two"]);
    [menu performActionForItemAtIndex:2];
    assert(!pauses && [opened isEqual:second]);
    /* Starting an Open is not success. Only the worker completion promotes it. */
    assert([[menu itemAtIndex:0].representedObject isEqual:first]);
    assert([[prefs stringArrayForKey:@"recentsnapshots"] isEqual:original]);
    [controller addRecentSnapshotWithString:opened];
    assert(menu.numberOfItems == 3 && [[menu itemAtIndex:0].representedObject isEqual:second]);
    NSArray *saved = @[second, first, other];
    assert([[prefs stringArrayForKey:@"recentsnapshots"] isEqual:saved]);
    [controller release];
    controller = [Controller new];
    [controller awakeFromNib];
    menu = controller->recentSnaps;
    assert([[menu.itemArray valueForKey:@"representedObject"] isEqual:saved]);
    for (int i = 1; i <= 9; i++) {
      NSString *path = [home stringByAppendingPathComponent:[NSString stringWithFormat:@"%d.ezx", i]];
      [controller addRecentSnapshotWithString:path];
    }
    assert(menu.numberOfItems == 10);
    assert([[menu itemAtIndex:9].title isEqual:@"same.szx"]);
    assert([[menu itemAtIndex:0].title isEqual:@"9.ezx"]);
    assert([[prefs stringArrayForKey:@"recentsnapshots"] isEqual:
            [menu.itemArray valueForKey:@"representedObject"]]);
    assert(![prefs boolForKey:@"autosavesettings"]);
    [controller clearRecentSnapshots];
    assert(!menu.numberOfItems && ![prefs objectForKey:@"recentsnapshots"]);
    [controller release];
    puts("recent snapshots: passed (restore, reopen, duplicates, limits, save and reset)");
  }
  return 0;
}
'''


def main():
  source = (PB / 'controllers/FuseController.m').read_text()
  constants = '\n'.join(line for line in source.splitlines()
                        if line.startswith('static ') and 'recent_snapshots_' in line)
  methods = source[source.index('- (void)awakeFromNib'):source.index('- (void)setTitle:')]
  with tempfile.TemporaryDirectory(prefix='fuse-recent-') as directory:
    home = Path(directory)
    for name in ('one', 'two'):
      (home / name).mkdir()
      (home / name / 'same.szx').touch()
    for i in range(10):
      (home / f'{i}.ezx').touch()
    path = home / 'test.m'
    path.write_text(PREFIX + constants + '\n' + methods + SUFFIX)
    binary = home / 'test'
    subprocess.run(['xcrun', 'clang', '-Wall', '-Werror', '-fsanitize=address',
                    '-framework', 'Cocoa', path, '-o', binary], check=True)
    subprocess.run([binary], cwd=home, timeout=20, check=True,
                   env=dict(os.environ, HOME=directory, CFFIXED_USER_HOME=directory))


if __name__ == '__main__':
  main()
