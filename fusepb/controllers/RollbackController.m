/* RollbackController.m: Routines for dealing with the Rollback Panel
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

#import "RollbackController.h"
#import "EmulationSessionController.h"

@implementation RollbackController

- (id)init
{
  return [super initWithWindowNibName:@"Rollback"];
}

- (void)windowDidLoad
{
  [super windowDidLoad];
  [self setWindowFrameAutosaveName:@"RollbackWindow"];
  self.window.delegate = self;
  [rollbackPoints setTarget:self];
  [rollbackPoints setDoubleAction:@selector(rollbackPointsDoubleAction:)];
}

- (void)showWindow:(id)sender
{
  EmulationSessionController *session = [EmulationSessionController instance];
  if( frames || [session isStopping] ) return;
  [session pause];
  NSDictionary *snapshot = [[session rollbackSnapshot] retain];
  if( snapshot ) {
    frames = snapshot[@"frames"];
    [super showWindow:sender];
    [rollbackPoints reloadData];
    [rollbackPoints deselectAll:self];
    [okButton setEnabled:NO];

    NSModalResponse response = [NSApp runModalForWindow:self.window];
    NSInteger point = response == NSModalResponseOK ? rollbackPoints.selectedRow : -1;
    [self.window close];
    frames = nil;
    [rollbackPoints reloadData];

    /* End this panel before a restore can ask about joystick mappings. */
    if( ![session rollbackTo:point snapshot:snapshot] && point >= 0 ) NSBeep();
    [snapshot release];
  }
  [session unpause];
}

- (IBAction)apply:(id)sender
{
  NSInteger row = rollbackPoints.selectedRow;
  if( row >= 0 && (NSUInteger)row < frames.count ) [NSApp stopModalWithCode:NSModalResponseOK];
}

- (IBAction)cancel:(id)sender
{
  [NSApp stopModalWithCode:NSModalResponseCancel];
}

- (BOOL)windowShouldClose:(NSWindow *)window
{
  if( NSApp.modalWindow != window ) return YES;
  [self cancel:self];
  return NO;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
  return frames.count;
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
  if( row < 0 || (NSUInteger)row >= frames.count ) return nil;
  /* Retain the existing 50-frame time labels; selection uses the ordinal. */
  return [NSString stringWithFormat:@"%.2f", [frames[row] doubleValue] / 50.0];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
  NSInteger row = rollbackPoints.selectedRow;
  [okButton setEnabled:row >= 0 && (NSUInteger)row < frames.count];
}

- (void)rollbackPointsDoubleAction:(id)sender
{
  if( rollbackPoints.clickedRow >= 0 && rollbackPoints.clickedRow == rollbackPoints.selectedRow )
    [self apply:sender];
}

@end
