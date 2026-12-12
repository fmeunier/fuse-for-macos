#!/usr/bin/env python3
"""Probe nested NSConnection debugger callbacks without touching Fuse state.

A disposable AppKit process models the current synchronous worker-to-main
callback and a main-to-worker request made while that callback is active.
This detects deadlock; it does not validate real debugger state or commands.
"""
import pathlib
import subprocess
import tempfile

HARNESS = r'''
#import <Cocoa/Cocoa.h>
#include <assert.h>
#include <stdlib.h>

@interface Worker : NSObject { @public NSConnection *connection; id mainProxy; }
- (void)start:(NSArray *)ports;
- (int)step;
@end
@interface MainEndpoint : NSObject { @public id workerProxy; BOOL callbackActive; }
- (void)setWorker:(id)worker;
- (void)activateDebugger;
@end
@implementation Worker
- (void)start:(NSArray *)ports {
  @autoreleasepool {
    connection = [NSConnection connectionWithReceivePort:ports[0] sendPort:ports[1]];
    [connection setRootObject:self];
    mainProxy = [connection rootProxy];
    [mainProxy setWorker:self];
    [mainProxy activateDebugger]; /* Worker waits here, as in current adapter. */
    dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  }
}
- (int)step { return 42; }
@end
@implementation MainEndpoint
- (void)setWorker:(id)worker { workerProxy = [worker retain]; }
- (void)activateDebugger {
  callbackActive = YES;
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
    styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
  NSTimer *timer = [NSTimer timerWithTimeInterval:0.1 repeats:NO block:^(NSTimer *unused) {
    /* Simulate an action in the modal debugger while the worker waits. */
    assert([workerProxy step] == 42);
    [NSApp stopModal];
  }];
  [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
  [NSApp runModalForWindow:window];
  [window orderOut:nil]; [window release];
  callbackActive = NO;
  puts("debugger-connection: modal nested synchronous request completed"); fflush(stdout);
}
@end
@interface TestDelegate : NSObject <NSApplicationDelegate> { NSConnection *connection; MainEndpoint *endpoint; Worker *worker; }
@end
@implementation TestDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)note {
  NSPort *a = [NSPort port], *b = [NSPort port];
  endpoint = [MainEndpoint new]; worker = [Worker new];
  connection = [[NSConnection alloc] initWithReceivePort:a sendPort:b];
  [connection setRootObject:endpoint];
  [connection enableMultipleThreads];
  [NSThread detachNewThreadSelector:@selector(start:) toTarget:worker withObject:@[b, a]];
}
@end
int main(void) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    TestDelegate *delegate = [TestDelegate new]; [NSApp setDelegate:delegate];
    [NSApp run];
  }
  puts("debugger-connection: nested synchronous request completed");
  return 0;
}
'''


def main():
  with tempfile.TemporaryDirectory(prefix='fuse-debugger-connection-') as directory:
    source = pathlib.Path(directory) / 'test.m'
    binary = pathlib.Path(directory) / 'test'
    source.write_text(HARNESS)
    subprocess.run(['xcrun', 'clang', '-Wno-deprecated-declarations', '-framework', 'Cocoa',
                    str(source), '-o', str(binary)], check=True)
    try:
      subprocess.run([str(binary)], check=True, timeout=12)
    except subprocess.TimeoutExpired as error:
      raise SystemExit('debugger-connection: nested request timed out (possible deadlock)') from error


if __name__ == '__main__':
  main()
