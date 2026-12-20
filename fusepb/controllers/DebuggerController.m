/* DebuggerController.m: Routines for dealing with the Debugger Panel
   Copyright (c) 2002-2003 Fredrick Meunier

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

#import "DebuggerController.h"
#import "EmulationSessionController.h"

#include <config.h>
#include <libspectrum.h>
#include "z80/z80.h"

@implementation DebuggerController

+ (DebuggerController *)singleton
{
  static DebuggerController *singleton;
  NSAssert( [NSThread isMainThread], @"Debugger windows belong to AppKit" );
  if( !singleton ) singleton = [[self alloc] initWithWindowNibName:@"Debugger"];
  return singleton;
}

- (void)windowDidLoad
{
  [super windowDidLoad];
  [self setWindowFrameAutosaveName:@"DebuggerWindow"];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleWillClose:)
                                               name:NSWindowWillCloseNotification object:self.window];
  [events setTarget:self];
  [events setDoubleAction:@selector(eventsDoubleAction:)];
  [stack setTarget:self];
  [stack setDoubleAction:@selector(stackDoubleAction:)];
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [workerDisplay release];
  [workerRequest release];
  [super dealloc];
}

/* The worker owns the stop. AppKit only holds values and a command sink;
   never enter a modal loop or run the CPU from an action. */
- (void)showWorkerDisplay:(NSDictionary *)display request:(DebuggerRequest)request
{
  NSAssert( [NSThread isMainThread], @"Debugger display must run on AppKit" );
  if( [display[@"generation"] unsignedLongLongValue] <=
      [workerDisplay[@"generation"] unsignedLongLongValue] ) return;

  [workerDisplay release];
  workerDisplay = [display retain];
  DebuggerRequest previous = workerRequest;
  workerRequest = [request copy];
  [previous release];
  requestPending = NO;
  [self showWindow:nil];
  [continueButton setEnabled:YES];
  [breakButton setEnabled:NO];
  [entry setEnabled:YES];

  processor cpu;
  [display[@"registers"] getBytes:&cpu length:sizeof( cpu )];
  BOOL decimal = [display[@"decimal"] boolValue];
  NSString *word = decimal ? @"%5d" : @"0x%04X";
  NSString *byte = decimal ? @"%3d" : @"0x%02X";
  NSTextField *fields[] = { PCText, SPText, AFText, AF_Text, BCText, BC_Text,
                            DEText, DE_Text, HLText, HL_Text, IXText, IYText };
  libspectrum_word values[] = { cpu.pc.w, cpu.sp.w, cpu.af.w, cpu.af_.w,
    cpu.bc.w, cpu.bc_.w, cpu.de.w, cpu.de_.w, cpu.hl.w, cpu.hl_.w, cpu.ix.w, cpu.iy.w };
  for( size_t i = 0; i < sizeof( values ) / sizeof( values[0] ); i++ )
    [fields[i] setStringValue:[NSString stringWithFormat:word, values[i]]];
  [IText setStringValue:[NSString stringWithFormat:byte, cpu.i]];
  [RText setStringValue:[NSString stringWithFormat:byte, (cpu.r & 0x7f) | (cpu.r7 & 0x80)]];
  [IMText setIntValue:cpu.im];
  [IFF1Text setIntValue:cpu.iff1];
  [IFF2Text setIntValue:cpu.iff2];
  [z80Halted setIntValue:cpu.halted];
  char bits[9] = { 0 };
  for( int i = 0; i < 8; i++ ) bits[i] = cpu.af.b.l & ( 0x80 >> i ) ? '1' : '0';
  [flags setStringValue:@(bits)];

  NSDictionary *hardware = display[@"hardware"];
  int caps = [hardware[@"capabilities"] intValue];
  int timex = LIBSPECTRUM_MACHINE_CAPABILITY_TIMEX_MEMORY | LIBSPECTRUM_MACHINE_CAPABILITY_SE_MEMORY;
  [tStates setStringValue:[NSString stringWithFormat:@"%5u", [hardware[@"tstates"] unsignedIntValue]]];
  [ULAText setStringValue:[NSString stringWithFormat:byte, [hardware[@"ula"] intValue]]];
  NSTextField *ports[] = { AYText, mem128, memPlus3, timexDEC, timexHSR, zxcf };
  NSArray *keys = @[ @"ay", @"mem128", @"memPlus3", @"timexDEC", @"timexHSR", @"zxcf" ];
  int available[] = { caps & LIBSPECTRUM_MACHINE_CAPABILITY_AY,
    caps & LIBSPECTRUM_MACHINE_CAPABILITY_128_MEMORY, caps & LIBSPECTRUM_MACHINE_CAPABILITY_PLUS3_MEMORY,
    caps & ( timex | LIBSPECTRUM_MACHINE_CAPABILITY_TIMEX_VIDEO ), caps & timex,
    hardware[@"zxcf"] != [NSNull null] };
  for( NSUInteger i = 0; i < keys.count; i++ )
    [ports[i] setStringValue:available[i] ? [NSString stringWithFormat:byte,
      [hardware[keys[i]] intValue]] : @"NA"];
  [dissasembly reloadData];
  [stack reloadData];
  [breakpoints reloadData];
  [events reloadData];
  [memoryMap reloadData];
}

