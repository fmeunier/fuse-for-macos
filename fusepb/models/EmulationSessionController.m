/* EmulationSessionController.m: App-facing emulation session façade
   Copyright (c) 2026 Fredrick Meunier

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "DebuggerController.h"
#import "DisplayHostView.h"
#import "Emulator.h"
#import "EmulationSessionController.h"
#import "FuseController.h"

#include "fuse-host-input.h"
#include "settings_cocoa.h"

@implementation EmulationSessionController

static EmulationSessionController *instance = nil;

void
emulation_session_perform_on_main_thread( id target, SEL selector, id object,
                                          BOOL wait_until_done )
{
  NSArray *modes;

  /* A synchronous distributed-object call runs the main run loop in
     NSConnectionReplyMode while it waits for the emulator. Include that mode
     only for synchronous callbacks, avoiding unnecessary reentrancy for
     asynchronous UI updates. */
  if( wait_until_done ) {
    modes = @[ NSRunLoopCommonModes, NSConnectionReplyMode ];
  } else {
    modes = @[ NSRunLoopCommonModes ];
  }
  [target performSelectorOnMainThread:selector withObject:object
                        waitUntilDone:wait_until_done modes:modes];
}

static DisplayOverlayItemState
overlay_item_state( ui_statusbar_state state )
{
  switch( state ) {
  case UI_STATUSBAR_STATE_ACTIVE:
    return DISPLAY_OVERLAY_STATE_ACTIVE;
  case UI_STATUSBAR_STATE_INACTIVE:
    return DISPLAY_OVERLAY_STATE_INACTIVE;
  case UI_STATUSBAR_STATE_NOT_AVAILABLE:
  default:
    return DISPLAY_OVERLAY_STATE_NOT_AVAILABLE;
  }
}

+(EmulationSessionController *) instance
{
  if( !instance ) instance = [[self alloc] init];

  return instance;
}

-(void) startWithDisplayPresenter:(id <DisplayPresenting>)presenter
{
  NSPort *port1;
  NSPort *port2;
  NSArray *portArray;

  overlay_state.disk_state = DISPLAY_OVERLAY_STATE_NOT_AVAILABLE;
  overlay_state.microdrive_state = DISPLAY_OVERLAY_STATE_NOT_AVAILABLE;
  overlay_state.tape_state = DISPLAY_OVERLAY_STATE_NOT_AVAILABLE;
  if( real_emulator ) return;

  videoPolicy = 0;
  display_presenter = [presenter retain];
  real_emulator = [[Emulator alloc] init];
  stop_requested = NO;
  emulator_finished = NO;
  termination_pending = NO;
  mouseEnabled = inputFocused = captureOnFocus = NO;
  acquisitionButton = 0;

  port1 = [NSPort port];
  port2 = [NSPort port];

  kit_connection = [[NSConnection alloc] initWithReceivePort:port1
                                                     sendPort:port2];
  [kit_connection setRootObject:self];
  [kit_connection enableMultipleThreads];

  portArray = @[port2, port1];
  [NSThread detachNewThreadSelector:@selector(connectWithPorts:)
                           toTarget:real_emulator withObject:portArray];
}

-(void) applyFramebufferWithValue:(NSValue *)framebuffer_value
{
  [display_presenter applyFramebuffer:[framebuffer_value pointerValue]];
}

-(void) acquireFramebufferWithValue:(NSValue *)framebuffer_value
{
  DisplayFramebuffer **framebuffer = [framebuffer_value pointerValue];

  *framebuffer = [display_presenter acquireFramebuffer];
}

-(void) publishFramebufferWithValue:(NSValue *)framebuffer_value
{
  [display_presenter publishFramebuffer:[framebuffer_value pointerValue]];
}

-(void) removeFramebuffer
{
  [display_presenter removeFramebuffer];
}

