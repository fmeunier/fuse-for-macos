#!/usr/bin/env python3
"""Exercise panel command routing and generation guards with stand-in controls."""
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
static int requests;
@interface EmulationSessionController : NSObject
+ (instancetype)instance;
- (void)cocoaBreak;
@end
@implementation EmulationSessionController
+ (instancetype)instance { static id instance; if(!instance) instance = [self new]; return instance; }
- (void)cocoaBreak { requests++; }
@end
@interface TestButton : NSObject { @public BOOL enabled; }
- (void)setEnabled:(BOOL)value;
- (BOOL)enabled;
@end
@implementation TestButton
- (void)setEnabled:(BOOL)value { enabled = value; }
- (BOOL)enabled { return enabled; }
@end
typedef void (^DebuggerRequest)(unsigned long long, unsigned short, NSString *);
@interface TestTable : NSObject
@property NSInteger clickedRow;
@end
@implementation TestTable
@end
@interface TestController : NSObject {
  @public TestButton *continueButton, *breakButton, *entry;
  TestTable *events, *stack;
  NSDictionary *workerDisplay;
  DebuggerRequest workerRequest;
  BOOL requestPending;
}
- (IBAction)debugger_break:(id)sender;
@end
@implementation TestController
'''
SUFFIX = r'''
@end
int main(void) {
  @autoreleasepool {
    TestController *controller = [TestController new];
    controller->continueButton = [TestButton new];
    controller->breakButton = [TestButton new];
    [controller debugger_done_step:nil];
    [controller handleWillClose:nil];
    assert(!controller->requestPending);
    controller->breakButton->enabled = YES;
    [controller debugger_break:nil];
    assert(requests == 1 && controller->continueButton->enabled && !controller->breakButton->enabled);
    controller->workerDisplay = @{@"generation": @7, @"top": @32768};
    __block int sent = 0;
    controller->workerRequest = ^(unsigned long long generation, unsigned short top, NSString *command) {
      assert(generation == 7 && top == 32768);
      assert([command isEqual:sent ? @"continue" : @"step"]);
      sent++;
    };
    [controller debugger_done_step:nil];
    [controller debugger_done_continue:nil];
    assert(sent == 1 && controller->requestPending && !controller->continueButton->enabled);
    [controller workerResumed:6];
    assert(!controller->breakButton->enabled);
    [controller workerRejectedCommand:6];
    assert(controller->requestPending);
    [controller workerRejectedCommand:7];
    assert(!controller->requestPending && controller->continueButton->enabled);
    [controller debugger_done_continue:nil];
    assert(sent == 2);
    [controller workerResumed:7];
    [controller workerRejectedCommand:7];
    assert(controller->breakButton->enabled && controller->requestPending);
    controller->workerDisplay = @{@"generation": @8, @"top": @123,
      @"stack": @[@{@"destination": @65535}], @"events": @[@{@"time": @456}]};
    controller->events = [TestTable new]; controller->stack = [TestTable new];
    controller->workerRequest = ^(unsigned long long generation, unsigned short top, NSString *command) {
      assert(generation == 8 && top == 123);
      assert([command isEqual:sent == 2 ? @"tbreak 65535\ncontinue" : @"tbreak time 456\ncontinue"]);
      sent++;
    };
    controller->requestPending = NO;
    controller->stack.clickedRow = -1;
    controller->events.clickedRow = 1;
    [controller stackDoubleAction:nil]; [controller eventsDoubleAction:nil];
    assert(sent == 2);
    controller->stack.clickedRow = controller->events.clickedRow = 0;
    [controller stackDoubleAction:nil]; [controller eventsDoubleAction:nil];
    assert(sent == 3);
    controller->requestPending = NO;
    [controller eventsDoubleAction:nil];
    assert(sent == 4);
    [controller->events release]; [controller->stack release];
    [controller->continueButton release]; [controller->breakButton release]; [controller release];
  }
  puts("debugger-panel: passed (Break, Step, Continue, stale and duplicate actions)");
  return 0;
}
'''


def main():
  controller = (ROOT / 'fusepb/controllers/DebuggerController.m').read_text()
  session = (ROOT / 'fusepb/models/EmulationSessionController.m').read_text()
  worker = (ROOT / 'fusepb/models/Emulator.m').read_text()
  assert '[proxy_emulator cocoaBreak]' in method(session, '-(void) cocoaBreak\n')
  assert 'fuse_host_debugger_break()' in method(worker, '-(void) cocoaBreak\n')
  signatures = ('- (void)sendWorkerCommand:', '- (void)workerResumed:', '- (void)workerRejectedCommand:',
                '- (IBAction)debugger_break:', '- (IBAction)debugger_done_step:',
                '- (IBAction)debugger_done_continue:', '- (void)handleWillClose:',
                '- (void)stackDoubleAction:', '- (void)eventsDoubleAction:')
  source = PREFIX + '\n'.join(method(controller, sig) for sig in signatures) + SUFFIX
  with tempfile.TemporaryDirectory(prefix='fuse-debugger-break-') as directory:
    path = pathlib.Path(directory) / 'test.m'; binary = pathlib.Path(directory) / 'test'
    path.write_text(source)
    subprocess.run(['xcrun', 'clang', '-Wall', '-Wextra', '-Werror',
                    '-Wno-unused-parameter', '-framework', 'Foundation',
                    str(path), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == '__main__':
  main()