- (void)workerResumed:(unsigned long long)generation
{
  if( generation != [workerDisplay[@"generation"] unsignedLongLongValue] ) return;
  [continueButton setEnabled:NO];
  [entry setEnabled:NO];
  [breakButton setEnabled:YES];
  requestPending = YES;
}

- (void)workerRejectedCommand:(unsigned long long)generation
{
  if( generation != [workerDisplay[@"generation"] unsignedLongLongValue] || breakButton.enabled ) return;
  requestPending = NO;
  [continueButton setEnabled:YES];
  [entry setEnabled:YES];
}

- (void)sendWorkerCommand:(NSString *)command
{
  if( !workerRequest || requestPending || !command.length ) return;
  requestPending = YES;
  [continueButton setEnabled:NO];
  [entry setEnabled:NO];
  workerRequest( [workerDisplay[@"generation"] unsignedLongLongValue],
                 [workerDisplay[@"top"] unsignedShortValue], command );
}

- (void)handleWillClose:(NSNotification *)note
{
  [self sendWorkerCommand:@"continue"];
}

- (void)eventsDoubleAction:(id)sender
{
  NSInteger row = [events clickedRow];
  NSArray *rows = workerDisplay[@"events"];
  if( row >= 0 && (NSUInteger)row < rows.count )
    [self sendWorkerCommand:[NSString stringWithFormat:@"tbreak time %@\ncontinue", rows[row][@"time"]]];
}

- (void)stackDoubleAction:(id)sender
{
  NSInteger row = [stack clickedRow];
  NSArray *rows = workerDisplay[@"stack"];
  if( row >= 0 && (NSUInteger)row < rows.count )
    [self sendWorkerCommand:[NSString stringWithFormat:@"tbreak %@\ncontinue", rows[row][@"destination"]]];
}

- (IBAction)debugger_cmd_evaluate:(id)sender
{
  [self sendWorkerCommand:[entry stringValue]];
}

- (IBAction)debugger_done_step:(id)sender
{
  [self sendWorkerCommand:@"step"];
}

- (IBAction)debugger_done_continue:(id)sender
{
  [self sendWorkerCommand:@"continue"];
}

- (IBAction)debugger_break:(id)sender
{
  [[EmulationSessionController instance] cocoaBreak];
  [continueButton setEnabled:YES];
  [breakButton setEnabled:NO];
}

- (NSArray *)workerRows:(NSTableView *)table
{
  if( table == dissasembly ) return workerDisplay[@"instructions"];
  if( table == stack ) return workerDisplay[@"stack"];
  if( table == breakpoints ) return workerDisplay[@"breakpoints"];
  if( table == events ) return workerDisplay[@"events"];
  if( table == memoryMap ) return workerDisplay[@"pages"];
  return nil;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
  return [[self workerRows:table] count];
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row
{
  NSArray *rows = [self workerRows:table];
  if( row < 0 || (NSUInteger)row >= rows.count ) return nil;
  return rows[row][col.identifier];
}

- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row
{
  return NO;
}

@end