-(void) stop
{
  if( !real_emulator || stop_requested ) return;
  stop_requested = YES;
  [self releaseMouse];

  /* Post directly to the emulator's run loop: a distributed-object call
     can race its connection being invalidated during debugger shutdown. */
  if( !emulator_run_loop ) return;
  CFRunLoopPerformBlock( emulator_run_loop, kCFRunLoopDefaultMode, ^{
    [real_emulator stop];
    CFRunLoopStop( CFRunLoopGetCurrent() );
  });
  CFRunLoopWakeUp( emulator_run_loop );
}

-(void) submitMediaDecision:(BOOL (^)(void))reply
{
  if( !reply || ![self isEmulatorRunning] || stop_requested || !emulator_run_loop ) return;
  CFRunLoopPerformBlock( emulator_run_loop, kCFRunLoopDefaultMode, ^{
    [real_emulator resolveMediaDecision:reply];
    CFRunLoopStop( CFRunLoopGetCurrent() );
  });
  CFRunLoopWakeUp( emulator_run_loop );
}

-(void) checkMediaChangedForClose
{
  if( ![self isEmulatorRunning] || stop_requested || !emulator_run_loop )
    return;

  CFRunLoopPerformBlock( emulator_run_loop, kCFRunLoopDefaultMode, ^{
    [real_emulator checkMediaChangedForClose];
  });
  CFRunLoopWakeUp( emulator_run_loop );
}

-(void) completeCloseCheck:(BOOL)may_close
{
  if( ![self isEmulatorRunning] || stop_requested ) return;
  [(DisplayHostView *)display_presenter completeCloseCheck:may_close];
}

-(BOOL) isEmulatorRunning
{
  return real_emulator && !emulator_finished;
}

-(BOOL) isStopping
{
  return stop_requested || emulator_finished;
}

-(void) deferTermination
{
  termination_pending = YES;
  [self stop];
}

-(void) emulatorDidFinish
{
  emulator_finished = YES;
  [self releaseMouse];
  [proxy_emulator release];
  proxy_emulator = nil;
  [real_emulator release];
  real_emulator = nil;
  [kit_connection release];
  kit_connection = nil;
  if( emulator_run_loop ) CFRelease( emulator_run_loop );
  emulator_run_loop = NULL;
  [display_presenter shutdown];
  [display_presenter release];
  display_presenter = nil;

  /* Complete an AppKit quit request, or initiate one for debugger exit. */
  if( termination_pending ) [NSApp replyToApplicationShouldTerminate:YES];
  else [NSApp terminate:nil];
}

-(void) setServer:(Emulator *)server
{
  proxy_emulator = [server retain];
}

-(void) setEmulatorRunLoop:(CFRunLoopRef)run_loop
{
  emulator_run_loop = CFRetain( run_loop );
  if( stop_requested ) {
    /* A quit request may arrive before the emulator has connected. */
    stop_requested = NO;
    [self stop];
  }
}

-(int) checkMediaChanged
{
  return [proxy_emulator checkMediaChanged];
}

-(void) setEmulationHz:(float)hz
{
  [proxy_emulator setEmulationHz:hz];
}

-(void) openFile:(const char *)filename
{
  [proxy_emulator openFile:filename];
}
-(void) snapOpen:(const char *)filename
{
  [proxy_emulator snapOpen:filename];
}
-(int) tapeOpen:(const char *)filename
{
  return [self isStopping] || [proxy_emulator tapeOpen:filename];
}
-(int) tapeWrite:(const char *)filename
{
  return [self isStopping] || [proxy_emulator tapeWrite:filename];
}
-(void) tapeTogglePlay
{
  [proxy_emulator tapeTogglePlay];
}
-(void) tapeToggleRecord
{
  [proxy_emulator tapeToggleRecord];
}
-(void) tapeRewind
{
  [proxy_emulator tapeRewind];
}
-(void) tapeClear
{
  [proxy_emulator tapeClear];
}
-(void) setTapeBrowserVisible:(BOOL)visible
{
  if( ![self isStopping] ) [proxy_emulator setTapeBrowserVisible:visible];
}
-(void) selectTapeBlock:(int)row generation:(unsigned long)generation
{
  if( ![self isStopping] ) [proxy_emulator selectTapeBlock:row generation:generation];
}
-(void) cocoaBreak
{
  [proxy_emulator cocoaBreak];
}

