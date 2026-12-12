#!/usr/bin/env python3
"""Exercise Metal slot ownership with deterministic completion/presentation ordering."""
from pathlib import Path
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parents[1] / 'views/MetalDisplayView.m'


def method(source, signature):
  start = source.index(signature)
  return source[start:source.index('\n}', start) + 2]


HARNESS = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
@protocol MTLDrawable
@property double presentedTime;
- (void)addPresentedHandler:(void (^)(id<MTLDrawable>))handler;
@end
@protocol MTLCommandBuffer
- (void)addCompletedHandler:(void (^)(id<MTLCommandBuffer>))handler;
@end
@interface Draw : NSObject <MTLDrawable, MTLCommandBuffer>
@property double presentedTime;
@property(copy) void (^present)(id<MTLDrawable>);
@property(copy) void (^complete)(id<MTLCommandBuffer>);
@end
@implementation Draw
- (void)addPresentedHandler:(void (^)(id<MTLDrawable>))handler { self.present = handler; }
- (void)addCompletedHandler:(void (^)(id<MTLCommandBuffer>))handler { self.complete = handler; }
@end

typedef int DisplayFramebuffer;
@interface DisplayFramebufferSlot : NSObject {
@public DisplayFramebuffer framebuffer; DisplayFramebufferSlotState state;
}
@end
@implementation DisplayFramebufferSlot
@end
@interface Presenter : NSObject {
@public
  NSLock *framebuffer_slot_lock;
  NSArray *framebuffer_slots;
  NSMutableArray *in_flight_command_buffers;
  NSUInteger publication, initial_draws_remaining;
  BOOL accepting_framebuffers;
}
@end
@implementation Presenter
METHODS
@end

static Draw *submit(Presenter *p, DisplayFramebufferSlot *slot) {
  assert(slot->state == DISPLAY_FRAMEBUFFER_SLOT_READY);
  slot->state = DISPLAY_FRAMEBUFFER_SLOT_IN_FLIGHT;
  Draw *draw = [Draw new];
  [p trackDraw:draw drawable:draw slot:slot publication:p->publication];
  return draw;
}

int main(void) {
  @autoreleasepool {
    for (int mode = 0; mode < 5; mode++) {
      Presenter *p = [Presenter new];
      DisplayFramebufferSlot *a = [DisplayFramebufferSlot new], *b = [DisplayFramebufferSlot new];
      p->framebuffer_slots = @[a, b];
      p->framebuffer_slot_lock = [NSLock new];
      p->in_flight_command_buffers = [NSMutableArray array];
      p->accepting_framebuffers = YES;
      [p publishFramebuffer:&a->framebuffer];
      if (mode == 0) {
        for (int i = 0; i < INITIAL_DRAW_LIMIT; i++) {
          Draw *draw = submit(p, a);
          draw.present(draw); /* presentedTime == 0: skipped */
          draw.complete(draw);
        }
      } else {
        Draw *draw = submit(p, a);
        draw.presentedTime = 1;
        if (mode == 1) { draw.present(draw); draw.complete(draw); }
        if (mode == 2) { draw.complete(draw); draw.present(draw); }
        if (mode == 3) {
          [p publishFramebuffer:&b->framebuffer];
          draw.complete(draw);
          assert(b->state == DISPLAY_FRAMEBUFFER_SLOT_READY);
          Draw *newer = submit(p, b);
          assert(!newer.present);
          newer.complete(newer);
          [p publishFramebuffer:&a->framebuffer];
          draw.present(draw); /* Delayed callback must not discard a reused slot. */
          Draw *reused = submit(p, a);
          reused.complete(reused);
        }
        if (mode == 4) { p->accepting_framebuffers = NO; draw.complete(draw); }
      }
      assert(a->state == DISPLAY_FRAMEBUFFER_SLOT_WRITABLE);
      assert(!p->in_flight_command_buffers.count);
    }
  }
  puts("initial-draw: passed (retry limit, callback ordering, replacement and shutdown)");
}
'''


def main():
  source = SOURCE.read_text()
  start = source.index('typedef enum {\n  DISPLAY_FRAMEBUFFER_SLOT_WRITABLE')
  types = source[start:source.index('@interface DisplayFramebufferSlot', start)]
  limit = next(line for line in source.splitlines() if line.startswith('#define INITIAL_DRAW_LIMIT '))
  methods = '\n'.join(method(source, name) for name in
                      ('-(void) trackDraw:', '-(void) publishFramebuffer:'))
  with tempfile.TemporaryDirectory(prefix='fuse-initial-draw-') as folder:
    path = Path(folder) / 'main.m'
    path.write_text(limit + '\n' + types + HARNESS.replace('METHODS', methods))
    binary = path.with_suffix('')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror',
                    '-framework', 'Foundation', str(path), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=10)


if __name__ == '__main__':
  main()
