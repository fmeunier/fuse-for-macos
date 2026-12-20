/* Emulator.h: Implementation for the Emulator class
   Copyright (c) 2006-2007 Fredrick Meunier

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

   E-mail: fredm@spamcop.net

*/

#import <Cocoa/Cocoa.h>
#import "LoggingCommand.h"
#import "RecordingState.h"
#import "PokeFinderCommand.h"

#include <libspectrum.h>

#include "input.h"
#include "machines/specplus3.h"
#include "peripherals/disk/beta.h"
#include "ui/ui.h"

@class EmulationSessionController;

typedef NS_ENUM( NSUInteger, RuntimeMediaQuestion ) {
  RuntimeTapeSave, RuntimeDiskSave, RuntimeDiskMerge, RuntimeMicrodriveSave
};

BOOL cocoa_capture_machine_error( const char *message );

@interface Emulator : NSObject
{
  int isPaused;
  BOOL hostPauseOwned;
  BOOL releasePending;
  BOOL decisionPending;
  uint64_t pendingMediaID;
  RuntimeMediaQuestion pendingMediaQuestion;
  NSString *pendingMediaPath;
  struct cocoa_parked_startup *parkedStartup;
  struct settings_info *launchSettings;
  BOOL audioWaiting;
  NSString *machineFailure;
  RecordingState publishedRecordingState;
  NSUInteger publishedMachineControls;
  NSMutableArray *hostDiagnostics;
  void (^receiveDiagnostics)(NSArray *);
  NSDictionary *exitPreferences;
  NSMutableSet *temporaryLaunchKeys;
  NSTimer* timer;
  CFAbsoluteTime time;
  float timerInterval;

  GHashTable *unicode_keysyms_hash;
  GHashTable *recreated_keysyms_hash;

  NSMutableDictionary *heldKeys;
  NSMutableArray *pendingInput;
  BOOL publishedMouseEnabled;
  BOOL optDown;
  BOOL ctrlDown;
  BOOL shiftDown;
  BOOL commandDown;
  BOOL joystickFocused;

  EmulationSessionController *proxy_session;
}
+(Emulator *) instance;

/* Owner thread only, before bulk preparation. Never sent through the proxy. */
-(void) beginHostSessionWithInbox:(NSMutableArray *)inbox receive:(void (^)(NSArray *))receive;
-(void) connectWithPorts:(NSArray *)portArray;
-(void) stop;

-(void) resolveMediaDecision:(BOOL (^)(void))reply;
-(void) startEmulationTimer;
-(void) stopEmulationTimer;

-(void) updateEmulation:(NSTimer*)theTimer;
-(void) updateEmulationForTimeDelta:(CFTimeInterval)deltaTime;
-(void) setEmulationHz:(float)hz;
-(oneway void) mirrorFullscreen:(BOOL)fullscreen;

/* FIXME: Could do with a setSettings? maybe we just update settings when
   emulation is paused? */
-(id) init;

-(void) openFile:(const char *)filename;
-(void) snapOpen:(const char *)filename;
-(int) tapeOpen:(const char *)filename;
-(int) tapeWrite:(const char *)filename;
-(void) tapeTogglePlay;
-(void) tapeToggleRecord;
-(void) tapeRewind;
-(void) tapeClear;
-(void) setTapeBrowserVisible:(BOOL)visible;
-(BOOL) selectTapeBlock:(int)row generation:(unsigned long)generation;
-(bycopy NSDictionary *) tapeSnapshot;
-(void) cocoaBreak;
-(void) submitDebuggerCommand:(NSString *)command generation:(unsigned long long)generation
                          top:(unsigned short)top;
-(void) pause;
-(void) unpause;
/* NO means the engine can only shut down. */
-(bycopy NSDictionary *) pokeFinder:(PokeFinderCommand)command value:(NSInteger)value;
-(BOOL) watchPokeBank:(NSInteger)bank offset:(NSInteger)offset;
-(bycopy NSData *) mappedMemorySnapshot;
-(BOOL) transferBinary:(bycopy NSString *)path start:(NSUInteger)start length:(NSUInteger)length load:(BOOL)load;
-(bycopy NSArray *) trainerSnapshot;
-(BOOL) setTrainer:(NSUInteger)index generation:(uint64_t)generation enabled:(BOOL)enabled value:(int)value;
-(bycopy NSDictionary *) machineSnapshot;
-(bycopy NSDictionary *) settingsSnapshot;
-(bycopy NSDictionary *) submitSettings:(bycopy NSDictionary *)edits;
-(bycopy NSDictionary *) answerSettings:(unsigned long)generation approve:(BOOL)approve;
-(int) resetMachineHard:(BOOL)hard;
-(void) nmi;
-(int) checkMediaChanged;
-(void) checkMediaChangedForClose;

