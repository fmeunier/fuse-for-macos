/* TapeBrowserController.m: Routines for dealing with the Tape Browser Panel
   Copyright (c) 2002-2004 Fredrick Meunier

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

#import "EmulationSessionController.h"
#import "TapeBrowserController.h"

@implementation TapeBrowserController

static TapeBrowserController *singleton;

+ (TapeBrowserController *)singleton
{
  return singleton;
}

- (id)init
{
  if( ( self = [super initWithWindowNibName:@"TapeBrowser"] ) ) {
    singleton = self;
    currentBlock = -1;
    [self setWindowFrameAutosaveName:@"TapeBrowserWindow"];
  }
  return self;
}

- (void)dealloc
{
  [NSNotificationCenter.defaultCenter removeObserver:self];
  if( singleton == self ) singleton = nil;
  [super dealloc];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
  NSInteger row = tapeBrowser.selectedRow;
  if( initialising || row < 0 || row >= tapeBrowser.numberOfRows || row == currentBlock ) return;
  [[EmulationSessionController instance] selectTapeBlock:(int)row generation:generation];
}

- (IBAction)apply:(id)sender
{
  [self.window close];
}

- (void)showWindow:(id)sender
{
  [super showWindow:sender];
  [[EmulationSessionController instance] setTapeBrowserVisible:YES];
}

- (void)windowDidLoad
{
  [super windowDidLoad];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(browserWillClose:)
    name:NSWindowWillCloseNotification object:self.window];
}

- (void)browserWillClose:(NSNotification *)notification
{
  [[EmulationSessionController instance] setTapeBrowserVisible:NO];
}

- (void)applySnapshot:(NSDictionary *)snapshot
{
  if( [[EmulationSessionController instance] isStopping] ) return;
  initialising = YES;
  unsigned long next = [snapshot[@"generation"] unsignedLongValue];
  if( generation != next ) {
    generation = next;
    [tapeController setContent:snapshot[@"rows"]];
    [infoController setContent:snapshot[@"archive"]];
  }
  currentBlock = [snapshot[@"current"] integerValue];
  [tapeController setSelectionIndex:currentBlock < 0 ? NSNotFound : (NSUInteger)currentBlock];
  self.window.documentEdited = [snapshot[@"modified"] boolValue];
  initialising = NO;
}

@synthesize tapeController;
@synthesize infoController;
@end
