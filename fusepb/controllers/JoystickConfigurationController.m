/* JoystickConfigurationController.m: Routines for dealing with the joystick configuration panel
   Copyright (c) 2004 Fredrick Meunier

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

#import "JoystickConfigurationController.h"

@interface JoystickConfigurationContainerView : NSView

- (void)configureForTargetNumber:(NSNumber *)targetNumber
                           xAxis:(NSNumber *)xAxis
                           yAxis:(NSNumber *)yAxis
                      fireValues:(NSArray *)fireValues;
- (NSDictionary *)defaultsValues;

@end

@interface JoystickConfigurationController () <NSWindowDelegate>
@end

@implementation JoystickConfigurationController

- (id)init
{
  self = [super initWithWindowNibName:@"JoystickConfiguration"];
  [self setWindowFrameAutosaveName:@"JoystickConfigurationSwiftUIWindow"];
  return self;
}

- (void)awakeFromNib
{
  NSWindow *window = [self window];
  [window setDelegate:self];
  [window setContentMinSize:NSMakeSize( 696, 312 )];
  [window setContentSize:NSMakeSize( 696, 312 )];

  containerView = [[JoystickConfigurationContainerView alloc]
                    initWithFrame:[contentContainer bounds]];
  [containerView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [contentContainer addSubview:containerView];
}

- (void)dealloc
{
  [containerView release];
  [super dealloc];
}

- (IBAction)apply:(id)sender
{
  NSDictionary *values = [containerView defaultsValues];
  for( NSString *key in values ) [draftStore setObject:values[key] forKey:key];
  [self cancel:self];
}

- (IBAction)cancel:(id)sender
{
  [NSApp stopModal];
  [[self window] close];
}

- (void)windowWillClose:(NSNotification *)notification
{
  if( [notification object] == [self window] && [NSApp modalWindow] == [self window] ) {
    [NSApp stopModal];
  }
}

- (void)showWindow:(id)sender draftStore:(NSUserDefaults *)store
{
  NSInteger slot = [sender tag];
  if( !store || ( slot != 1 && slot != 2 ) ) return;

  /* Load the nib before configuring the first presentation. Reopening within
     Settings must see the preceding Apply, not the running joystick state. */
  NSWindow *window = [self window];
  NSMutableArray *buttons = [NSMutableArray arrayWithCapacity:15];
  for( int button = 1; button <= 15; button++ ) {
    NSString *key = [NSString stringWithFormat:@"joystick%ldfire%d", (long)slot, button];
    [buttons addObject:@([store integerForKey:key])];
  }
  NSString *x = [NSString stringWithFormat:@"joy%ldx", (long)slot];
  NSString *y = [NSString stringWithFormat:@"joy%ldy", (long)slot];
  [containerView configureForTargetNumber:@(slot)
                                   xAxis:@([store integerForKey:x])
                                   yAxis:@([store integerForKey:y])
                              fireValues:buttons];
  draftStore = [store retain];
  @try {
    [super showWindow:sender];
    [NSApp runModalForWindow:window];
  } @finally {
    [draftStore release];
    draftStore = nil;
  }
}

@end
