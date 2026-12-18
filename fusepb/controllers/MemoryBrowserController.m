/* MemoryBrowserController.m: Routines for dealing with the Memory Browser Panel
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

#import "MemoryBrowserController.h"
#import "EmulationSessionController.h"

@implementation MemoryBrowserController

- (id)init
{
  self = [super initWithWindowNibName:@"MemoryBrowser"];
  [self setWindowFrameAutosaveName:@"MemoryBrowserWindow"];
  return self;
}

- (void)showWindow:(id)sender
{
  EmulationSessionController *session = [EmulationSessionController instance];
  if( snapshot || [session isStopping] ) return;

  [session pause];
  snapshot = [[session mappedMemorySnapshot] retain];
  if( snapshot.length == 0x10000 ) {
    [super showWindow:sender];
    [memoryBrowser reloadData];
    [NSApp runModalForWindow:self.window];
  }
  [snapshot release];
  snapshot = nil;
  [memoryBrowser reloadData];
  [session unpause];
}

- (void)windowWillClose:(NSNotification *)notification
{
  if( NSApp.modalWindow == self.window ) [NSApp stopModal];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
  return (NSInteger)( snapshot.length / 16 );
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row
{
  if( row < 0 || row >= [self numberOfRowsInTableView:table] ) return nil;
  NSUInteger address = (NSUInteger)row * 16;
  if( [col.identifier isEqualToString:@"address"] )
    return [NSString stringWithFormat:@"%04lX", (unsigned long)address];

  const unsigned char *bytes = snapshot.bytes;
  BOOL hex = [col.identifier isEqualToString:@"hex"];
  NSMutableString *text = [NSMutableString stringWithCapacity:hex ? 48 : 16];
  for( NSUInteger i = address; i < address + 16; i++ ) {
    unsigned char b = bytes[i];
    if( hex ) [text appendFormat:@"%02X ", b];
    else [text appendFormat:@"%c", b >= 32 && b < 127 ? b : '.'];
  }
  return text;
}

- (BOOL)tableView:(NSTableView *)aTableView shouldSelectRow:(NSInteger)rowIndex
{
  return NO;
}

@end