-(void) submitDebuggerCommand:(NSString *)command generation:(unsigned long long)generation
                          top:(unsigned short)top
{
  if( ![self isEmulatorRunning] || stop_requested || !emulator_run_loop ) return;
  NSString *text = [command copy];
  CFRunLoopPerformBlock( emulator_run_loop, kCFRunLoopDefaultMode, ^{
    [real_emulator submitDebuggerCommand:text generation:generation top:top];
    /* A block alone need not return the parked run loop to its scheduler. */
    CFRunLoopStop( CFRunLoopGetCurrent() );
  });
  [text release];
  CFRunLoopWakeUp( emulator_run_loop );
}
-(void) pause
{
  [proxy_emulator pause];
}
-(void) unpause
{
  if( !stop_requested ) [proxy_emulator unpause];
}

-(NSDictionary *) pokeFinder:(PokeFinderCommand)command value:(NSInteger)value
{
  return [self isStopping] ? nil : [proxy_emulator pokeFinder:command value:value];
}

-(BOOL) watchPokeBank:(NSInteger)bank offset:(NSInteger)offset
{
  return ![self isStopping] && [proxy_emulator watchPokeBank:bank offset:offset];
}

-(BOOL) transferBinary:(NSString *)path start:(NSUInteger)start length:(NSUInteger)length load:(BOOL)load
{
  return ![self isStopping] && [proxy_emulator transferBinary:path start:start length:length load:load];
}

-(NSArray *) trainerSnapshot
{
  return [self isStopping] ? nil : [proxy_emulator trainerSnapshot];
}

-(BOOL) setTrainer:(NSUInteger)index generation:(uint64_t)generation enabled:(BOOL)enabled value:(int)value
{
  return ![self isStopping] && [proxy_emulator setTrainer:index generation:generation enabled:enabled value:value];
}

-(NSData *) mappedMemorySnapshot
{
  return [self isStopping] ? nil : [proxy_emulator mappedMemorySnapshot];
}

-(BOOL) changeStorage:(NSDictionary *)target path:(NSString *)path eject:(BOOL)eject
{
  return ![self isStopping] && [proxy_emulator changeStorage:target path:path eject:eject];
}

-(NSDictionary *) diskSnapshot:(int)slot
{
  return [self isStopping] ? nil : [proxy_emulator diskSnapshot:slot];
}

-(NSDictionary *) machineSnapshot
{
  return [self isStopping] ? nil : [proxy_emulator machineSnapshot];
}

-(NSDictionary *) settingsSnapshot
{
  return stop_requested ? nil : [proxy_emulator settingsSnapshot];
}

-(NSDictionary *) submitSettings:(NSDictionary *)edits
{
  return stop_requested ? nil : [proxy_emulator submitSettings:edits];
}

-(NSDictionary *) answerSettings:(unsigned long)generation approve:(BOOL)approve
{
  return stop_requested ? nil : [proxy_emulator answerSettings:generation approve:approve];
}

-(void) resetMachineHard:(BOOL)hard
{
  if( [self isStopping] ) return;
  [self pause];
  if( [proxy_emulator resetMachineHard:hard] == FUSE_HOST_OPERATION_FAILED )
    [self stop];
  else
    [self unpause];
}
-(void) nmi
{
  [proxy_emulator nmi];
}

