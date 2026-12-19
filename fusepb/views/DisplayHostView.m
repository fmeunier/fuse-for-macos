/* DisplayHostView.m: Display presenter host
   Copyright (c) 2026 Fredrick Meunier

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#include <config.h>

#import "DisplayHostView.h"
#import "MetalDisplayView.h"
#import "EmulationSessionController.h"
#import "FuseController.h"

#include "input.h"
#include "ui/cocoa/cocoaui.h"

#define QZ_f 0x03

static const int64_t initial_window_timeout = 2 * NSEC_PER_SEC;

typedef NS_ENUM( NSUInteger, DisplayStartupState ) {
  DisplayWaitingForFrame,
  DisplayWaitingForVisibility,
  DisplayStarted
};

@implementation DisplayHostView
{
  BOOL first_frame_published; /* Worker only */
  DisplayStartupState startup_state; /* Main thread only */
}

-(void) awakeFromNib
{
  NSView *presenter_view;

  [super awakeFromNib];

  presenter_view = [[MetalDisplayView alloc] initWithFrame:[self bounds]];
  if( ![presenter_view conformsToProtocol:@protocol(DisplayPresenting)] ) {
    NSLog( @"%@ does not implement DisplayPresenting", [presenter_view class] );
    [presenter_view release];
    return;
  }

  display_presenter = (id <DisplayPresenting>)presenter_view;
  [presenter_view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [self addSubview:presenter_view];
  [presenter_view release];

  [[self window] setContentAspectRatio:NSMakeSize( 4.0, 3.0 )];
  [[EmulationSessionController instance] startWithDisplayPresenter:self];

  /* A debugger stop or pause can prevent the first frame indefinitely.
     Give normal startup time to publish, then show the window regardless. */
  dispatch_after( dispatch_time( DISPATCH_TIME_NOW, initial_window_timeout ),
                  dispatch_get_main_queue(), ^{ [self showInitialWindow]; } );
}

-(void) showInitialWindow
{
  if( startup_state != DisplayWaitingForFrame ||
      [[EmulationSessionController instance] isStopping] ) return;
  startup_state = DisplayWaitingForVisibility;
  NSWindow *window = [self window];
  if( ![window isVisible] ) {
    /* A startup debugger or alert may already have keyboard focus. */
    if( [NSApp keyWindow] ) [window orderFront:nil];
    else [window makeKeyAndOrderFront:nil];
  }
  [self startWhenVisible];
}

-(void) startWhenVisible
{
  /* Ordering a window front can precede actual visibility. Keep the first
     framebuffer ready until Metal can present it. */
  if( startup_state != DisplayWaitingForVisibility ||
      !( self.window.occlusionState & NSWindowOcclusionStateVisible ) ||
      [[EmulationSessionController instance] isStopping] ) return;
  startup_state = DisplayStarted;
  [self start];
}

-(void) windowDidChangeOcclusionState:(NSNotification *)notification
{
  [self startWhenVisible];
}

-(void) applyFramebuffer:(DisplayFramebuffer *)framebuffer
{
  [display_presenter applyFramebuffer:framebuffer];
}

-(DisplayFramebuffer *) acquireFramebuffer
{
  return [display_presenter acquireFramebuffer];
}

-(void) publishFramebuffer:(DisplayFramebuffer *)framebuffer
{
  [display_presenter publishFramebuffer:framebuffer];
  if( !first_frame_published ) {
    first_frame_published = YES;
    dispatch_async( dispatch_get_main_queue(), ^{ [self showInitialWindow]; } );
  }
}

-(void) removeFramebuffer
{
  [display_presenter removeFramebuffer];
}

-(void) applyOverlayState:(const DisplayOverlayState *)state
{
  [display_presenter applyOverlayState:state];
}

-(void) applyVideoPolicy:(DisplayVideoPolicy)policy
{
  [display_presenter applyVideoPolicy:policy];
}

-(void) performFullscreen
{
  [self fullscreen:nil];
}

-(void) start
{
  [display_presenter start];
}

-(void) shutdown
{
  [display_presenter shutdown];
}

-(IBAction) fullscreen:(id)sender
{
  [[self window] toggleFullScreen:sender];
  [[FuseController singleton] releaseCmdKeys:@"f" withCode:QZ_f];
}

-(void) windowWillEnterFullScreen:(NSNotification *)notification
{
  [[EmulationSessionController instance] setWindowFullscreen:YES];
}

-(void) requestRedraw
{
  [display_presenter requestRedraw];
}

-(void) windowDidEnterFullScreen:(NSNotification *)notification
{
  [self requestRedraw];
}

-(void) windowDidExitFullScreen:(NSNotification *)notification
{
  [self requestRedraw];
}

-(void) windowWillExitFullScreen:(NSNotification *)notification
{
  [[EmulationSessionController instance] setWindowFullscreen:NO];
}

-(void) windowDidFailToEnterFullScreen:(NSWindow *)window
{
  [[EmulationSessionController instance] setWindowFullscreen:NO];
}

-(void) windowDidFailToExitFullScreen:(NSWindow *)window
{
  [[EmulationSessionController instance] setWindowFullscreen:YES];
}

-(BOOL) validateMenuItem:(NSMenuItem *)menu_item
{
  if( [menu_item action] == @selector(zoom:) )
    return ![[EmulationSessionController instance] isFullscreen];

  return YES;
}

-(IBAction) zoom:(id)sender
{
  if( [[EmulationSessionController instance] isFullscreen] ) return;

  [display_presenter zoom:sender];
}

-(void) mouseMoved:(NSEvent *)event
{
  [[EmulationSessionController instance] mouseMoved:event];
}

-(void) mouseDragged:(NSEvent *)event
{
  [self mouseMoved:event];
}

-(void) rightMouseDragged:(NSEvent *)event
{
  [self mouseMoved:event];
}

-(void) mouseDown:(NSEvent *)event
{
  [[EmulationSessionController instance] mouseDown:event];
}

-(void) mouseUp:(NSEvent *)event
{
  [[EmulationSessionController instance] mouseUp:event];
}

-(void) rightMouseDown:(NSEvent *)event
{
  [[EmulationSessionController instance] rightMouseDown:event];
}

-(void) rightMouseUp:(NSEvent *)event
{
  [[EmulationSessionController instance] rightMouseUp:event];
}

-(void) otherMouseDown:(NSEvent *)event
{
  [[EmulationSessionController instance] otherMouseDown:event];
}

-(void) otherMouseUp:(NSEvent *)event
{
  [[EmulationSessionController instance] otherMouseUp:event];
}

-(void) flagsChanged:(NSEvent *)event
{
  [[EmulationSessionController instance] flagsChanged:event];
}

-(void) keyDown:(NSEvent *)event
{
  if( [[EmulationSessionController instance] isFullscreen] &&
      [[event charactersIgnoringModifiers] length] &&
      [[event charactersIgnoringModifiers] characterAtIndex:0] == 27 ) {
    [self fullscreen:nil];
    return;
  }

  [[EmulationSessionController instance] keyDown:event];
}

-(void) keyUp:(NSEvent *)event
{
  [[EmulationSessionController instance] keyUp:event];
}

-(BOOL) acceptsFirstResponder
{
  return YES;
}

-(void) windowWillClose:(NSNotification *)notification
{
  [[self window] setDelegate:nil];
  [[EmulationSessionController instance] stop];
  /* The session keeps this view alive and shuts down the presenter once
     the emulator has finished using its framebuffers. */
}

-(void) windowDidBecomeKey:(NSNotification *)notification
{
  [[EmulationSessionController instance] keyboardFocusGained];
}

-(void) windowDidResignKey:(NSNotification *)notification
{
  [[EmulationSessionController instance] keyboardReleaseAll];
}

-(BOOL) windowShouldClose:(id)window
{
  EmulationSessionController *session = [EmulationSessionController instance];

  if( close_approved || ![session isEmulatorRunning] ) return YES;
  if( close_check_pending ) return NO;
  if( !cocoaui_confirm( "Exit Fuse?" ) ) return NO;
  if( ![session isEmulatorRunning] ) return YES;

  /* Do not wait for an RPC: debugger exit can disconnect the emulator at
     any point while the main thread is checking whether it may close. */
  close_check_pending = YES;
  [session checkMediaChangedForClose];
  return NO;
}

-(void) completeCloseCheck:(BOOL)may_close
{
  close_check_pending = NO;
  if( !may_close ) return;

  close_approved = YES;
  [[self window] performClose:nil];
  close_approved = NO;
}

-(void) windowWillMiniaturize:(NSNotification *)notification
{
  [display_presenter windowWillMiniaturize:notification];
}

-(void) windowDidMiniaturize:(NSNotification *)notification
{
  [display_presenter windowDidMiniaturize:notification];
}

-(void) windowDidDeminiaturize:(NSNotification *)notification
{
  [display_presenter windowDidDeminiaturize:notification];
}

-(void) windowDidChangeScreen:(NSNotification *)notification
{
  [display_presenter windowDidChangeScreen:notification];
}

@end
