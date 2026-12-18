/* PokeMemoryController.m: Routines for dealing with the POKE window
   Copyright (c) 2012 Fredrick Meunier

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

#import "PokeMemoryController.h"

#import "EmulationSessionController.h"

@implementation PokeMemoryController

- (id)init
{
  self = [super initWithWindowNibName:@"PokeMemory"];
  if( self ) [self setWindowFrameAutosaveName:@"PokeMemoryWindow"];
  return self;
}

- (void)windowWillClose:(NSNotification *)notification
{
  [NSApp stopModal];
}

- (int)byteForTrainer:(NSString *)name
{
  NSAlert *alert = [[[NSAlert alloc] init] autorelease];
  alert.messageText = name;
  alert.informativeText = @"Enter a value from 0 to 255.";
  NSTextField *field = [[[NSTextField alloc] initWithFrame:NSMakeRect( 0, 0, 160, 24 )] autorelease];
  alert.accessoryView = field;
  [alert addButtonWithTitle:@"Apply"];
  [alert addButtonWithTitle:@"Cancel"];
  alert.window.initialFirstResponder = field;
  while( [alert runModal] == NSAlertFirstButtonReturn ) {
    NSScanner *scanner = [NSScanner scannerWithString:field.stringValue];
    int value;
    if( [scanner scanInt:&value] && scanner.isAtEnd && value >= 0 && value <= 255 ) return value;
    NSBeep();
  }
  return -1;
}

- (BOOL)tableView:(NSTableView *)table shouldEditTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
  return ![trainersController.arrangedObjects[row][@"disabled"] boolValue];
}

- (void)showWindow:(id)sender
{
  if( self.window.isVisible ) return;
  EmulationSessionController *session = [EmulationSessionController instance];
  [session pause];
  NSArray *snapshot = [[session trainerSnapshot] retain];
  if( snapshot ) {
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:snapshot.count];
    for( NSDictionary *entry in snapshot )
      [rows addObject:[NSMutableDictionary dictionaryWithDictionary:entry]];
    [trainersController setContent:rows];
    [super showWindow:sender];
    [trainers reloadData];
    [NSApp runModalForWindow:self.window];
    for( NSDictionary *row in rows ) {
      NSUInteger index = [row[@"index"] unsignedIntegerValue];
      BOOL enabled = [row[@"active"] boolValue];
      if( [row[@"disabled"] boolValue] || enabled == [snapshot[index][@"active"] boolValue] ) continue;
      int value = -1;
      if( enabled && [row[@"asksValue"] boolValue] ) {
        value = [self byteForTrainer:row[@"trainer"]];
        if( value < 0 ) continue;
      }
      if( ![session setTrainer:index generation:[row[@"generation"] unsignedLongLongValue]
                       enabled:enabled value:value] ) {
        NSBeep();
        break;
      }
    }
    [trainersController setContent:nil];
    [snapshot release];
  }
  [session unpause];
}

@synthesize trainersController;

@end