-(void) diskInsertNew:(int)which
{
  [proxy_emulator diskInsertNew:which];
}
-(void) diskInsert:(const char *)filename inDrive:(int)which
{
  [proxy_emulator diskInsert:filename inDrive:which];
}
-(void) diskEject:(int)drive
{
  [proxy_emulator diskEject:drive];
}
-(void) diskSave:(int)drive saveAs:(bool)saveas
{
  [proxy_emulator diskSave:drive saveAs:saveas];
}
-(void) diskFlip:(int)drive side:(int)flip
{
  [proxy_emulator diskFlip:drive side:flip];
}
-(void) diskWriteProtect:(int)which protect:(int)write
{
  [proxy_emulator diskWriteProtect:which protect:write];
}

-(int) snapshotWrite:(const char *)filename
{
  return [self isStopping] || [proxy_emulator snapshotWrite:filename];
}
-(int) screenshotScrRead:(const char *)filename
{
  return [self isStopping] || [proxy_emulator screenshotScrRead:filename];
}
-(int) screenshotScrWrite:(const char *)filename
{
  return [self isStopping] || [proxy_emulator screenshotScrWrite:filename];
}
-(void) screenshotWrite:(const char *)filename
{
  if( [self isStopping] ) return;
  NSDictionary *pixels = [proxy_emulator screenshotPixels];
  NSInteger width = [pixels[@"width"] integerValue], height = [pixels[@"height"] integerValue];
  NSData *rgb = pixels[@"rgb"];
  if( !width || !height || rgb.length != (NSUInteger)( width * height * 3 ) ) return;
  NSString *path = @(filename);
  NSDictionary *formats = @{ @"png": @(NSBitmapImageFileTypePNG), @"gif": @(NSBitmapImageFileTypeGIF),
    @"jpg": @(NSBitmapImageFileTypeJPEG), @"bmp": @(NSBitmapImageFileTypeBMP),
    @"tiff": @(NSBitmapImageFileTypeTIFF) };
  NSNumber *format = formats[path.pathExtension.lowercaseString];
  if( !format ) return;
  NSBitmapImageRep *bits = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
    pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO
    isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:width * 3 bitsPerPixel:24];
  if( bits ) memcpy( bits.bitmapData, rgb.bytes, rgb.length );
  NSData *data = [bits representationUsingType:format.unsignedIntegerValue properties:@{}];
  [bits release];
  NSError *error = nil;
  if( ![data writeToFile:path options:NSDataWritingAtomic error:&error] ) {
    if( error ) [NSApp presentError:error];
    else {
      NSAlert *alert = [[[NSAlert alloc] init] autorelease];
      alert.messageText = @"Could not encode the screenshot.";
      [alert runModal];
    }
  }
}
-(NSNumber *) performLoggingCommand:(LoggingCommand)command path:(NSString *)path
{
  if( [self isStopping] ) return nil;
  return [proxy_emulator performLoggingCommand:command path:path];
}
-(void) settingsResetDefaults
{
  [NSUserDefaults resetStandardUserDefaults];
  cocoa_register_defaults();
  [proxy_emulator settingsResetDefaults];
}
-(BOOL) isFullscreen
{
  return !!( videoPolicy & DisplayFullscreen );
}

-(void) setWindowFullscreen:(BOOL)fullscreen
{
  if( [self isStopping] || fullscreen == [self isFullscreen] ) return;
  if( fullscreen ) videoPolicy |= DisplayFullscreen;
  else videoPolicy &= ~DisplayFullscreen;
  [display_presenter applyVideoPolicy:videoPolicy];
  [proxy_emulator mirrorFullscreen:fullscreen];
  if( fullscreen ) [self enterFullscreenMouse];
  else [self releaseMouse];
}

-(void) applyVideoSettings:(NSNumber *)settings
{
  if( [self isStopping] ) return;
  videoPolicy = ( videoPolicy & DisplayFullscreen ) | settings.unsignedIntegerValue;
  [display_presenter applyVideoPolicy:videoPolicy];
}

