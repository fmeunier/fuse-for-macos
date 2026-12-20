/* DebuggerController.h: Routines for dealing with the Debugger Panel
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

#import <AppKit/AppKit.h>

typedef void (^DebuggerRequest)(unsigned long long generation, unsigned short top,
                                NSString *command);

@interface DebuggerController : NSWindowController <NSTableViewDataSource, NSTableViewDelegate> {
  NSDictionary *workerDisplay;
  DebuggerRequest workerRequest;
  BOOL requestPending;
  IBOutlet NSButton *continueButton;
  IBOutlet NSButton *breakButton;
  IBOutlet NSTextField *PCText;
  IBOutlet NSTextField *SPText;
  IBOutlet NSTextField *AFText;
  IBOutlet NSTextField *AF_Text;
  IBOutlet NSTextField *BCText;
  IBOutlet NSTextField *BC_Text;
  IBOutlet NSTextField *DEText;
  IBOutlet NSTextField *DE_Text;
  IBOutlet NSTextField *HLText;
  IBOutlet NSTextField *HL_Text;
  IBOutlet NSTextField *IXText;
  IBOutlet NSTextField *IYText;
  IBOutlet NSTextField *IText;
  IBOutlet NSTextField *RText;
  IBOutlet NSTextField *tStates;
  IBOutlet NSTextField *IMText;
  IBOutlet NSTextField *ULAText;
  IBOutlet NSTextField *IFF1Text;
  IBOutlet NSTextField *IFF2Text;
  IBOutlet NSTextField *AYText;
  IBOutlet NSTextField *mem128;
  IBOutlet NSTextField *memPlus3;
  IBOutlet NSTextField *timexDEC;
  IBOutlet NSTextField *timexHSR;
  IBOutlet NSTextField *zxcf;
  IBOutlet NSTextField *flags;
  IBOutlet NSTextField *entry;
  IBOutlet NSTableView *dissasembly;
  IBOutlet NSTableView *stack;
  IBOutlet NSTableView *breakpoints;
  IBOutlet NSTableView *events;
  IBOutlet NSTableView *memoryMap;
  IBOutlet NSTextField *z80Halted;
}
+ (DebuggerController *)singleton;
- (void)showWorkerDisplay:(NSDictionary *)display request:(DebuggerRequest)request;
- (void)workerResumed:(unsigned long long)generation;
- (void)workerRejectedCommand:(unsigned long long)generation;
- (IBAction)debugger_cmd_evaluate:(id)sender;
- (IBAction)debugger_done_step:(id)sender;
- (IBAction)debugger_done_continue:(id)sender;
- (IBAction)debugger_break:(id)sender;
@end
