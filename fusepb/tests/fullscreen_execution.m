/* fullscreen_execution.m: paused full-screen Metal presentation regression
   Copyright (c) 2026 Fredrick Meunier

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License along
   with this program; if not, write to the Free Software Foundation, Inc.,
   51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
*/

#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>

#include <assert.h>

@interface EmulationSessionController : NSObject
+ (instancetype)instance;
- (void)pause;
- (BOOL)isFullscreen;
- (NSDictionary *)settingsSnapshot;
@end

/* Only linked into the isolated test app. State belongs to the main thread. */
static enum {
  STARTING, ENTERING, WAIT_FULL, LEAVING, WAIT_WINDOW, FINISHED
} phase;
static __weak NSWindow *display;
static __weak NSView *presenter;
static NSUInteger lastDrawn, pausedPublication, windowPolicy;
static CGSize windowSize;
static void (*trackDraw)(id, SEL, id, id, id, NSUInteger);

static void
toggle_fullscreen( void )
{
  for( NSMenuItem *top in NSApp.mainMenu.itemArray ) {
    for( NSMenuItem *item in top.submenu.itemArray ) {
      if( item.action != NSSelectorFromString( @"fullscreen:" ) ) continue;
      assert( [item.keyEquivalent isEqual:@"f"] );
      [item.menu update];
      assert( item.enabled );
      [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]];
      return;
    }
  }
  assert( 0 && "Missing Fullscreen menu action" );
}

static void
observe_draw( id view, SEL selector, id buffer, id<CAMetalDrawable> drawable,
              id slot, NSUInteger publication )
{
  assert( NSThread.isMainThread );
  CGSize size = CGSizeMake( drawable.texture.width, drawable.texture.height );
  if( phase == STARTING ) {
    lastDrawn = publication;
    presenter = view;
    display = presenter.window;
    windowSize = size;
  } else if( phase == WAIT_FULL || phase == WAIT_WINDOW ) {
    BOOL full = phase == WAIT_FULL;
    [drawable addPresentedHandler:^(id<MTLDrawable> shown) {
      /* GPU completion alone is insufficient: a skipped drawable reports 0. */
      if( shown.presentedTime == 0 ) return;
      dispatch_async( dispatch_get_main_queue(), ^{
        if( phase != ( full ? WAIT_FULL : WAIT_WINDOW ) ) return;
        assert( publication == pausedPublication );
        EmulationSessionController *session = [EmulationSessionController instance];
        assert( session.isFullscreen == full );
        assert( [[session settingsSnapshot][@"fullscreen"] isEqual:@(full)] );
        NSUInteger policy = [[presenter valueForKey:@"video_policy"] unsignedIntegerValue];
        assert( ( policy != windowPolicy ) == full );
        assert( !!( display.styleMask & NSWindowStyleMaskFullScreen ) == full );
        if( !full ) assert( CGSizeEqualToSize( size, windowSize ) );
        fprintf( stderr, "fullscreen: presented %s %.0fx%.0f publication %lu\n",
                 full ? "full" : "window", size.width, size.height, publication );
        if( full ) {
          phase = LEAVING;
          toggle_fullscreen();
        } else {
          phase = FINISHED;
          [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0];
        }
      });
    }];
  }
  trackDraw( view, selector, buffer, drawable, slot, publication );
}

@interface FullscreenProbe : NSObject
@end

@implementation FullscreenProbe
+ (void)load
{
  Method method = class_getInstanceMethod( NSClassFromString( @"MetalDisplayView" ),
    NSSelectorFromString( @"trackDraw:drawable:slot:publication:" ) );
  assert( method );
  trackDraw = (void *)method_setImplementation( method, (IMP)observe_draw );
  dispatch_async( dispatch_get_main_queue(), ^{
    [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
      if( !NSApp.active ) [NSApp activateIgnoringOtherApps:YES];
      /* Do not mistake a first-frame startup retry for a resize draw. */
      if( !display.visible || lastDrawn < 2 ) return;
      if( !display.keyWindow ) {
        [display makeKeyAndOrderFront:nil];
        return;
      }
      [timer invalidate];
      [[EmulationSessionController instance] pause];
      /* Pause is synchronous: publication is now stable, even if the latest
         frame is still waiting for its first draw. */
      windowPolicy = [[presenter valueForKey:@"video_policy"] unsignedIntegerValue];
      pausedPublication = [[presenter valueForKey:@"publication"] unsignedIntegerValue];
      assert( pausedPublication );
      fprintf( stderr, "fullscreen: paused publication %lu\n", pausedPublication );
      NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
      [center addObserverForName:NSWindowDidEnterFullScreenNotification object:display queue:nil
                      usingBlock:^(NSNotification *note) { phase = WAIT_FULL; }];
      [center addObserverForName:NSWindowDidExitFullScreenNotification object:display queue:nil
                      usingBlock:^(NSNotification *note) { phase = WAIT_WINDOW; }];
      phase = ENTERING;
      toggle_fullscreen();
    }];
  });
}
@end