-(void) fullscreen
{
  [display_presenter performFullscreen];
}
-(void) toggleKeyboardOption:(NSString *)key
{
  if( [self isStopping] ) return;
  [self pause];
  NSDictionary *reply = [proxy_emulator toggleKeyboardOption:key];
  if( [reply[@"result"] intValue] == FUSE_HOST_OPERATION_FAILED ) {
    [self stop];
    return;
  }
  NSNumber *actual = reply[@"values"][key];
  if( actual ) [NSUserDefaults.standardUserDefaults setObject:actual forKey:key];
  [self unpause];
}

-(RecordingState) recordingState
{
  return [self isStopping] ? 0 : [proxy_emulator recordingState];
}
-(void) rzxInsertSnap
{
  [proxy_emulator rzxInsertSnap];
}
-(void) rzxRollback
{
  [proxy_emulator rzxRollback];
}
-(void) rzxStop
{
  [proxy_emulator rzxStop];
}
-(void) if1MdrNew:(int)drive
{
  [proxy_emulator if1MdrNew:drive];
}
-(void) if1MdrInsert:(const char *)filename inDrive:(int)drive
{
  [proxy_emulator if1MdrInsert:filename inDrive:drive];
}
-(void) if1MdrCartEject:(int)drive
{
  [proxy_emulator if1MdrCartEject:drive];
}
-(void) if1MdrCartSave:(int)drive saveAs:(bool)saveas
{
  [proxy_emulator if1MdrCartSave:drive saveAs:saveas];
}
-(void) if1MdrWriteProtect:(int)w inDrive:(int)drive
{
  [proxy_emulator if1MdrWriteProtect:w inDrive:drive];
}
-(void) if2Eject
{
  if( [proxy_emulator if2Eject] == FUSE_HOST_OPERATION_FAILED ) [self stop];
}
-(void) dckEject
{
  if( [proxy_emulator dckEject] == FUSE_HOST_OPERATION_FAILED ) [self stop];
}
-(void) movieStartRecording:(const char *)filename
{
  [proxy_emulator movieStartRecording:filename];
}
-(void) movieTogglePause
{
  [proxy_emulator movieTogglePause];
}
-(void) movieStop
{
  [proxy_emulator movieStop];
}
-(void) didaktik80Snap
{
  [proxy_emulator didaktik80Snap];
}
-(void) multifaceRedButton
{
  [proxy_emulator multifaceRedButton];
}

-(int) tapeClose
{
  return [proxy_emulator tapeClose];
}
-(bycopy NSString *) chooseDiskPath:(bycopy NSString *)title types:(bycopy NSArray *)types
{
  return [[FuseController singleton] chooseMediaSavePath:title types:types];
}

