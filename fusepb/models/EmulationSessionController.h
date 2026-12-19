/* EmulationSessionController.h: App-facing emulation session façade
   Copyright (c) 2026 Fredrick Meunier

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Cocoa/Cocoa.h>

#import "DisplayPresenting.h"
#import "LoggingCommand.h"
#import "RecordingState.h"
#import "PokeFinderCommand.h"

void cocoa_invalidate_disk_menus( void );

#include <libspectrum.h>

#include "ui/ui.h"

@class Emulator;

/* Route all emulator-to-AppKit selector calls through this function so they
   also run while the main thread is waiting for an NSConnection reply. */
void emulation_session_perform_on_main_thread( id target, SEL selector,
                                               id object,
                                               BOOL wait_until_done );

@interface EmulationSessionController : NSObject
{
  Emulator *real_emulator;
  Emulator *proxy_emulator;
  NSConnection *kit_connection;
  CFRunLoopRef emulator_run_loop;
  BOOL stop_requested;
  BOOL emulator_finished;
  BOOL termination_pending;
  BOOL mouseEnabled, mouseCaptured, inputFocused, captureOnFocus;
  NSUInteger acquisitionButton;
  id <DisplayPresenting> display_presenter;
  DisplayOverlayState overlay_state;
  DisplayVideoPolicy videoPolicy;
}

+(EmulationSessionController *) instance;

-(void) startWithDisplayPresenter:(id <DisplayPresenting>)presenter;
-(void) applyFramebufferWithValue:(NSValue *)framebuffer_value;
-(void) acquireFramebufferWithValue:(NSValue *)framebuffer_value;
-(void) publishFramebufferWithValue:(NSValue *)framebuffer_value;
-(void) removeFramebuffer;
-(void) stop;
/* Run the ID-checked host reply on the worker. Return YES only when the
   pending decision has been consumed and there is no follow-up request. */
-(void) submitMediaDecision:(BOOL (^)(void))reply;
-(void) checkMediaChangedForClose;
-(void) completeCloseCheck:(BOOL)may_close;
-(BOOL) isEmulatorRunning;
-(BOOL) isStopping;
-(void) deferTermination;
-(void) emulatorDidFinish;
-(void) setServer:(Emulator *)server;
-(void) setEmulatorRunLoop:(CFRunLoopRef)run_loop;
-(int) checkMediaChanged;
-(void) setEmulationHz:(float)hz;

-(void) openFile:(const char *)filename;
-(void) snapOpen:(const char *)filename;
-(int) tapeOpen:(const char *)filename;
-(int) tapeWrite:(const char *)filename;
-(void) tapeTogglePlay;
-(void) tapeToggleRecord;
-(void) tapeRewind;
-(void) tapeClear;
-(void) setTapeBrowserVisible:(BOOL)visible;
-(void) selectTapeBlock:(int)row generation:(unsigned long)generation;
-(void) cocoaBreak;
-(void) submitDebuggerCommand:(NSString *)command generation:(unsigned long long)generation
                          top:(unsigned short)top;
-(void) pause;
-(void) unpause;
/* Poke Finder searches physical RAM across panel presentations. */
-(NSDictionary *) pokeFinder:(PokeFinderCommand)command value:(NSInteger)value;
-(BOOL) watchPokeBank:(NSInteger)bank offset:(NSInteger)offset;

/* The mapped address space requires a caller-held pause. Neither observation
   returns pointers into the engine or authorizes a subsequent command. */
-(NSData *) mappedMemorySnapshot;
-(BOOL) transferBinary:(NSString *)path start:(NSUInteger)start length:(NSUInteger)length load:(BOOL)load;
-(NSArray *) trainerSnapshot;
-(BOOL) setTrainer:(NSUInteger)index generation:(uint64_t)generation enabled:(BOOL)enabled value:(int)value;
-(NSDictionary *) machineSnapshot;
-(NSDictionary *) diskSnapshot:(int)slot;
-(BOOL) changeStorage:(NSDictionary *)target path:(NSString *)path eject:(BOOL)eject;
-(NSDictionary *) settingsSnapshot;
-(NSDictionary *) submitSettings:(NSDictionary *)edits;
-(NSDictionary *) answerSettings:(unsigned long)generation approve:(BOOL)approve;
-(void) resetMachineHard:(BOOL)hard;
-(void) nmi;

