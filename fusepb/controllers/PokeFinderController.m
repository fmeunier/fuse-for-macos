/* PokeFinderController.m: Routines for dealing with the Poke Finder Panel
   Copyright (c) 2003 Fredrick Meunier

   $Id$

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License
   along with this program; if not, write to the Free Software
   Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111-1307 USA

   Author contact information:

   E-mail: pak21-fuse@srcf.ucam.org

*/
#include <config.h>

#import "PokeFinderController.h"
#import "EmulationSessionController.h"

/* Match the Objective-C bridge used by the other SwiftUI containers. */
@interface PokeFinderContainerView : NSView
@property(copy) void (^searchHandler)(NSInteger);
@property(copy) void (^incrementHandler)(void);
@property(copy) void (^decrementHandler)(void);
@property(copy) void (^resetHandler)(void);
@property(copy) void (^closeHandler)(void);
@property(copy) void (^breakpointHandler)(NSInteger, NSInteger);
- (void)updateWithCount:(NSInteger)count locations:(NSArray *)locations;
@end

@implementation PokeFinderController

- (BOOL)performSearch:(PokeFinderCommand)command value:(NSInteger)value
{
  NSDictionary *result = [[EmulationSessionController instance] pokeFinder:command value:value];
  if( !result ) return NO;
  [(PokeFinderContainerView *)self.window.contentView
    updateWithCount:[result[@"count"] integerValue] locations:result[@"locations"]];
  return YES;
}

- (id)init
{
  NSWindow *window = [[NSWindow alloc]
    initWithContentRect:NSMakeRect( 0, 0, 360, 420 )
              styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                         NSWindowStyleMaskResizable)
                backing:NSBackingStoreBuffered defer:NO];
  self = [super initWithWindow:window];
  [window release];
  if( !self ) return nil;

  [window setTitle:@"Poke Finder"];
  [window setContentMinSize:NSMakeSize( 320, 380 )];
  [window setDelegate:self];
  [window center];
  [self setWindowFrameAutosaveName:@"PokeFinderCompactWindow"];

  PokeFinderContainerView *container = [[PokeFinderContainerView alloc]
    initWithFrame:[[window contentView] bounds]];
  /* The controller owns the content view; blocks must not retain it back. */
  __block PokeFinderController *controller = self;
  container.searchHandler = ^(NSInteger value) {
    [controller performSearch:PokeFinderExact value:value];
  };
  container.incrementHandler = ^{
    [controller performSearch:PokeFinderIncremented value:0];
  };
  container.decrementHandler = ^{
    [controller performSearch:PokeFinderDecremented value:0];
  };
  container.resetHandler = ^{
    [controller performSearch:PokeFinderReset value:0];
  };
  container.closeHandler = ^{ [[controller window] close]; };
  container.breakpointHandler = ^(NSInteger bank, NSInteger offset) {
    if( ![[EmulationSessionController instance] watchPokeBank:bank offset:offset] )
      [controller performSearch:PokeFinderOpen value:0];
  };
  [window setContentView:container];
  [container release];
  return self;
}

- (void)showWindow:(id)sender
{
  if( [[self window] isVisible] ) {
    [[self window] makeKeyAndOrderFront:sender];
    return;
  }

  EmulationSessionController *session = [EmulationSessionController instance];
  if( [session isStopping] ) return;
  [session pause];
  if( [self performSearch:PokeFinderOpen value:0] ) {
    [super showWindow:sender];
    [NSApp runModalForWindow:[self window]];
    [[self window] orderOut:nil];
  }
  [session unpause];
}

- (void)windowWillClose:(NSNotification *)notification
{
  if( [NSApp modalWindow] == [self window] ) [NSApp stopModal];
}

@end