-(void) diskSaved:(bycopy NSString *)path
{
  [[FuseController singleton] addRecentSnapshotWithString:path];
}
-(int) rzxStartPlayback:(const char *)filename
{
  return [proxy_emulator rzxStartPlayback:filename];
}
-(int) rzxStartRecording:(const char *)filename embedSnapshot:(int)flag
{
  return [proxy_emulator rzxStartRecording:filename embedSnapshot:flag];
}
-(int) rzxContinueRecording:(const char *)filename
{
  return [proxy_emulator rzxContinueRecording:filename];
}
-(int) rzxFinaliseRecording:(const char *)filename
{
  return [proxy_emulator rzxFinaliseRecording:filename];
}
-(int) if2Insert:(const char *)filename
{
  int result = [proxy_emulator if2Insert:filename];
  if( result == FUSE_HOST_OPERATION_FAILED ) [self stop];
  return result;
}
-(int) dckInsert:(const char *)filename
{
  int result = [proxy_emulator dckInsert:filename];
  if( result == FUSE_HOST_OPERATION_FAILED ) [self stop];
  return result;
}
-(int) simpleideInsert:(const char *)filename inUnit:(libspectrum_ide_unit)unit
{
  return [proxy_emulator simpleideInsert:filename inUnit:unit];
}
-(int) simpleideCommit:(libspectrum_ide_unit)unit
{
  return [proxy_emulator simpleideCommit:unit];
}
-(int) simpleideEject:(libspectrum_ide_unit)unit
{
  return [proxy_emulator simpleideEject:unit];
}
-(int) zxataspInsert:(const char *)filename inUnit:(libspectrum_ide_unit)unit
{
  return [proxy_emulator zxataspInsert:filename inUnit:unit];
}
-(int) zxataspCommit:(libspectrum_ide_unit)unit
{
  return [proxy_emulator zxataspCommit:unit];
}
-(int) zxataspEject:(libspectrum_ide_unit)unit
{
  return [proxy_emulator zxataspEject:unit];
}
-(int) zxcfInsert:(const char *)filename
{
  return [proxy_emulator zxcfInsert:filename];
}
-(int) zxcfCommit
{
  return [proxy_emulator zxcfCommit];
}
-(int) zxcfEject
{
  return [proxy_emulator zxcfEject];
}
-(int) divideInsert:(const char *)filename inUnit:(libspectrum_ide_unit)unit
{
  return [proxy_emulator divideInsert:filename inUnit:unit];
}
-(int) divideCommit:(libspectrum_ide_unit)unit
{
  return [proxy_emulator divideCommit:unit];
}
-(int) divideEject:(libspectrum_ide_unit)unit
{
  return [proxy_emulator divideEject:unit];
}
-(int) divmmcInsert:(const char *)filename
{
  return [proxy_emulator divmmcInsert:filename];
}
-(int) divmmcCommit
{
  return [proxy_emulator divmmcCommit];
}
-(int) divmmcEject
{
  return [proxy_emulator divmmcEject];
}
-(int) zxmmcInsert:(const char *)filename
{
  return [proxy_emulator zxmmcInsert:filename];
}
-(int) zxmmcCommit
{
  return [proxy_emulator zxmmcCommit];
}
-(int) zxmmcEject
{
  return [proxy_emulator zxmmcEject];
}

/* Pointer association and cursor visibility belong to AppKit. The core's
   widget grab flag is not a second source of native capture state. */
-(void) setMouseEnabled:(BOOL)enabled
{
  if( [self isStopping] ) return;
  mouseEnabled = enabled;
  if( !enabled ) [self releaseMouse];
}

-(void) captureMouse
{
  if( mouseCaptured || !inputFocused || [self isStopping] ) return;
  if( CGAssociateMouseAndMouseCursorPosition( false ) != kCGErrorSuccess ) return;
  mouseCaptured = YES;
  acquisitionButton = 0;
  [[FuseController singleton] setMouseGrabbed:@YES];
}

-(void) enterFullscreenMouse
{
  /* Preserve automatic full-screen capture, even without Kempston. */
  captureOnFocus = !inputFocused;
  [self captureMouse];
}

-(void) releaseMouse
{
  acquisitionButton = 0;
  captureOnFocus = NO;
  if( !mouseCaptured ) return;
  mouseCaptured = NO;
  CGAssociateMouseAndMouseCursorPosition( true );
  [[FuseController singleton] setMouseGrabbed:@NO];
  if( ![self isStopping] ) [proxy_emulator releaseMouseButtons];
}

-(void) mouseMoved:(NSEvent *)event
{
  if( !mouseCaptured || [self isStopping] ) return;
  int dx = (int)fmax( -128, fmin( 128, event.deltaX ) );
  int dy = (int)fmax( -128, fmin( 128, event.deltaY ) );
  if( dx || dy ) [proxy_emulator mouseMotionX:dx y:dy];
}

-(void) mouseButton:(NSUInteger)button pressed:(BOOL)pressed
{
  if( !inputFocused || [self isStopping] ) return;
  if( !mouseCaptured ) {
    /* Consume the paired acquisition click, never a stray up after Escape. */
    if( !mouseEnabled ) return;
    if( pressed ) acquisitionButton = button;
    else if( acquisitionButton == button ) [self captureMouse];
  } else if( button == 2 ) {
    if( !pressed ) [self releaseMouse];
  } else {
    [proxy_emulator mouseRight:button == 3 pressed:pressed];
  }
}