-(void) diskInsertNew:(int)which;
-(void) diskInsert:(const char *)filename inDrive:(int)which;
-(void) diskEject:(int)drive;
-(void) diskSave:(int)drive saveAs:(bool)saveas;
-(void) diskFlip:(int)drive side:(int)flip;
-(void) diskWriteProtect:(int)which protect:(int)write;

-(int) snapshotWrite:(const char *)filename;
-(int) screenshotScrRead:(const char *)filename;
-(int) screenshotScrWrite:(const char *)filename;
-(void) screenshotWrite:(const char *)filename;
/* Returns the observed active state, or nil if it could not be read. */
-(NSNumber *) performLoggingCommand:(LoggingCommand)command path:(NSString *)path;
-(void) settingsResetDefaults;
-(void) fullscreen;
-(BOOL) isFullscreen;
-(void) setWindowFullscreen:(BOOL)fullscreen;
-(void) applyVideoSettings:(NSNumber *)settings;
-(void) toggleKeyboardOption:(NSString *)key;

-(RecordingState) recordingState;
-(void) rzxInsertSnap;
-(void) rzxRollback;
-(void) rzxStop;
-(void) if1MdrNew:(int)drive;
-(void) if1MdrInsert:(const char *)filename inDrive:(int)drive;
-(void) if1MdrCartEject:(int)drive;
-(void) if1MdrCartSave:(int)drive saveAs:(bool)saveas;
-(void) if1MdrWriteProtect:(int)w inDrive:(int)drive;
-(void) if2Eject;
-(void) dckEject;
-(void) movieStartRecording:(const char *)filename;
-(void) movieTogglePause;
-(void) movieStop;
-(void) didaktik80Snap;
-(void) multifaceRedButton;

-(int) tapeClose;
-(bycopy NSString *) chooseDiskPath:(bycopy NSString *)title types:(bycopy NSArray *)types;
-(void) diskSaved:(bycopy NSString *)path;
-(int) rzxStartPlayback:(const char *)filename;
-(int) rzxStartRecording:(const char *)filename embedSnapshot:(int)flag;
-(int) rzxContinueRecording:(const char *)filename;
-(int) rzxFinaliseRecording:(const char *)filename;
-(int) if2Insert:(const char *)filename;
-(int) dckInsert:(const char *)filename;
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

-(void) setMouseEnabled:(BOOL)enabled;
-(void) enterFullscreenMouse;
-(void) releaseMouse;
-(void) mouseMoved:(NSEvent *)event;
-(void) mouseDown:(NSEvent *)event;
-(void) mouseUp:(NSEvent *)event;
-(void) rightMouseDown:(NSEvent *)event;
-(void) rightMouseUp:(NSEvent *)event;
-(void) otherMouseDown:(NSEvent *)event;
-(void) otherMouseUp:(NSEvent *)event;
-(void) flagsChanged:(NSEvent *)event;
-(void) keyDown:(NSEvent *)event;
-(void) keyUp:(NSEvent *)event;
-(void) keyboardFocusGained;
-(void) keyboardReleaseAll;

-(void) setDiskState:(NSNumber *)state;
-(void) setTapeState:(NSNumber *)state;
-(void) setMdrState:(NSNumber *)state;
-(ui_confirm_save_t) confirmSave:(NSString *)message;
-(int) confirm:(NSString *)message;
-(ui_confirm_joystick_t) confirmJoystick:(libspectrum_joystick)type inputs:(int)inputs;
-(void) debuggerActivate;

@end