-(void) diskInsertNew:(int)which;
-(void) diskInsert:(const char *)filename inDrive:(int)which;
-(void) diskEject:(int)drive;
-(void) diskSave:(int)drive saveAs:(bool)saveas;
-(bycopy NSDictionary *) diskSnapshot:(int)slot;
-(bycopy NSArray *) storageTargets;
-(BOOL) changeStorage:(bycopy NSDictionary *)target path:(bycopy NSString *)path eject:(BOOL)eject;
-(void) diskFlip:(int)drive side:(int)flip;
-(void) diskWriteProtect:(int)which protect:(int)write;

-(int) snapshotWrite:(const char *)filename;

-(int) screenshotScrRead:(const char *)filename;
-(int) screenshotScrWrite:(const char *)filename;
-(bycopy NSDictionary *) screenshotPixels;

-(bycopy NSNumber *) performLoggingCommand:(LoggingCommand)command path:(bycopy NSString *)path;

-(void) settingsResetDefaults;

-(bycopy NSDictionary *) toggleKeyboardOption:(bycopy NSString *)key;

-(int) rzxStartPlayback:(const char *)filename;
-(RecordingState) recordingState;
-(void) rzxInsertSnap;
-(void) rzxRollback;
-(int) rzxStartRecording:(const char *)filename embedSnapshot:(int)flag;
-(void) rzxStop;
-(int) rzxContinueRecording:(const char *)filename;
-(int) rzxFinaliseRecording:(const char *)filename;

-(void) if1MdrNew:(int)drive;
-(void) if1MdrInsert:(const char *)filename inDrive:(int)drive;
-(void) if1MdrCartEject:(int)drive;
-(void) if1MdrCartSave:(int)drive saveAs:(bool)saveas;
-(void) if1MdrWriteProtect:(int)w inDrive:(int)drive;

-(int) if2Insert:(const char *)filename;
-(int) if2Eject;

-(int) dckInsert:(const char *)filename;
-(int) dckEject;


-(int) simpleideInsert:(const char *)filename inUnit:(libspectrum_ide_unit)unit;
-(int) simpleideCommit:(libspectrum_ide_unit)unit;
-(int) simpleideEject:(libspectrum_ide_unit)unit;

-(int) zxataspInsert:(const char *)filename inUnit:(libspectrum_ide_unit)unit;
-(int) zxataspCommit:(libspectrum_ide_unit)unit;
-(int) zxataspEject:(libspectrum_ide_unit)unit;

-(int) zxcfInsert:(const char *)filename;
-(int) zxcfCommit;
-(int) zxcfEject;

-(int) divideInsert:(const char *)filename inUnit:(libspectrum_ide_unit)unit;
-(int) divideCommit:(libspectrum_ide_unit)unit;
-(int) divideEject:(libspectrum_ide_unit)unit;

-(int) divmmcInsert:(const char *)filename;
-(int) divmmcCommit;
-(int) divmmcEject;

-(int) zxmmcInsert:(const char *)filename;
-(int) zxmmcCommit;
-(int) zxmmcEject;

-(oneway void) mouseMotionX:(int)dx y:(int)dy;
-(oneway void) mouseRight:(BOOL)right pressed:(BOOL)pressed;
-(oneway void) releaseMouseButtons;

-(void) initKeyboard;
-(oneway void) flagsChanged:(NSUInteger)flags;
-(input_key) otherKeysymsRemap:(libspectrum_dword)ui_keysym inHash:(GHashTable*)hash;
-(oneway void) keyboardFocusGained;
-(oneway void) keyboardReleaseAll;
-(oneway void) keyChange:(unsigned short)keyCode character:(unichar)character
                   type:(input_event_type)type;

-(ui_confirm_save_t) confirmSave:(NSString*)theMessage;
-(int) confirm:(NSString*)theMessage;
-(int) tapeWrite;
-(int) diskWrite:(int)which saveAs:(bool)saveas;
-(int) if1MdrWrite:(int)which saveAs:(bool)saveas;
-(ui_confirm_joystick_t) confirmJoystick:(libspectrum_joystick)type inputs:(int)theInputs;

-(void) debuggerActivate;

-(void)movieStartRecording:(const char *)filename;
-(void)movieTogglePause;
-(void)movieStop;

-(void) didaktik80Snap;

-(void) multifaceRedButton;

@property (getter=isEmulating,readonly) BOOL isEmulating;
@end