-(void) mouseDown:(NSEvent *)event
{
  [self mouseButton:1 pressed:YES];
}

-(void) mouseUp:(NSEvent *)event
{
  [self mouseButton:1 pressed:NO];
}

-(void) rightMouseDown:(NSEvent *)event
{
  [self mouseButton:3 pressed:YES];
}

-(void) rightMouseUp:(NSEvent *)event
{
  [self mouseButton:3 pressed:NO];
}

-(void) otherMouseDown:(NSEvent *)event
{
  [self mouseButton:2 pressed:YES];
}

-(void) otherMouseUp:(NSEvent *)event
{
  [self mouseButton:2 pressed:NO];
}

-(void) flagsChanged:(NSEvent *)event
{
  if( [self isStopping] ) return;
  [proxy_emulator flagsChanged:[event modifierFlags]];
}

-(void) keyChange:(NSEvent *)event type:(input_event_type)type
{
  NSString *characters;

  if( [self isStopping] || [event isARepeat] ) return;
  characters = [event charactersIgnoringModifiers];
  if( mouseCaptured && type == INPUT_EVENT_KEYPRESS && characters.length &&
      [characters characterAtIndex:0] == 27 ) {
    [self releaseMouse];
    return;
  }
  /* Recreated keyboard packets must reach the physical-keycode decoder even
     when the active layout supplies no character (for example, a dead key). */

  /* Snapshot AppKit events on the main thread. Passing NSEvent through
     NSConnection creates a proxy whose property reads can block the
     emulator waiting for the main thread during modal UI or shutdown. */
  [proxy_emulator keyChange:[event keyCode]
                 character:([characters length] ? [characters characterAtIndex:0] : 0)
                      type:type];
}

-(void) keyDown:(NSEvent *)event
{
  [self keyChange:event type:INPUT_EVENT_KEYPRESS];
}

-(void) keyUp:(NSEvent *)event
{
  [self keyChange:event type:INPUT_EVENT_KEYRELEASE];
}

-(void) keyboardFocusGained
{
  if( [self isStopping] ) return;
  inputFocused = YES;
  [proxy_emulator keyboardFocusGained];
  if( captureOnFocus ) {
    captureOnFocus = NO;
    [self captureMouse];
  }
}

-(void) keyboardReleaseAll
{
  inputFocused = NO;
  [self releaseMouse];
  if( ![self isStopping] ) [proxy_emulator keyboardReleaseAll];
}

-(void) setDiskState:(NSNumber *)state
{
  overlay_state.disk_state = overlay_item_state( [state unsignedCharValue] );
  [display_presenter applyOverlayState:&overlay_state];
  [[FuseController singleton] setDiskState:state];
}

-(void) setTapeState:(NSNumber *)state
{
  overlay_state.tape_state = overlay_item_state( [state unsignedCharValue] );
  [display_presenter applyOverlayState:&overlay_state];
  [[FuseController singleton] setTapeState:state];
}

-(void) setMdrState:(NSNumber *)state
{
  overlay_state.microdrive_state =
    overlay_item_state( [state unsignedCharValue] );
  [display_presenter applyOverlayState:&overlay_state];
  [[FuseController singleton] setMdrState:state];
}

-(ui_confirm_save_t) confirmSave:(NSString *)message
{
  return [[FuseController singleton] confirmSave:message];
}

-(int) confirm:(NSString *)message
{
  return [[FuseController singleton] confirm:message];
}



-(ui_confirm_joystick_t) confirmJoystick:(libspectrum_joystick)type
                                   inputs:(int)inputs
{
  return [[FuseController singleton] confirmJoystick:type inputs:inputs];
}

-(void) debuggerActivate
{
  [[DebuggerController singleton] debugger_activate:nil];
}

@end
