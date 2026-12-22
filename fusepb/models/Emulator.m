/* Emulator.m: Implementation for the Emulator class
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

#include <config.h>
#include <stdatomic.h>

#import "CAMachines.h"
#import "TapeBrowserController.h"
#import "EmulationSessionController.h"
#import "Emulator.h"
#import "DebuggerController.h"
#import "DebuggerDisplay.h"

#include "dck.h"
#include "debugger/debugger.h"
#include "fuse.h"
#include "fuse-host.h"
#include "fuse-host-input.h"
#include "fuse-host-media.h"
#include "fuse-host-memory.h"
#include "main.h"
#include "CoreCommands.h"
#include "CocoaJoystick.h"
#include "if1.h"
#include "if2.h"
#include "keyboard.h"
#include "keystate.h"
#include "machine.h"
#include "cocoa/cocoaui.h"
#include "peripherals/joystick.h"
#include "rzx.h"
#include "settings.h"
#include "settings_cocoa.h"
#include "HostLifecycle.h"
#include "HostROMPreflight.h"
#include "HostStartupQuestions.h"
#include "WorkerSettings.h"
#include "ui/scaler/scaler.h"
#include "ui/uidisplay.h"
#include "screenshot.h"
#include "sound.h"
#include "snapshot.h"
#include "spectrum.h"
#include "tape.h"
#include "timer.h"
#include "phantom_typist.h"
#include "cocoa/cocoascreenshot.h"
#include "ui/ui.h"
#include "ui/ui_internals.h"
#include "ui/uijoystick.h"
#include "utils.h"
#include "z80/z80.h"

extern keysyms_map_t unicode_keysyms_map[];
extern keysyms_map_t recreated_keysyms_map[];

struct cocoa_parked_startup {
  cocoa_startup_actions actions;
  cocoa_startup_dispatch dispatch;
  BOOL prompt;
  cocoa_startup_completion completion;
};

static void
discard_parked_startup( struct cocoa_parked_startup *startup )
{
  if( !startup ) return;
  cocoa_discard_startup_actions( &startup->actions );
  [startup->completion release];
  free( startup );
}

typedef fuse_host_operation_result (^WorkerInputAction)(Emulator *worker);

/* Fuse 1.10.2 still links these legacy UI hooks. Host turns report stops
   as outcomes and host commands return their own disassembly address.
   In particular, teardown can clear breakpoints outside a host command;
   that notification must not touch AppKit or query a shutting-down core. */
int ui_debugger_activate( void ) { return 0; }
int ui_debugger_deactivate( int interruptable ) { return 0; }
int ui_debugger_update( void ) { return 0; }
int ui_debugger_disassemble( libspectrum_word address ) { return 0; }
void ui_breakpoints_updated( void ) {}

@implementation Emulator

static Emulator *instance = nil;
/* Only the singleton core's owner thread accesses this gate. */
static worker_debugger workerDebugger;
static worker_settings_pending pendingSettings;
static NSDictionary *pendingEdits;

static void
discard_settings_question( void )
{
  worker_settings_discard( &pendingSettings );
  [pendingEdits release];
  pendingEdits = nil;
}

-(void) beginHostSessionWithInbox:(NSMutableArray *)inbox receive:(void (^)(NSArray *))receive
{
  NSAssert( ![NSThread isMainThread] && !hostDiagnostics && inbox && receive,
            @"Host session must start once on the owner thread" );
  hostDiagnostics = [inbox retain];
  receiveDiagnostics = [receive copy];
}

/* Exit cannot be predicted by parsing command text: a debugger command can
   execute other commands. Only commit this projection if exit actually wins. */
-(NSDictionary *) exitPreferenceSnapshot
{
  NSDictionary *values = nil;
  if( !hostDiagnostics || machineFailure || fuse_exiting ) return nil;
  if( cocoa_copy_exit_preferences( &values ) != FUSE_HOST_OPERATION_OK ) return nil;
  return values;
}

/* A breakpoint command can request exit inside a host turn. At this point
   1.10.2 has returned to the owner but rejects fuse_host_copy_settings().
   Take one detached projection, never a per-frame checkpoint or a stale
   pre-debugger copy. This exception is only for a clean EXITING result. */
-(void) captureTurnExitPreferences
{
  if( hostDiagnostics && !machineFailure && !exitPreferences &&
      settings_current_is_owned() && settings_current.autosave_settings )
    exitPreferences = [cocoa_host_preference_values( &settings_current ) retain];
}

-(void) publishDebuggerStop:(worker_debugger_stop *)stop
{
  debugger_display_send( stop, debugger_output_base == 10, ^(NSDictionary *display) {
    EmulationSessionController *session = [EmulationSessionController instance];
    if( ![session isEmulatorRunning] ) return;
    [[DebuggerController singleton] showWorkerDisplay:display
      request:^(unsigned long long generation, unsigned short top, NSString *command) {
        [session submitDebuggerCommand:command generation:generation top:top];
      }];
  } );
  worker_debugger_stop_clear( stop );
}

-(void) submitDebuggerCommand:(NSString *)command generation:(unsigned long long)generation
                          top:(unsigned short)top
{
  worker_debugger_stop next;
  fuse_host_operation_result parsed, result;
  if( fuse_exiting || !workerDebugger.stopped || generation != workerDebugger.generation ) return;
  if( decisionPending || pendingSettings.candidate ) {
    dispatch_async( dispatch_get_main_queue(), ^{
      [[DebuggerController singleton] workerRejectedCommand:generation];
    } );
    return;
  }
  NSDictionary *before = [self exitPreferenceSnapshot];
  result = worker_debugger_command( &workerDebugger, generation, [command UTF8String],
                                    top, &parsed, &next );
  if( result == FUSE_HOST_OPERATION_EXITING ) {
    if( !exitPreferences ) exitPreferences = [before retain];
    return;
  }
  if( result != FUSE_HOST_OPERATION_OK ) {
    dispatch_async( dispatch_get_main_queue(), ^{
      [[DebuggerController singleton] workerRejectedCommand:generation];
    } );
    ui_error( UI_ERROR_ERROR, "Could not refresh debugger (status %d)", result );
    return;
  }
  if( workerDebugger.stopped ) {
    [self publishDebuggerStop:&next];
  } else {
    dispatch_async( dispatch_get_main_queue(), ^{
      [[DebuggerController singleton] workerResumed:generation];
    });
    time = CFAbsoluteTimeGetCurrent();
    if( !isPaused ) [self startEmulationTimer];
  }
}

-(void) resolveMediaDecision:(BOOL (^)(void))reply
{
  /* A reply may arrive before the next turn observes NEEDS_DECISION.
     The host checks its ID; stale or chained replies must not resume us. */
  if( fuse_exiting || machineFailure ) return;
  if( !reply() || !decisionPending || fuse_exiting ) return;
  decisionPending = NO;
  if( rollbackPending ) {
    rollbackPending = NO;
    [self refreshStoppedDebugger];
  }
  time = CFAbsoluteTimeGetCurrent();
  [self startEmulationTimer];
}

-(BOOL) runWorkerFrame:(BOOL)frame budget:(unsigned long)budget
{
  worker_debugger_stop stop;
  fuse_run_result result;

  if( workerDebugger.stopped || isPaused || decisionPending || fuse_exiting ||
      fuse_emulation_paused ) return NO;
  /* Sample physical input once per host turn, independent of frame count. */
  if( joystickFocused ) ui_joystick_poll();
  result = worker_debugger_turn( &workerDebugger, frame, budget );
  switch( result ) {
  case FUSE_RUN_COMPLETED:
    return YES;
  case FUSE_RUN_PAUSED:
    /* An independent core pause is not ours to release. The next tick
       checks the pause count before polling input or entering Fuse. */
    return NO;
  case FUSE_RUN_INTERRUPTED:
    /* Discard the old machine's remaining budget, not a frame to replay. */
    time = CFAbsoluteTimeGetCurrent();
    return NO;
  case FUSE_RUN_BUSY:
    /* Yield to the outer scheduler rather than spinning in fastload. */
    return NO;
  case FUSE_RUN_NEEDS_DECISION:
    decisionPending = YES;
    [self stopEmulationTimer];
    return NO;
  case FUSE_RUN_DEBUGGER_STOPPED:
    [self stopEmulationTimer];
    if( worker_debugger_park( &workerDebugger, &stop ) == FUSE_HOST_OPERATION_OK )
      [self publishDebuggerStop:&stop];
    else {
      fuse_exiting = 1;
      ui_error( UI_ERROR_ERROR, "Could not capture debugger state" );
    }
    return NO;
  case FUSE_RUN_NOT_READY:
  case FUSE_RUN_INVALID_ARGUMENT:
    fuse_exiting = 1;
    ui_error( UI_ERROR_ERROR, "Cannot continue emulation (run status %d)", result );
    break;
  case FUSE_RUN_EXITING:
    [self captureTurnExitPreferences];
    fuse_exiting = 1;
    break;
  }
  [self stopEmulationTimer];
  return NO;
}

-(BOOL) audioTurnReady
{
  return !fuse_exiting && !isPaused && !decisionPending &&
         !workerDebugger.stopped && sound_enabled;
}

/* Menu callbacks can arrive inside a core operation. Coalesce them until
   the worker is back at its outer run loop, including while paused. */
static atomic_bool mediaMenusDirty = true;

void
cocoa_invalidate_media_menus( void )
{
  atomic_store( &mediaMenusDirty, true );
}

/* The native A/B menus address the first available controller, even when
   its drive is disabled. Distinguish an empty slot from a busy engine. */
static BOOL
copy_native_drive( int slot, fuse_disk_drive_info **info )
{
  *info = NULL;
  if( slot < 0 || slot > 1 ) return NO;
  for( int controller = FUSE_DISK_CONTROLLER_PLUS3;
       controller <= FUSE_DISK_CONTROLLER_DIDAKTIK; controller++ ) {
    fuse_host_operation_result result = fuse_host_copy_disk_drive_info( controller, slot, info );
    if( result == FUSE_HOST_OPERATION_INVALID_ARGUMENT ) continue; /* Not registered. */
    if( result != FUSE_HOST_OPERATION_OK ) return NO;
    if( (*info)->available ) return YES;
    fuse_disk_drive_info_free( *info );
    *info = NULL;
  }
  return YES;
}

-(bycopy NSDictionary *) diskSnapshot:(int)slot
{
  if( slot < 0 || slot > 1 || fuse_exiting || machineFailure || decisionPending ||
      pendingSettings.candidate || !machine_current ) return nil;

  fuse_disk_drive_info *info;
  if( !copy_native_drive( slot, &info ) ) return nil;
  if( !info ) return @{};
  NSDictionary *snapshot = @{ @"controller": @(info->controller), @"name": @(info->name),
    @"enabled": @(info->available && info->enabled), @"loaded": @(info->loaded),
    @"flipped": @(info->flipped), @"protected": @(info->write_protected) };
  fuse_disk_drive_info_free( info );
  return snapshot;
}

/* The two native menus address the first active controller, never a
   combination of master and slave from different interfaces. */
-(bycopy NSArray *) storageTargets
{
  static const periph_type controllers[] = { PERIPH_TYPE_DIVIDE, PERIPH_TYPE_SIMPLEIDE,
    PERIPH_TYPE_ZXATASP, PERIPH_TYPE_ZXCF, PERIPH_TYPE_DIVMMC, PERIPH_TYPE_ZXMMC };
  NSMutableArray *targets = [NSMutableArray array];
  for( NSUInteger i = 0; i < sizeof(controllers) / sizeof(*controllers); i++ ) {
    periph_type controller = controllers[i];
    BOOL dual = controller == PERIPH_TYPE_DIVIDE || controller == PERIPH_TYPE_SIMPLEIDE ||
                controller == PERIPH_TYPE_ZXATASP;
    for( int slot = 0; slot < ( dual ? 2 : 1 ); slot++ ) {
      libspectrum_ide_unit unit = slot ? LIBSPECTRUM_IDE_SLAVE : LIBSPECTRUM_IDE_MASTER;
      fuse_mass_storage_info *info = NULL;
      if( fuse_host_copy_mass_storage_info( controller, unit, &info ) != FUSE_HOST_OPERATION_OK )
        return nil;
      if( info->active ) {
        NSData *name = info->backing_name ? [NSData dataWithBytes:info->backing_name
          length:strlen( info->backing_name )] : nil;
        [targets addObject:@{ @"controller": @(controller), @"slot": @(slot),
                              @"backing": name ?: [NSNull null] }];
      }
      fuse_mass_storage_info_free( info );
      if( !targets.count ) break;
    }
    if( targets.count ) break;
  }
  return [NSArray arrayWithArray:targets];
}

-(BOOL) changeStorage:(bycopy NSDictionary *)target path:(bycopy NSString *)path eject:(BOOL)eject
{
  if( ![self canPerformPausedOperation] || !target || ![[self storageTargets] containsObject:target] )
    return NO;
  periph_type controller = [target[@"controller"] intValue];
  libspectrum_ide_unit unit = [target[@"slot"] boolValue] ? LIBSPECTRUM_IDE_SLAVE : LIBSPECTRUM_IDE_MASTER;
  cocoa_invalidate_media_menus();
  if( !path && !eject ) return fuse_host_commit_mass_storage( controller, unit ) == FUSE_HOST_OPERATION_OK;
  if( eject && path ) return NO;
  const char *file = path.fileSystemRepresentation;
  fuse_open_request request = { .question = FUSE_OPEN_SAVE_MASS_STORAGE };
  request.detail.mass_storage.controller = controller;
  request.detail.mass_storage.unit = unit;
  fuse_host_operation_result result = eject ?
    fuse_host_eject_mass_storage( controller, unit, &request.id ) :
    fuse_host_insert_mass_storage( controller, unit, file, &request.id );
  [self beginMediaChange:result request:request incoming:file closing:eject];
  return result == FUSE_HOST_OPERATION_OK;
}

/* Fuse 1.10.2 can write an unnamed cartridge without retaining the path.
   Remember only that missing destination. A successful New invalidates
   it even when both the old and new cartridges are unnamed. */
-(void) forgetMicrodriveTarget:(int)slot
{
  [microdriveTargets[slot] release];
  microdriveTargets[slot] = nil;
  microdriveGeneration[slot]++;
}

-(NSDictionary *) cartridgeMenus
{
  unsigned inserted = 0, protected = 0, available = 0;
  for( int i = 0; i < 8; i++ ) {
    fuse_microdrive_info *info = NULL;
    if( fuse_host_copy_microdrive_info( i, &info ) != FUSE_HOST_OPERATION_OK ) return nil;
    if( microdriveTargets[i] && ( !info->inserted || info->filename ) )
      [self forgetMicrodriveTarget:i];
    if( info->available ) available |= 1u << i;
    if( info->available && info->inserted ) {
      inserted |= 1u << i;
      if( info->write_protected ) protected |= 1u << i;
    }
    fuse_microdrive_info_free( info );
  }
  fuse_cartridge_info *if2 = NULL, *dock = NULL;
  if( fuse_host_copy_cartridge_info( FUSE_CARTRIDGE_INTERFACE2, &if2 ) != FUSE_HOST_OPERATION_OK )
    return nil;
  if( fuse_host_copy_cartridge_info( FUSE_CARTRIDGE_TIMEX_DOCK, &dock ) != FUSE_HOST_OPERATION_OK ) {
    fuse_cartridge_info_free( if2 );
    return nil;
  }
  NSDictionary *media = @{ @"available": @(available), @"inserted": @(inserted),
    @"protected": @(protected), @"cartridge": @(if2->available || dock->available),
    @"if2": @(if2->loaded), @"dock": @(dock->loaded) };
  fuse_cartridge_info_free( if2 );
  fuse_cartridge_info_free( dock );
  return media;
}

-(void) publishMediaMenusIfNeeded
{
  if( !atomic_exchange( &mediaMenusDirty, false ) ) return;
  NSDictionary *a = [self diskSnapshot:0], *b = [self diskSnapshot:1];
  NSArray *targets = [self storageTargets];
  NSDictionary *media = [self cartridgeMenus];
  if( !a || !b || !targets || !media ) {
    cocoa_invalidate_media_menus();
    return;
  }

  /* A tape block description can fail independently of the other media.
     Keep the previous recording state in that case, and retry busy reads. */
  fuse_tape_info *info = NULL;
  fuse_host_operation_result result = fuse_host_copy_tape_info( &info );
  NSNumber *recording = publishedMediaMenus[@"recording"];
  if( result == FUSE_HOST_OPERATION_OK ) {
    recording = @(info->recording != 0);
    fuse_tape_info_free( info );
  } else if( result == FUSE_HOST_OPERATION_BUSY ) {
    cocoa_invalidate_media_menus();
  }

  NSArray *drives = @[ a, b ];
  BOOL disksChanged = ![drives isEqual:publishedMediaMenus[@"drives"]];
  BOOL storageChanged = ![targets isEqual:publishedMediaMenus[@"storage"]];
  BOOL cartridgesChanged = ![media isEqual:publishedMediaMenus[@"cartridges"]];
  BOOL tapeChanged = recording && ![recording isEqual:publishedMediaMenus[@"recording"]];
  if( !disksChanged && !storageChanged && !cartridgesChanged && !tapeChanged ) return;

  NSDictionary *snapshot = @{ @"drives": drives, @"storage": targets,
                              @"cartridges": media, @"recording": recording ?: @NO };
  [publishedMediaMenus release];
  publishedMediaMenus = [snapshot retain];
  dispatch_async( dispatch_get_main_queue(), ^{
    FuseController *controller = [FuseController singleton];
    if( disksChanged ) [controller updateDiskMenus:drives];
    if( storageChanged ) [controller updateStorageMenus:targets];
    if( cartridgesChanged ) [controller updateCartridgeMenus:media];
    if( tapeChanged ) [controller updateTapeRecording:recording.boolValue];
  });
}

-(void) serviceWorkerTurn
{
  /* Audio admission paces completed frames. A rejected turn or deferred
     release needs a timed wait, even without a running emulation timer. */
  NSDate *deadline = [NSDate distantFuture];
  if( releasePending && !decisionPending ) {
    deadline = [NSDate dateWithTimeIntervalSinceNow:timerInterval];
  } else if( [self audioTurnReady] ) {
    deadline = audioWaiting ? [NSDate dateWithTimeIntervalSinceNow:timerInterval]
                            : [NSDate distantPast];
  }
  [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:deadline];

  /* Only retry after returning from any nested host callback. */
  if( fuse_exiting || machineFailure || decisionPending ) return;
  if( releasePending ) [self unpause];
  if( [self audioTurnReady] ) {
    audioWaiting = ![self runWorkerFrame:YES budget:0];
    time = CFAbsoluteTimeGetCurrent();
  }
}

+(Emulator *) instance
{
  return instance;
}

/* Deliver a value before the first framebuffer, and again only after an
   accepted edit. Never round-trip to the worker from a Metal draw. */
static void
publish_video_settings( const settings_info *settings )
{
  DisplayVideoPolicy policy = 0;
  if( cocoa_adapter.full_screen_panorama ) policy |= DisplayPanorama;
  if( settings->statusbar ) policy |= DisplayStatusBar;
  if( cocoa_adapter.bilinear_filter ) policy |= DisplayBilinear;
  emulation_session_perform_on_main_thread( [EmulationSessionController instance],
    @selector(applyVideoSettings:), @(policy), NO );
}

-(oneway void) mirrorFullscreen:(BOOL)fullscreen
{
  /* Only the legacy Cocoa diagnostic path still needs this flag. */
  if( !fuse_exiting && !machineFailure && settings_current_is_owned() )
    settings_current.full_screen = fullscreen;
}

/* 1.10.2 registers the catalogue during preparation and frees it on
   shutdown. Only the owner visits the core records. Publish once, in
   registration order, before any startup chooser can open Settings. */
static void
publish_machine_catalogue( void )
{
  NSMutableArray *models = [NSMutableArray arrayWithCapacity:machine_count];
  for( int i = 0; i < machine_count; i++ ) {
    const fuse_machine_info *info = machine_types[i];
    Machine *model = [[Machine alloc] initWithIdentifier:@(info->id)
      name:@(libspectrum_machine_name( info->machine )) type:info->machine
      timex:!!info->timex capabilities:info->capabilities index:i];
    [models addObject:model];
    [model release];
  }
  emulation_session_perform_on_main_thread( [Machine class], @selector(installCatalogue:),
                                            [NSArray arrayWithArray:models], YES );
}

/* connectWithPorts: keeps the provider and resource path alive through shutdown. */
- (BOOL)prepareHostWithProvider:(cocoa_rom_provider *)provider
{
  settings_info host = { 0 };
  cocoa_rom_preflight report;
  NSMutableArray *disabled = [NSMutableArray array];
  fuse_host_resources resources = { provider, cocoa_acquire_rom };
  int explicitMachine;
  if( !launchSettings ) return NO;
  int first = cocoa_parse_launch_options( launchSettings, ac, av, &explicitMachine );
  if( cocoa_preflight_host_roms( provider, launchSettings, explicitMachine, &host, &report, disabled ) ) {
    NSString *message = report.missing_bank ?
      [NSString stringWithFormat:@"Could not load a valid ROM for %s.", report.missing_bank] :
      @"Could not prepare the selected machine.";
    cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_ERROR, message.UTF8String );
    settings_free( &host );
    return NO;
  }
  if( report.used_48 || disabled.count ) {
    /* Preflight changes only this session. Omit these keys from the final
       write rather than restoring old values over later user edits. */
    temporaryLaunchKeys = [[NSMutableSet alloc] initWithArray:disabled];
    NSMutableArray *notices = [NSMutableArray array];
    if( report.used_48 ) {
      [temporaryLaunchKeys addObject:@"machine"];
      [notices addObject:[NSString stringWithFormat:
        @"The saved machine needs %s. Fuse is using Spectrum 48K for this session.", report.missing_bank]];
    }
    if( disabled.count ) [notices addObject:[NSString stringWithFormat:
      @"Missing ROMs disabled these peripherals for this session: %@.",
      [NSListFormatter localizedStringByJoiningStrings:disabled]]];
    cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_WARNING,
                                [notices componentsJoinedByString:@"\n\n"].UTF8String );
  }
  cocoa_startup_actions actions = cocoa_extract_startup_actions( &host );
  cocoa_startup_dispatch startup = { &actions, host.embed_snapshot, { 0 } };
  BOOL prompt = host.joy_prompt;
  /* A previous session's window state is not a request to enter full screen. */
  host.full_screen = 0;
  cocoa_prepare_typist( &host, &cocoa_adapter );
#if COCOA_PINNED_SETTINGS
  host.joy_keyboard = cocoa_adapter.joy_keyboard;
#endif
  publish_video_settings( &host );
  BOOL ready = cocoa_prepare_host( &host, &resources, hostDiagnostics ) == FUSE_INIT_READY;
  settings_free( &host );
  if( ready ) publish_machine_catalogue();
  for( int i = first; ready && i < ac; i++ )
    ready = cocoa_stage_launch_file( &actions, av[i] ) == FUSE_HOST_OPERATION_OK;
  if( ready ) {
    ready = [self parkStartup:&startup prompt:prompt completion:^( fuse_host_operation_result result ) {
      if( result == FUSE_HOST_OPERATION_MEDIA_ERROR ) {
        /* Do not retry a partially applied batch. A file error leaves the
           host usable; FAILED and admission errors must not resume it. */
        BOOL reported = NO;
        for( NSDictionary *entry in hostDiagnostics )
          if( [entry[@"level"] intValue] == FUSE_DIAGNOSTIC_ERROR ) reported = YES;
        if( !reported ) cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_ERROR,
                                                    "Could not open the requested startup media." );
      } else if( result != FUSE_HOST_OPERATION_OK && result != FUSE_HOST_OPERATION_CANCELLED ) {
        if( result != FUSE_HOST_OPERATION_EXITING && !hostDiagnostics.count )
          cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_ERROR,
                                      "Fuse could not finish starting the emulator." );
        fuse_exiting = 1;
        return;
      }
      dispatch_async( dispatch_get_main_queue(), ^{
        [[FuseController singleton] finishHostLaunch];
#ifdef FUSE_COCOA_TRACE_STARTUP
        fprintf( stderr, "host-execution: launch complete\n" );
#endif
      } );
    }];
  }
  cocoa_discard_startup_actions( &actions );
  return ready;
}

-(void) connectWithPorts:(NSArray *)portArray
{
  NSAutoreleasePool *pool;
  NSConnection *serverConnection;
  CFRunLoopRef run_loop;

  pool = [[NSAutoreleasePool alloc] init];

  serverConnection = [NSConnection
                      connectionWithReceivePort:[portArray objectAtIndex:0]
                      sendPort:[portArray objectAtIndex:1]];
  [serverConnection setRootObject:self];
  proxy_session = (EmulationSessionController *)[serverConnection rootProxy];
  [proxy_session setServer:self];
  run_loop = CFRetain( CFRunLoopGetCurrent() );
  dispatch_async( dispatch_get_main_queue(), ^{
    [[EmulationSessionController instance] setEmulatorRunLoop:run_loop];
    CFRelease( run_loop );
  });

  cocoa_run_core_command_if_requested( ac, av );

  cocoa_rom_provider provider;
  [self startHostWithProvider:&provider];
  if( launchSettings ) {
    settings_free( launchSettings );
    free( launchSettings );
    launchSettings = NULL;
  }

  /* Initialization time is not a silent-mode execution budget. */
  time = CFAbsoluteTimeGetCurrent();
  while( !fuse_exiting ) {
    @autoreleasepool {
      if( pendingDocuments.count && !decisionPending && !pendingSettings.candidate ) {
        [self pause];
        while( pendingDocuments.count && [self canPerformPausedOperation] ) {
          NSString *path = [[pendingDocuments.firstObject retain] autorelease];
          [pendingDocuments removeObjectAtIndex:0];
          [self openFile:path.fileSystemRepresentation];
        }
        if( fuse_exiting ) break;
        [self unpause];
      }
      if( pendingInput.count ) [self drainInput];
      [self publishMouseEnabledIfNeeded];
      [self publishMediaMenusIfNeeded];
      [self publishTapeIfNeeded];
      [self publishRecordingStateIfNeeded];
      [self publishMachineControlsIfNeeded];
      [self serviceWorkerTurn];
      if( hostDiagnostics.count )
        cocoa_deliver_host_diagnostics( hostDiagnostics, receiveDiagnostics );
    }
  }

  [self stopEmulationTimer];
  [serverConnection invalidate];
  [pendingInput release];
  pendingInput = nil;
  [heldKeys release];
  heldKeys = nil;
  g_hash_table_destroy( unicode_keysyms_hash );
  g_hash_table_destroy( recreated_keysyms_hash );
  reset_keystate();
  [quitPreferences release];
  quitPreferences = nil;
  pendingQuitID = 0;
  for( int i = 0; i < 8; i++ ) [self forgetMicrodriveTarget:i];
  [publishedMediaMenus release];
  publishedMediaMenus = nil;
  [pendingDocuments release];
  pendingDocuments = nil;
  [movieChooser release];
  movieChooser = nil;
  replayToMovie = NO;
  pendingMediaID = 0;
  [pendingMediaPath release];
  pendingMediaPath = nil;
  discard_parked_startup( parkedStartup );
  parkedStartup = NULL;
  discard_settings_question();
  [self shutdownHost];
  [pool release];
}

- (void)startHostWithProvider:(cocoa_rom_provider *)provider
{
  [self beginHostSessionWithInbox:[NSMutableArray array] receive:^(NSArray *batch) {
    NSMutableOrderedSet *messages = [NSMutableOrderedSet orderedSet];
    NSAlertStyle style = NSAlertStyleInformational;
    for( NSDictionary *entry in batch ) {
      [messages addObject:entry[@"message"]];
      switch( [entry[@"level"] intValue] ) {
      case FUSE_DIAGNOSTIC_ERROR: style = NSAlertStyleCritical; break;
      case FUSE_DIAGNOSTIC_WARNING:
        if( style != NSAlertStyleCritical ) style = NSAlertStyleWarning;
        break;
      }
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = style;
    alert.messageText = style == NSAlertStyleCritical ? @"Fuse Error" :
                        style == NSAlertStyleWarning ? @"Fuse Warning" : @"Fuse";
    alert.informativeText = [messages.array componentsJoinedByString:@"\n\n"];
    [alert runModal];
    [alert release];
  }];
  *provider = cocoa_host_rom_provider( NSBundle.mainBundle.resourcePath.fileSystemRepresentation,
                                       hostDiagnostics );
  if( ![self prepareHostWithProvider:provider] ) {
    if( !hostDiagnostics.count )
      cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_ERROR,
                                  "Could not initialize the emulator." );
#ifdef FUSE_COCOA_TRACE_STARTUP
    fprintf( stderr, "host-execution: preparation failed\n" );
#endif
    fuse_exiting = 1;
  }
}

- (void)shutdownHost
{
  int exitCode = debugger_get_exit_code();
  NSDictionary *values = machineFailure ? nil : exitPreferences;
  if( values && temporaryLaunchKeys.count ) {
    NSMutableDictionary *filtered = [NSMutableDictionary dictionaryWithDictionary:values];
    [filtered removeObjectsForKeys:temporaryLaunchKeys.allObjects];
    values = [NSDictionary dictionaryWithDictionary:filtered];
  }
  cocoa_shutdown_host( hostDiagnostics, values, receiveDiagnostics );
  cocoa_clear_native_settings( &cocoa_adapter );
  [temporaryLaunchKeys release];
  temporaryLaunchKeys = nil;
  [hostDiagnostics release];
  hostDiagnostics = nil;
  [receiveDiagnostics release];
  receiveDiagnostics = nil;
  [exitPreferences release];
  exitPreferences = nil;

  /* Only the main thread may terminate AppKit. Report completion after
     core shutdown, including for UI-initiated quits. */
  NSString *failure = machineFailure;
  dispatch_async( dispatch_get_main_queue(), ^{
    if( failure ) {
      NSAlert *alert = [[NSAlert alloc] init];
      [alert setAlertStyle:NSAlertStyleCritical];
      [alert setMessageText:@"Fuse couldn’t switch machines"];
      [alert setInformativeText:failure];
      [alert addButtonWithTitle:@"Quit"];
      [alert runModal];
      [alert release];
    }
    [[EmulationSessionController instance] emulatorDidFinishWithExitCode:exitCode];
  });
  [machineFailure release];
  machineFailure = nil;

  instance = nil;
}

-(void) stop
{
  if( !machineFailure && !decisionPending && !releasePending ) [self pause];
  if( !exitPreferences ) exitPreferences = [[self exitPreferenceSnapshot] retain];
  fuse_exiting = 1;
}

-(id) init
{
  if ( instance ) {
    [self dealloc];
    self = instance;
  } else {
    self = [super init];
    instance = self;

    NSAssert( [NSThread isMainThread], @"Capture native preferences before starting the worker" );
    launchSettings = calloc( 1, sizeof( *launchSettings ) );
    if( launchSettings ) {
      settings_defaults( launchSettings );
      launchSettings->autosave_settings = 1;
      cocoa_read_native_settings( &cocoa_adapter, NSUserDefaults.standardUserDefaults );
      if( cocoa_read_preferences( launchSettings, NSUserDefaults.standardUserDefaults ) ) {
        settings_free( launchSettings );
        free( launchSettings );
        launchSettings = NULL;
      }
    }
    [self initKeyboard];
  }

  timer = nil;
  timerInterval = 1.0f / 50.0f;
  isPaused = 0;
  hostPauseOwned = NO;

  optDown = NO;
  ctrlDown = NO;
  shiftDown = NO;
  commandDown = NO;

  return self;
}

-(void) updateEmulation:(NSTimer*)theTimer
{
  CFTimeInterval nowTime = CFAbsoluteTimeGetCurrent();
  CFTimeInterval deltaTime = nowTime - time;
  /* Audio-driven frames run in connectWithPorts:, not in timer callbacks. */
  time = nowTime;
  if( !fuse_exiting && !isPaused && !decisionPending && !workerDebugger.stopped && !sound_enabled &&
      deltaTime > 0.0 && deltaTime <= 1.0 ) { /* skip pauses */
    [self updateEmulationForTimeDelta:deltaTime];
  }

  /* Timers don't make -runMode:beforeDate: return. Fastloading can re-enable
     sound inside this callback while the owner loop is still waiting until
     distantFuture. End that turn so audio-driven execution can resume without
     an unrelated input event. Likewise, expose a debugger exit immediately. */
  if( fuse_exiting ) [self stopEmulationTimer];
  if( fuse_exiting || ( !isPaused && sound_enabled ) )
    CFRunLoopStop( CFRunLoopGetCurrent() );
}

/* given a delta time in seconds, update overall emulation state */
-(void) updateEmulationForTimeDelta:(CFTimeInterval)deltaTime
{
  if( fuse_exiting || isPaused || decisionPending || workerDebugger.stopped || sound_enabled ) return;

  /* If we're fastloading, keep running frames until we have used up 95% of
     the timer interval. */
  if( settings_current.fastload && timer_fastloading_active() ) {
    int done = 0;
    CFTimeInterval startTime = CFAbsoluteTimeGetCurrent();
    while( !done && !fuse_exiting && !sound_enabled ) {
      if( ![self runWorkerFrame:YES budget:0] ) break;
      CFTimeInterval endTime = CFAbsoluteTimeGetCurrent();
      if( (endTime - startTime) > (0.95 * timerInterval) ) 
        done = 1;
    }
  } else {
    float speed = ( settings_current.emulation_speed < 1 ?
                    100.0                                :
                    settings_current.emulation_speed ) / 100.0;
    libspectrum_dword time_tstates = deltaTime *
                                     machine_current->timings.processor_speed *
                                     speed + 0.5;
    if( time_tstates ) [self runWorkerFrame:NO budget:time_tstates];
  }
}

-(void) setEmulationHz:(float)hz
{
  /* Two silent-mode ticks per frame. Reset runs inside Fuse, so change
     only the worker timer, never the host pause count. A parked worker
     will pick up the new interval when it resumes. */
  float interval = 0.5f / hz;
  if( interval == timerInterval ) return;
  timerInterval = interval;
  if( timer ) {
    [self stopEmulationTimer];
    time = CFAbsoluteTimeGetCurrent();
    [self startEmulationTimer];
  }
}

-(void) openFile:(const char *)filename
{
  if( ![self canPerformPausedOperation] || !filename ) return;
  /* Released generic Open omits SCR and MLT. Check file contents only for
     possible screens or when protecting an active recording or replay. */
  libspectrum_id_t type = LIBSPECTRUM_ID_UNKNOWN;
  libspectrum_class_t kind;
  fuse_screenshot_format format;
  BOOL active = rzx_recording || rzx_playback;
  if( libspectrum_identify_file_raw( &type, filename, NULL, 0 ) ||
      libspectrum_identify_class( &kind, type ) ) return;
  if( active || kind == LIBSPECTRUM_CLASS_SCREENSHOT || kind == LIBSPECTRUM_CLASS_COMPRESSED ) {
    utils_file file;
    utils_file_init( &file, filename );
    BOOL refuse = utils_file_identify( &file ) ||
                  ( active && file.file_class == LIBSPECTRUM_CLASS_RECORDING );
    type = file.type;
    utils_file_free( &file );
    if( refuse ) return;
  }
  fuse_open_request request = { 0 };
  fuse_host_operation_result result;
  if( cocoa_screen_format( type, &format ) ) {
    /* Preserve generic Open's RZX teardown before changing screen RAM. */
    if( active && fuse_host_stop_rzx() != FUSE_HOST_OPERATION_OK ) return;
    result = fuse_host_load_screenshot( format, filename );
  } else {
    result = fuse_host_open_file( filename, &request );
  }
  [self beginMediaChange:result request:request incoming:filename closing:NO];
}

-(void) openDocument:(bycopy NSString *)path
{
  if( !path.length || fuse_exiting || machineFailure ) return;
  /* Finder may deliver several documents while a previous one is asking
     a question. Keep their order without reusing the startup cursor. */
  if( !decisionPending && !pendingDocuments.count && !pendingSettings.candidate ) {
    [self openFile:path.fileSystemRepresentation];
    return;
  }
  if( !pendingDocuments ) pendingDocuments = [NSMutableArray new];
  [pendingDocuments addObject:[NSString stringWithString:path]];
}

/* Core notifications can run inside a host operation. Only mark the
   worker's browser data dirty here; read it between turns. */
static unsigned long tapeGeneration = 1;
static BOOL tapeDirty, tapeBrowserRequested;

int
ui_tape_browser_update( ui_tape_browser_update_type change, libspectrum_tape_block *block )
{
  if( change == UI_TAPE_BROWSER_NEW_TAPE || change == UI_TAPE_BROWSER_NEW_BLOCK )
    tapeGeneration++;
  tapeDirty = YES;
  return 0;
}

/* The released host rows do not expose Archive Info IDs or raw text.
   Preserve Fredrick Meunier's Cocoa labels, CP1252 and WoS price handling. */
static void
copy_archive_entries( libspectrum_tape_block *block, void *context )
{
  if( libspectrum_tape_block_type( block ) != LIBSPECTRUM_TAPE_BLOCK_ARCHIVE_INFO ) return;
  NSArray *labels = @[ @"Title", @"Publishers", @"Authors", @"Year", @"Languages",
                       @"Category", @"Price", @"Loader", @"Origin" ];
  NSMutableArray *entries = context;
  for( size_t i = 0; i < libspectrum_tape_block_count( block ); i++ ) {
    int code = libspectrum_tape_block_ids( block, i );
    const char *raw = libspectrum_tape_block_texts( block, i );
    /* libspectrum 1.9 converts TZX CP1252 to UTF-8 on input. */
    NSString *text = [NSString stringWithUTF8String:raw ?: ""];
    if( !text ) text = [NSString stringWithCString:raw encoding:NSWindowsCP1252StringEncoding];
    if( !text ) text = [NSString stringWithCString:raw encoding:NSISOLatin1StringEncoding];
    NSString *label = code == 255 ? @"Comment" : code < 9 ? labels[code] : @"Unknown";
    if( code == 1 || code == 2 || code == 4 )
      text = [text stringByReplacingOccurrencesOfString:@"\n" withString:@", "];
    if( code == 6 ) text = [text stringByReplacingOccurrencesOfString:@"&euro;" withString:@"€"
      options:NSCaseInsensitiveSearch range:NSMakeRange( 0, text.length )];
    [entries addObject:@{ @"type": label, @"data": code == 3 ? (id)@(text.intValue) : text,
                          @"id": @(code) }];
  }
}

-(bycopy NSDictionary *) tapeSnapshot
{
  fuse_tape_info *info = NULL;
  if( fuse_host_copy_tape_info( &info ) != FUSE_HOST_OPERATION_OK ) return nil;
  NSMutableArray *rows = [NSMutableArray arrayWithCapacity:info->block_count];
  for( size_t i = 0; i < info->block_count; i++ ) {
    fuse_tape_block_info *block = &info->blocks[i];
    NSString *details = [NSString stringWithUTF8String:block->details ?: ""];
    [rows addObject:@{ @"type": @(block->description ?: ""), @"data": details ?: @"" }];
  }
  NSMutableArray *archive = [NSMutableArray array];
  tape_foreach( copy_archive_entries, archive );
  NSDictionary *snapshot = @{ @"rows": [NSArray arrayWithArray:rows], @"archive": [NSArray arrayWithArray:archive],
    @"generation": @(tapeGeneration), @"current": @(info->current_block), @"modified": @(info->modified),
    @"playing": @(info->playing), @"recording": @(info->recording) };
  fuse_tape_info_free( info );
  return snapshot;
}

-(void) publishTapeIfNeeded
{
  if( !tapeBrowserRequested || !tapeDirty || decisionPending || machineFailure ||
      fuse_engine_check_operation() != FUSE_HOST_OPERATION_OK ) return;
  tapeDirty = NO;
  NSDictionary *snapshot = [self tapeSnapshot];
  if( !snapshot ) return;
  dispatch_async( dispatch_get_main_queue(), ^{
    [[TapeBrowserController singleton] applySnapshot:snapshot];
  });
}

-(BOOL) selectTapeBlock:(int)row generation:(unsigned long)generation
{
  tapeDirty = YES;
  return generation == tapeGeneration && !decisionPending && !machineFailure &&
         fuse_host_select_tape_block( row ) == FUSE_HOST_OPERATION_OK;
}

-(int) tapeWrite:(const char *)filename
{
  if( ![self canPerformPausedOperation] ) return 1;
  tapeDirty = YES;
  return fuse_host_save_tape_file( filename ) != FUSE_HOST_OPERATION_OK;
}

-(void) tapeTogglePlay
{
  if( !decisionPending ) fuse_host_toggle_tape_play();
}

-(void) tapeToggleRecord
{
  fuse_tape_info *info = NULL;
  if( decisionPending || fuse_host_copy_tape_info( &info ) != FUSE_HOST_OPERATION_OK ) return;
  if( info->recording ) fuse_host_stop_tape_recording();
  else if( settings_current.tape_traps )
    ui_error( UI_ERROR_WARNING, "Disable tape traps before starting tape recording." );
  else fuse_host_start_tape_recording();
  fuse_tape_info_free( info );
  tapeDirty = YES;
}

-(void) tapeRewind
{
  if( !decisionPending ) fuse_host_rewind_tape();
}

/* A chooser authorizes a path, not a successful insertion. Keep the
   incoming path until the final reply, including any side-merge question. */
static void
publish_media_recent( NSString *path )
{
  if( !path ) return;
  dispatch_async( dispatch_get_main_queue(), ^{
    [[FuseController singleton] addRecentSnapshotWithString:path];
  });
}

-(void) presentRuntimeQuestion:(fuse_open_request)request closing:(BOOL)closing
{
  RuntimeMediaQuestion kind;
  switch( request.question ) {
  case FUSE_OPEN_SAVE_TAPE: kind = RuntimeTapeSave; break;
  case FUSE_OPEN_SAVE_FLOPPY: kind = RuntimeDiskSave; break;
  case FUSE_OPEN_MERGE_FLOPPY: kind = RuntimeDiskMerge; break;
  case FUSE_OPEN_SAVE_MASS_STORAGE: kind = RuntimeStorageSave; break;
  case FUSE_OPEN_MAP_JOYSTICK: kind = RuntimeJoystick; break;
  case FUSE_OPEN_RZX_EXTERNAL_SNAPSHOT: kind = RuntimeExternalSnapshot; break;
  default: return;
  }
  pendingMediaID = request.id;
  pendingMediaQuestion = kind;
  cocoa_present_media_question( request, settings_current.joy_prompt, closing,
    ^( fuse_media_decision_id identifier, fuse_open_question question,
       cocoa_startup_choice choice, NSString *path ) {
      [[EmulationSessionController instance] submitMediaDecision:^BOOL{
        if( kind == RuntimeJoystick || kind == RuntimeExternalSnapshot )
          return [self answerReplay:identifier question:kind joystick:choice.joystick path:path];
        return [self answerMedia:identifier question:kind choice:choice.media path:path merge:choice.merge];
      }];
    } );
}

-(void) beginMediaChange:(fuse_host_operation_result)result request:(fuse_open_request)request
                 incoming:(const char *)filename closing:(BOOL)closing
{
  cocoa_invalidate_media_menus();
  if( result == FUSE_HOST_OPERATION_OK && filename ) publish_media_recent( @(filename) );
  if( result != FUSE_HOST_OPERATION_NEEDS_DECISION ) {
    [self finishReplayIfNeeded:result];
    return;
  }
  pendingMediaPath = filename ? [@(filename) copy] : nil;
  decisionPending = YES;
  [self stopEmulationTimer];
  [self presentRuntimeQuestion:request closing:closing];
}

-(BOOL) answerMedia:(fuse_media_decision_id)identifier question:(RuntimeMediaQuestion)kind
             choice:(fuse_media_decision_choice)choice path:(NSString *)path merge:(BOOL)merge
{
  if( !decisionPending || !identifier || identifier != pendingMediaID ||
      kind != pendingMediaQuestion || fuse_exiting || machineFailure ) return NO;
  fuse_open_request next = { 0 };
  fuse_host_operation_result result;
  switch( kind ) {
  case RuntimeTapeSave:
    result = fuse_host_answer_tape_eject( identifier, choice, path.fileSystemRepresentation );
    tapeDirty = YES;
    break;
  case RuntimeDiskSave:
    result = fuse_host_answer_disk_eject( identifier, choice, path.fileSystemRepresentation, &next );
    break;
  case RuntimeDiskMerge:
    result = fuse_host_answer_disk_merge( identifier, merge );
    break;
  case RuntimeMicrodriveSave: {
    NSString *target = path;
    if( !target && choice == FUSE_MEDIA_DECISION_SAVE ) target = microdriveTargets[pendingMicrodriveSlot];
    result = fuse_host_answer_microdrive_eject( identifier, choice, target.fileSystemRepresentation );
    if( result == FUSE_HOST_OPERATION_OK ) [self forgetMicrodriveTarget:pendingMicrodriveSlot];
    break;
  }
  case RuntimeStorageSave:
    /* Save commits the attached backing, never a new path. */
    if( path ) return NO;
    result = fuse_host_answer_mass_storage_eject( identifier, choice );
    break;
  default: return NO;
  }
  if( choice == FUSE_MEDIA_DECISION_SAVE && ( result == FUSE_HOST_OPERATION_OK ||
      result == FUSE_HOST_OPERATION_NEEDS_DECISION ) ) publish_media_recent( path );
  return [self finishRuntimeAnswer:result next:next];
}

-(BOOL) answerReplay:(uint64_t)identifier question:(RuntimeMediaQuestion)kind
            joystick:(ui_confirm_joystick_t)joystick path:(NSString *)path
{
  if( !decisionPending || !identifier || identifier != pendingMediaID ||
      kind != pendingMediaQuestion || fuse_exiting || machineFailure ) return NO;
  fuse_open_request next = { 0 };
  fuse_host_operation_result result;
  if( kind == RuntimeExternalSnapshot ) {
    if( path && !path.fileSystemRepresentation ) return NO;
    result = fuse_host_answer_rzx_external_snapshot( identifier, path.fileSystemRepresentation, &next );
  } else if( kind == RuntimeJoystick && !path ) {
    fuse_host_joystick slot;
    switch( joystick ) {
    case UI_CONFIRM_JOYSTICK_NONE: break;
    case UI_CONFIRM_JOYSTICK_KEYBOARD: slot = FUSE_HOST_JOYSTICK_KEYBOARD; break;
    case UI_CONFIRM_JOYSTICK_JOYSTICK_1: slot = FUSE_HOST_JOYSTICK_1; break;
    case UI_CONFIRM_JOYSTICK_JOYSTICK_2: slot = FUSE_HOST_JOYSTICK_2; break;
    default: return NO;
    }
    result = fuse_host_answer_snapshot_joystick( identifier,
      joystick == UI_CONFIRM_JOYSTICK_NONE ? NULL : &slot, &next );
  } else return NO;
  return [self finishRuntimeAnswer:result next:next];
}

-(BOOL) finishRuntimeAnswer:(fuse_host_operation_result)result next:(fuse_open_request)next
{
  if( result == FUSE_HOST_OPERATION_BUSY || result == FUSE_HOST_OPERATION_INVALID_ARGUMENT ||
      ( result == FUSE_HOST_OPERATION_STALE && fuse_engine_pending_decision() != FUSE_DECISION_NONE ) )
    return NO;
  if( result == FUSE_HOST_OPERATION_NEEDS_DECISION ) {
    [self presentRuntimeQuestion:next closing:NO];
    return NO;
  }
  if( result == FUSE_HOST_OPERATION_OK ) publish_media_recent( pendingMediaPath );
  [pendingMediaPath release];
  pendingMediaPath = nil;
  pendingMediaID = 0;
  cocoa_invalidate_media_menus();
  return [self finishReplayIfNeeded:result];
}

-(int) tapeOpen:(const char *)filename
{
  if( ![self canPerformPausedOperation] ) return FUSE_HOST_OPERATION_BUSY;
  fuse_open_request request = { .question = FUSE_OPEN_SAVE_TAPE };
  fuse_host_operation_result result = fuse_host_insert_tape_file( filename, &request.id );
  [self beginMediaChange:result request:request incoming:filename closing:NO];
  return result;
}

-(void) tapeClear
{
  if( decisionPending || pendingSettings.candidate || machineFailure || fuse_exiting ) return;
  fuse_open_request request = { .question = FUSE_OPEN_SAVE_TAPE };
  fuse_host_operation_result result = fuse_host_request_tape_eject( &request.id );
  [self beginMediaChange:result request:request incoming:NULL closing:YES];
}

-(void) setTapeBrowserVisible:(BOOL)visible
{
  tapeBrowserRequested = visible;
  if( visible ) tapeDirty = YES;
}

-(void) refreshStoppedDebugger
{
  if( !workerDebugger.stopped || decisionPending || machineFailure || fuse_exiting ) return;
  worker_debugger_stop stop;
  if( worker_debugger_snapshot( &workerDebugger, &stop, -1 ) == FUSE_HOST_OPERATION_OK )
    [self publishDebuggerStop:&stop];
}

-(void) cocoaBreak
{
  if( workerDebugger.stopped ) [self refreshStoppedDebugger];
  else fuse_host_debugger_break();
}

-(void) pause
{
  fuse_host_operation_result result;

  /* A fresh request can take over the still-owned deferred release. */
  if( releasePending ) {
    releasePending = NO;
    return;
  }
  if( isPaused++ ) return;

  result = fuse_host_set_paused( 1 );
  if( result == FUSE_HOST_OPERATION_OK ||
      result == FUSE_HOST_OPERATION_MEDIA_ERROR ) {
    /* MEDIA_ERROR still owns Pause: RZX finalization may have failed. */
    hostPauseOwned = YES;
    /* Settings and media operations may remap slots. Release using the
       old routing; the next active turn samples both controllers afresh. */
    cocoa_joystick_clear();
  } else {
    /* Startup and synchronous legacy callbacks are not host-operation turns. */
    hostPauseOwned = NO;
    fuse_emulation_pause();
  }

  if( timer != nil ) {
    [self stopEmulationTimer];
  }
}

-(void) unpause
{
  fuse_host_operation_result result;

  if( !isPaused || --isPaused ) return;
  /* Execution can append or prune bookmarks after this pause ends. */
  rollbackGeneration++;

  if( hostPauseOwned ) {
    result = fuse_host_set_paused( 0 );
    if( result == FUSE_HOST_OPERATION_BUSY ) {
      /* Retry outside the callback, even with the periodic timer stopped.
         Only interrupt the initial wait; subsequent retries are paced. */
      isPaused = 1;
      if( !releasePending ) CFRunLoopStop( CFRunLoopGetCurrent() );
      releasePending = YES;
      return;
    }
    releasePending = NO;
    if( result != FUSE_HOST_OPERATION_OK && result != FUSE_HOST_OPERATION_FAILED ) {
      fuse_exiting = 1;
      CFRunLoopStop( CFRunLoopGetCurrent() );
      return;
    }
    /* FAILED here means timing reset failed after releasing the pause. */
    hostPauseOwned = NO;
  } else {
    fuse_emulation_unpause();
  }

  /* Never charge time spent paused (including Settings) to the next turn. */
  time = CFAbsoluteTimeGetCurrent();
  [self startEmulationTimer];
}

/* Stop RZX while its frame clock and event queue still belong to the old
   machine. Neither reset nor selection by ID does this for the frontend. */
static int
stop_rzx_before_reset( void )
{
  /* Idle is a successful no-op. Never reset after a failed finalisation. */
  return fuse_host_stop_rzx() != FUSE_HOST_OPERATION_OK;
}

/* Collect only this synchronous selection's errors. Other threads and
   ordinary diagnostics keep their existing presentation. */
static _Thread_local NSMutableArray *selectionErrors;
static _Thread_local NSUInteger selectionStart;

static void
begin_settings_errors( NSArray *inbox )
{
  selectionErrors = [NSMutableArray array];
  selectionStart = inbox.count;
}

BOOL
cocoa_capture_machine_error( const char *message )
{
  if( !selectionErrors ) return NO;
  NSString *text = [NSString stringWithUTF8String:message];
  if( text.length ) [selectionErrors addObject:text];
  return YES;
}

/* The panel lists individual physical locations only for small searches. */
static const size_t pokeLocationLimit = 20;

-(BOOL) canPerformPausedOperation
{
  return isPaused && !fuse_exiting && !machineFailure && !decisionPending && !pendingSettings.candidate;
}

-(bycopy NSDictionary *) pokeFinder:(PokeFinderCommand)command value:(NSInteger)value
{
  fuse_host_operation_result result;
  fuse_poke_match *matches = NULL;
  size_t count = 0;
  if( ![self canPerformPausedOperation] ) return nil;

  switch( command ) {
  case PokeFinderOpen:
    result = FUSE_HOST_OPERATION_OK;
    break;
  case PokeFinderReset:
    result = fuse_host_reset_poke_finder();
    break;
  case PokeFinderExact:
    if( value < 0 || value > 255 ) return nil;
    result = fuse_host_filter_poke_finder( FUSE_POKE_EXACT, (libspectrum_byte)value );
    break;
  case PokeFinderIncremented:
    result = fuse_host_filter_poke_finder( FUSE_POKE_INCREMENTED, 0 );
    break;
  case PokeFinderDecremented:
    result = fuse_host_filter_poke_finder( FUSE_POKE_DECREMENTED, 0 );
    break;
  default:
    return nil;
  }
  if( result != FUSE_HOST_OPERATION_OK ) return nil;
  result = fuse_host_copy_poke_matches( &matches, &count );
  /* Preserve searches across presentations. Only a first open or a reset
     invalidating the previous search needs a new physical RAM baseline. */
  if( command == PokeFinderOpen && result == FUSE_HOST_OPERATION_STALE ) {
    if( fuse_host_reset_poke_finder() != FUSE_HOST_OPERATION_OK ) return nil;
    result = fuse_host_copy_poke_matches( &matches, &count );
  }
  if( result != FUSE_HOST_OPERATION_OK ) return nil;

  NSMutableArray *locations = [NSMutableArray array];
  if( count <= pokeLocationLimit ) {
    for( size_t i = 0; i < count; i++ )
      [locations addObject:@{ @"bank": @(matches[i].bank), @"offset": @(matches[i].offset) }];
  }
  if( matches ) libspectrum_free( matches );
  return @{ @"count": @(count), @"locations": [NSArray arrayWithArray:locations] };
}

-(BOOL) watchPokeBank:(NSInteger)bank offset:(NSInteger)offset
{
  fuse_poke_match *matches = NULL;
  size_t count = 0;
  BOOL found = NO;
  if( ![self canPerformPausedOperation] || bank < 0 || offset < 0 || offset >= 0x4000 ) return NO;
  if( fuse_host_copy_poke_matches( &matches, &count ) != FUSE_HOST_OPERATION_OK ) return NO;
  if( count <= pokeLocationLimit ) {
    for( size_t i = 0; i < count; i++ ) {
      if( matches[i].bank == (size_t)bank && matches[i].offset == (size_t)offset ) found = YES;
    }
  }
  if( matches ) libspectrum_free( matches );
  if( !found ) return NO;

  /* 1.10.2 has no typed host operation for a physical RAM watchpoint.
     Suppress the synchronous UI callback while AppKit awaits this reply. */
  int previous = debugger_host_context();
  debugger_host_set_context( 1 );
  int error = debugger_breakpoint_add_address( DEBUGGER_BREAKPOINT_TYPE_WRITE,
    memory_source_ram, (int)bank, (libspectrum_word)offset, 0,
    DEBUGGER_BREAKPOINT_LIFE_PERMANENT, NULL );
  debugger_host_set_context( previous );
  if( !error && workerDebugger.stopped ) [self cocoaBreak];
  return !error;
}

-(BOOL) transferBinary:(bycopy NSString *)path start:(NSUInteger)start length:(NSUInteger)length load:(BOOL)load
{
  if( ![self canPerformPausedOperation] || !path.length ) return NO;
  const char *filename = path.fileSystemRepresentation;
  fuse_host_operation_result result = load ? fuse_host_load_binary( filename, start, length ) :
                                             fuse_host_save_binary( filename, start, length );
  return result == FUSE_HOST_OPERATION_OK;
}

-(bycopy NSArray *) trainerSnapshot
{
  fuse_pok_trainers *info = NULL;
  if( ![self canPerformPausedOperation] ||
      fuse_host_copy_pok_trainers( &info ) != FUSE_HOST_OPERATION_OK ) return nil;
  NSMutableArray *rows = [NSMutableArray arrayWithCapacity:info->count];
  for( size_t i = 0; i < info->count; i++ ) {
    const fuse_pok_trainer *entry = &info->trainers[i];
    const char *name = entry->name ?: "";
    NSString *title = [NSString stringWithUTF8String:name];
    if( !title ) title = [NSString stringWithCString:name encoding:NSISOLatin1StringEncoding];
    [rows addObject:@{ @"trainer": title, @"active": @(entry->active),
                       @"disabled": @(entry->disabled), @"asksValue": @(entry->asks_value),
                       @"index": @(i), @"generation": @(info->generation) }];
  }
  fuse_pok_trainers_free( info );
  return [NSArray arrayWithArray:rows];
}

-(BOOL) setTrainer:(NSUInteger)index generation:(uint64_t)generation enabled:(BOOL)enabled value:(int)value
{
  return [self canPerformPausedOperation] &&
         fuse_host_set_pok_trainer( generation, index, enabled, value ) == FUSE_HOST_OPERATION_OK;
}

-(bycopy NSData *) mappedMemorySnapshot
{
  const size_t length = 0x10000;
  if( ![self canPerformPausedOperation] ) return nil;

  libspectrum_byte *bytes = malloc( length );
  if( !bytes ) return nil;
  if( fuse_host_copy_memory( 0, length, bytes ) != FUSE_HOST_OPERATION_OK ) {
    free( bytes );
    return nil;
  }
  return [NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES];
}

-(bycopy NSDictionary *) machineSnapshot
{
  /* 1.10.2 has no host query for the active model. Keep this read on the
     owner; a saved preference need not be the machine currently running. */
  if( fuse_exiting || machineFailure || decisionPending || pendingSettings.candidate || !machine_current )
    return nil;
  return @{ @"id": @(machine_current->id), @"type": @(machine_current->machine),
            @"capabilities": @(machine_current->capabilities),
            @"processorSpeed": @(machine_current->timings.processor_speed),
            @"tstatesPerFrame": @(machine_current->timings.tstates_per_frame) };
}

-(bycopy NSDictionary *) settingsSnapshot
{
  settings_info *snapshot;
  if( !isPaused || machineFailure || decisionPending || pendingSettings.candidate ) return nil;
  if( fuse_host_copy_settings( &snapshot ) != FUSE_HOST_OPERATION_OK ) return nil;
  NSDictionary *values = cocoa_host_preference_values( snapshot );
  fuse_host_free_settings( snapshot );
  return values;
}

/* Only presentation and physical input mappings are adapter-owned. The host
   has already performed any machine, peripheral and printer operations. */
static void
apply_adapter_edits( NSDictionary *edits )
{
  cocoa_merge_native_values( &cocoa_adapter, edits );
  if( edits[@"phantomtypistmode"] )
    cocoa_adapter.typist_disabled = [edits[@"phantomtypistmode"] isEqual:@"Disabled"];
  if( edits[@"autoload"] ) cocoa_adapter.requested_auto_load = [edits[@"autoload"] boolValue];
  cocoa_merge_adapter_values( &settings_current, edits );
  if( edits[@"bilinear"] || edits[@"statusbar"] || edits[@"fullscreenpanorama"] )
    publish_video_settings( &settings_current );
  display_refresh_all();
  const char *mode = settings_current.start_scaler_mode;
  /* SCALER_NUM means no active scaler. Selection performs its own display
     swap and may replace the string owned by settings_current. */
  if( mode && ( current_scaler >= SCALER_NUM || strcmp( mode, scaler_id( current_scaler ) ) ) )
    scaler_select_id( mode );
  if( edits[@"joy1num"] || edits[@"joy2num"] ) {
    /* Reopen the selected devices, not Fuse's module registrations. */
    ui_joystick_end();
    joysticks_supported = ui_joystick_init();
  }
}

-(NSArray *) finishMachineErrors:(NSString *)terminalFallback
{
  /* The bulk host reports errors through the inbox rather than cocoaerror.
     Consume only errors from this call; keep unrelated notices for AppKit. */
  NSUInteger i = selectionStart;
  while( i < hostDiagnostics.count ) {
    NSDictionary *entry = hostDiagnostics[i];
    if( [entry[@"level"] intValue] == FUSE_DIAGNOSTIC_ERROR ) {
      [selectionErrors addObject:entry[@"message"]];
      [hostDiagnostics removeObjectAtIndex:i];
    } else {
      i++;
    }
  }
  NSArray *errors = selectionErrors;
  selectionErrors = nil;
  if( terminalFallback ) {
    NSString *reason = errors.count ? [errors componentsJoinedByString:@"\n"] : terminalFallback;
    machineFailure = [[reason stringByAppendingString:@"\n\nFuse can’t continue and will quit."] copy];
  }
  return errors;
}

-(NSDictionary *) finishSettings:(worker_settings_outcome)outcome edits:(NSDictionary *)edits
{
  NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithObject:@(outcome.result)
                                                                  forKey:@"result"];
  NSArray *errors = [self finishMachineErrors:outcome.result == FUSE_HOST_OPERATION_FAILED ?
                     @"The emulator could not apply the new settings." : nil];
  if( outcome.result == FUSE_HOST_OPERATION_NEEDS_RESET ) {
    pendingEdits = [edits copy];
    reply[@"generation"] = @(pendingSettings.generation);
  } else if( !machineFailure && outcome.actual ) {
    /* An accepted explicit edit supersedes a temporary launch override. */
    for( NSString *key in edits ) [temporaryLaunchKeys removeObject:key];
    apply_adapter_edits( edits );
    cocoa_merge_adapter_values( outcome.actual, edits );
    reply[@"values"] = cocoa_host_preference_values( outcome.actual );
    fuse_host_free_settings( outcome.actual );
    [self refreshStoppedDebugger];
  }
  if( errors.count ) reply[@"message"] = [errors componentsJoinedByString:@"\n"];
  else if( outcome.rzx_stop_failed ) reply[@"message"] = @"Could not stop the RZX session.";
  return reply;
}

-(bycopy NSDictionary *) submitSettings:(bycopy NSDictionary *)edits
{
  settings_info *edited;
  if( !isPaused || machineFailure || decisionPending || pendingSettings.candidate || !edits ) return nil;
  if( fuse_host_copy_settings( &edited ) != FUSE_HOST_OPERATION_OK ) return nil;
  if( cocoa_merge_host_values( edited, edits ) ) {
    fuse_host_free_settings( edited );
    return @{ @"result": @(FUSE_HOST_OPERATION_INVALID_ARGUMENT) };
  }
  if( ( edited->recreated_spectrum != settings_current.recreated_spectrum ||
        edited->keyboard_arrows_shifted != settings_current.keyboard_arrows_shifted ) &&
      ![self releaseKeyboardForModeChange] ) {
    fuse_host_free_settings( edited );
    return @{ @"result": @(FUSE_HOST_OPERATION_BUSY) };
  }
  begin_settings_errors( hostDiagnostics );
  worker_settings_outcome outcome = worker_settings_submit( &pendingSettings, &settings_current, edited );
  fuse_host_free_settings( edited );
  /* Machine selection is explicit. For peripheral resets use the proposed
     Confirm Actions value, including edits made in this presentation. */
  if( outcome.result == FUSE_HOST_OPERATION_NEEDS_RESET &&
      ( pendingSettings.question == WORKER_SETTINGS_SELECT_MACHINE ||
        !pendingSettings.candidate->confirm_actions ) )
    outcome = worker_settings_reply( &pendingSettings, pendingSettings.generation,
                                     1, decisionPending, stop_rzx_before_reset );
  return [self finishSettings:outcome edits:edits];
}

-(bycopy NSDictionary *) answerSettings:(unsigned long)generation approve:(BOOL)approve
{
  if( !isPaused || machineFailure || !pendingEdits || pendingSettings.generation != generation )
    return @{ @"result": @(FUSE_HOST_OPERATION_STALE) };
  NSDictionary *edits = [pendingEdits autorelease];
  pendingEdits = nil;
  begin_settings_errors( hostDiagnostics );
  worker_settings_outcome outcome = worker_settings_reply( &pendingSettings, generation,
                                                          approve, decisionPending,
                                                          stop_rzx_before_reset );
  return [self finishSettings:outcome edits:edits];
}

-(int) resetMachineHard:(BOOL)hard
{
  if( ![self canPerformPausedOperation] ) return FUSE_HOST_OPERATION_BUSY;
  if( stop_rzx_before_reset() ) return FUSE_HOST_OPERATION_CANCELLED;
  begin_settings_errors( hostDiagnostics );
  fuse_host_operation_result result = fuse_host_reset( hard ? FUSE_HOST_RESET_HARD : FUSE_HOST_RESET_SOFT );
  if( result == FUSE_HOST_OPERATION_FAILED ) {
    [self finishMachineErrors:@"The emulator could not reset the machine."];
  } else {
    /* Leave non-terminal host diagnostics for the normal delivery path. */
    selectionErrors = nil;
    if( result == FUSE_HOST_OPERATION_OK ) [self refreshStoppedDebugger];
  }
  return result;
}

-(void) nmi
{
  if( [self canPerformPausedOperation] ) fuse_host_nmi();
}

/* Quit owns its entire chain. A cancelled later question does not undo
   earlier ejects, but it must discard the pre-quit preference snapshot. */
-(BOOL) finishQuitStep:(fuse_host_operation_result)result request:(fuse_quit_request)request
{
  if( result == FUSE_HOST_OPERATION_NEEDS_DECISION ) {
    decisionPending = YES;
    pendingQuitID = request.id;
    pendingMicrodriveSlot = -1;
    if( request.media == FUSE_QUIT_MICRODRIVE && !request.has_save_target &&
        microdriveTargets[request.slot] ) {
      pendingMicrodriveSlot = request.slot;
      request.has_save_target = 1;
    }
    [self stopEmulationTimer];
    BOOL confirm = settings_current.confirm_actions;
    dispatch_async( dispatch_get_main_queue(), ^{
      EmulationSessionController *session = [EmulationSessionController instance];
      if( [session isStopping] ) return;
      NSString *path = nil;
      fuse_media_decision_choice choice = FUSE_MEDIA_DECISION_DISCARD;
      if( confirm ) {
        [session releaseMouse];
        choice = cocoa_choose_quit_save( request, &path );
      }
      [session submitMediaDecision:^BOOL{
        return [self answerQuit:request.id choice:choice path:path];
      }];
    } );
    return NO;
  }

  pendingQuitID = 0;
  BOOL committed = result == FUSE_HOST_OPERATION_READY_TO_SHUT_DOWN;
  if( committed ) {
    [exitPreferences release];
    exitPreferences = quitPreferences;
  } else {
    [quitPreferences release];
    cocoa_invalidate_media_menus();
    tapeDirty = YES;
  }
  quitPreferences = nil;
  dispatch_async( dispatch_get_main_queue(), ^{
    [[EmulationSessionController instance] completeCloseCheck:committed];
  } );
  return YES;
}

-(BOOL) answerQuit:(uint64_t)identifier choice:(fuse_media_decision_choice)choice path:(NSString *)path
{
  if( !decisionPending || !identifier || pendingQuitID != identifier || fuse_exiting || machineFailure )
    return NO;
  fuse_quit_request next;
  NSString *target = path;
  if( pendingMicrodriveSlot >= 0 && !target && choice == FUSE_MEDIA_DECISION_SAVE )
    target = microdriveTargets[pendingMicrodriveSlot];
  fuse_host_operation_result result = fuse_host_answer_quit( identifier, choice,
                                                            target.fileSystemRepresentation, &next );
  if( pendingMicrodriveSlot >= 0 && ( result == FUSE_HOST_OPERATION_NEEDS_DECISION ||
                                      result == FUSE_HOST_OPERATION_READY_TO_SHUT_DOWN ) )
    [self forgetMicrodriveTarget:pendingMicrodriveSlot];
  if( result == FUSE_HOST_OPERATION_BUSY || result == FUSE_HOST_OPERATION_INVALID_ARGUMENT ) return NO;
  if( path && choice == FUSE_MEDIA_DECISION_SAVE &&
      ( result == FUSE_HOST_OPERATION_NEEDS_DECISION || result == FUSE_HOST_OPERATION_READY_TO_SHUT_DOWN ) )
    publish_media_recent( path );
  return [self finishQuitStep:result request:next];
}

-(void) checkMediaChangedForClose
{
  if( pendingQuitID || fuse_exiting || machineFailure ) return;
  if( decisionPending || pendingSettings.candidate ) {
    dispatch_async( dispatch_get_main_queue(), ^{
      [[EmulationSessionController instance] completeCloseCheck:NO];
    } );
    return;
  }
  /* Host readback is refused both during a quit question and after the
     final answer. Keep this copy provisional until READY_TO_SHUT_DOWN. */
  quitPreferences = [[self exitPreferenceSnapshot] retain];
  fuse_quit_request request;
  fuse_host_operation_result result = fuse_host_request_quit( &request );
  [self finishQuitStep:result request:request];
}

-(void) changeDisk:(int)slot filename:(const char *)filename eject:(BOOL)eject
{
  if( ![self canPerformPausedOperation] ) return;
  fuse_disk_drive_info *info;
  if( !copy_native_drive( slot, &info ) || !info ) return;
  fuse_disk_controller controller = info->controller;
  BOOL named = info->filename != NULL;
  fuse_disk_drive_info_free( info );
  fuse_open_request request = { .question = FUSE_OPEN_SAVE_FLOPPY };
  fuse_host_operation_result result;
  if( filename ) {
    result = fuse_host_insert_disk_file( controller, slot, filename, &request );
  } else {
    /* New and Eject return only an ID. Copy the outgoing target first. */
    request.detail.floppy.controller = controller;
    request.detail.floppy.slot = slot;
    request.detail.floppy.has_save_target = named;
    result = eject ? fuse_host_eject_disk( controller, slot, &request.id ) :
                     fuse_host_new_disk( controller, slot, &request.id );
  }
  [self beginMediaChange:result request:request incoming:filename closing:eject];
}

-(void) diskInsertNew:(int)which
{
  [self changeDisk:which filename:NULL eject:NO];
}

-(void) diskInsert:(const char *)filename inDrive:(int)which
{
  if( filename ) [self changeDisk:which filename:filename eject:NO];
}

-(void) diskEject:(int)which
{
  [self changeDisk:which filename:NULL eject:YES];
}

-(int) diskWrite:(int)which saveAs:(bool)saveas
{
  fuse_disk_drive_info *info;
  if( ![self canPerformPausedOperation] || !copy_native_drive( which, &info ) || !info ) return 1;
  fuse_disk_controller controller = info->controller;
  int error = 1;
  if( info->loaded ) {
    NSString *path = info->filename ? @(info->filename) : nil;
    if( saveas || !info->filename ) {
      NSString *title = [NSString stringWithFormat:@"Write %s As", info->name];
      path = [proxy_session chooseDiskPath:title types:cocoa_disk_save_types( controller )];
    }
    if( path && [self canPerformPausedOperation] &&
        fuse_host_save_disk_file( controller, which, path.fileSystemRepresentation ) == FUSE_HOST_OPERATION_OK ) {
      [proxy_session diskSaved:path];
      error = 0;
    }
  }
  fuse_disk_drive_info_free( info );
  return error;
}

-(void) diskFlip:(int)which side:(int)flip
{
  fuse_disk_drive_info *info;
  if( [self canPerformPausedOperation] && copy_native_drive( which, &info ) && info ) {
    fuse_host_set_disk_flipped( info->controller, which, flip );
    fuse_disk_drive_info_free( info );
  }
  cocoa_invalidate_media_menus();
}

-(void) diskWriteProtect:(int)which protect:(int)write
{
  fuse_disk_drive_info *info;
  if( [self canPerformPausedOperation] && copy_native_drive( which, &info ) && info ) {
    fuse_host_set_disk_write_protected( info->controller, which, write );
    fuse_disk_drive_info_free( info );
  }
  cocoa_invalidate_media_menus();
}

-(int) snapshotWrite:(const char *)filename
{
  return ![self canPerformPausedOperation] || fuse_host_save_snapshot_file( filename ) != FUSE_HOST_OPERATION_OK;
}

/* Identify the screenshot file type for filename, defaulting to .scr format.
   Returns YES and sets *type on success, or returns NO on error. */
-(BOOL) screenshotTypeForFilename:(const char *)filename
                             type:(libspectrum_id_t *)type
{
  libspectrum_class_t class;

  if( libspectrum_identify_file_with_class( type, &class, filename, NULL,
                                            0 ) )
    return NO;

  if( class != LIBSPECTRUM_CLASS_SCREENSHOT ||
      *type == LIBSPECTRUM_ID_UNKNOWN )
    *type = LIBSPECTRUM_ID_SCREEN_SCR;

  return YES;
}

-(int) screenshotScrRead:(const char *)filename
{
  libspectrum_id_t type;
  if( ![self canPerformPausedOperation] || ![self screenshotTypeForFilename:filename type:&type] ) return 1;
  fuse_screenshot_format format = type == LIBSPECTRUM_ID_SCREEN_SCR ? FUSE_SCREENSHOT_SCR : FUSE_SCREENSHOT_MLT;
  if( fuse_host_load_screenshot( format, filename ) != FUSE_HOST_OPERATION_OK ) return 1;
  display_refresh_all();
  return 0;
}

-(int) screenshotScrWrite:(const char *)filename
{
  libspectrum_id_t type;

  if( ![self canPerformPausedOperation] || ![self screenshotTypeForFilename:filename type:&type] ) return 1;
  fuse_screenshot_format format = type == LIBSPECTRUM_ID_SCREEN_SCR ? FUSE_SCREENSHOT_SCR : FUSE_SCREENSHOT_MLT;
  return fuse_host_save_screenshot( format, filename, NULL ) != FUSE_HOST_OPERATION_OK;
}

-(bycopy NSDictionary *) screenshotPixels
{
  if( ![self canPerformPausedOperation] || !machine_current ) return nil;
  NSUInteger width = machine_current->timex ? DISPLAY_SCREEN_WIDTH : DISPLAY_SCREEN_WIDTH / 2;
  NSUInteger height = machine_current->timex ? DISPLAY_SCREEN_HEIGHT * 2 : DISPLAY_SCREEN_HEIGHT;
  NSMutableData *rgb = [NSMutableData dataWithLength:width * height * 3];
  if( get_rgb24_data( rgb.mutableBytes, width * 3, height, width, 0, 0 ) ) return nil;
  return @{ @"width": @(width), @"height": @(height), @"rgb": [NSData dataWithData:rgb] };
}

-(bycopy NSNumber *) performLoggingCommand:(LoggingCommand)command path:(bycopy NSString *)path
{
  fuse_host_operation_result result;
  NSUInteger first = hostDiagnostics.count;
  int active;
  if( fuse_exiting || machineFailure || decisionPending || pendingSettings.candidate ) return nil;

  switch( command ) {
  case LoggingStartProfile:
    result = fuse_host_start_profile();
    break;
  case LoggingFinishProfile:
    result = fuse_host_finish_profile( path.fileSystemRepresentation );
    break;
  case LoggingStartPSG:
    result = fuse_host_start_psg_logging( path.fileSystemRepresentation );
    if( result == FUSE_HOST_OPERATION_OK ) display_refresh_all();
    break;
  case LoggingStopPSG:
    result = fuse_host_stop_psg_logging();
    break;
  default:
    return nil;
  }

  /* A failed open keeps profiling active; a later write error ends it.
     The latter can be silent. Report it once, without retrying the write. */
  if( result == FUSE_HOST_OPERATION_MEDIA_ERROR && hostDiagnostics.count == first )
    cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_ERROR,
      command == LoggingFinishProfile ? "Could not save the profile data." :
                                        "Could not start AY sound recording." );

  if( result != FUSE_HOST_OPERATION_OK && result != FUSE_HOST_OPERATION_MEDIA_ERROR &&
      result != FUSE_HOST_OPERATION_BUSY && result != FUSE_HOST_OPERATION_INVALID_ARGUMENT )
    return nil;
  result = command == LoggingStartProfile || command == LoggingFinishProfile ?
    fuse_host_copy_profile_state( &active ) : fuse_host_copy_psg_logging( &active );
  return result == FUSE_HOST_OPERATION_OK ? @(active != 0) : nil;
}

-(void) settingsResetDefaults
{
  settings_defaults( &settings_current );
}

-(void) publishMachineControlsIfNeeded
{
  int snap, red;
  if( fuse_exiting || machineFailure || decisionPending || pendingSettings.candidate ) return;
  if( fuse_host_machine_button_available( FUSE_MACHINE_BUTTON_DIDAKTIK_SNAP, &snap ) != FUSE_HOST_OPERATION_OK ||
      fuse_host_machine_button_available( FUSE_MACHINE_BUTTON_MULTIFACE_RED, &red ) != FUSE_HOST_OPERATION_OK ) return;

  MachineControls controls = MachineControlsReady;
  if( snap ) controls |= MachineDidaktikSnap;
  if( red ) controls |= MachineMultifaceRed;
  if( cocoa_adapter.joy_keyboard ) controls |= MachineKeyboardJoystick;
  if( settings_current.recreated_spectrum ) controls |= MachineRecreatedKeyboard;
  if( settings_current.keyboard_arrows_shifted ) controls |= MachineShiftedArrows;
  if( controls == publishedMachineControls ) return;
  publishedMachineControls = controls;
  dispatch_async( dispatch_get_main_queue(), ^{
    [[FuseController singleton] updateMachineControls:controls];
  });
}

-(bycopy NSDictionary *) toggleKeyboardOption:(bycopy NSString *)key
{
  if( ![self canPerformPausedOperation] ) return nil;
  if( [key isEqual:@"keyboard"] ) {
    /* The keyboard joystick gate is a Cocoa extension, not a runtime field. */
    if( ![self releaseKeyboardForModeChange] ) return nil;
    cocoa_set_keyboard_joystick( !cocoa_adapter.joy_keyboard );
    return @{ @"result": @(FUSE_HOST_OPERATION_OK),
              @"values": @{ key: @(cocoa_adapter.joy_keyboard) } };
  }
  BOOL current;
  if( [key isEqual:@"recreatedspectrum"] ) current = settings_current.recreated_spectrum;
  else if( [key isEqual:@"keyboardarrowsshifted"] ) current = settings_current.keyboard_arrows_shifted;
  else return nil;
  return [self submitSettings:@{ key: @(!current) }];
}

-(void) rzxStartPlayback:(const char *)filename movie:(BOOL)movie
{
  if( ![self canPerformPausedOperation] ) return;
  RecordingState state = [self recordingState];
  if( !state || ( state & RecordingRZXActive ) || ( movie && ( state & RecordingMovieActive ) ) ) return;
  fuse_open_request request;
  fuse_host_operation_result result = fuse_host_play_rzx( filename, &request );
  replayToMovie = movie;
  [self beginMediaChange:result request:request incoming:movie ? NULL : filename closing:NO];
}

/* The combined host operation requires a preauthorized FMF path. Cocoa
   chooses it *after* replay questions, before allowing the first frame. */
-(BOOL) finishReplayIfNeeded:(fuse_host_operation_result)result
{
  if( !replayToMovie ) return YES;
  replayToMovie = NO;
  if( result != FUSE_HOST_OPERATION_OK || !rzx_playback ) return YES;
  decisionPending = YES;
  [self stopEmulationTimer];
  NSObject *token = movieChooser = [NSObject new];
  dispatch_async( dispatch_get_main_queue(), ^{
    EmulationSessionController *session = [EmulationSessionController instance];
    if( [session isStopping] ) return;
    [session releaseMouse];
    NSString *target = [[FuseController singleton] chooseReplayMovie];
    [session submitMediaDecision:^BOOL{
      if( !decisionPending || movieChooser != token ) return NO;
      [movieChooser release];
      movieChooser = nil;
      if( !rzx_playback ) return YES;
      NSUInteger first = hostDiagnostics.count;
      fuse_host_operation_result status = target ? fuse_host_start_movie( target.fileSystemRepresentation ) :
                                                  fuse_host_stop_rzx();
      if( status != FUSE_HOST_OPERATION_OK && first == hostDiagnostics.count )
        cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_ERROR,
          target ? "Could not start movie recording." : "Could not stop replay." );
      return YES;
    }];
  } );
  return NO;
}

-(RecordingState) recordingState
{
  fuse_movie_state movie;
  if( fuse_exiting || machineFailure || decisionPending || pendingSettings.candidate ||
      fuse_host_copy_movie_state( &movie ) != FUSE_HOST_OPERATION_OK ) return 0;

  /* 1.10.2 has no RZX equivalent of copy_movie_state. */
  RecordingState state = RecordingReady;
  if( rzx_playback ) state |= RecordingRZXPlayback;
  if( rzx_recording ) {
    state |= RecordingRZXWriting;
    if( rzx_competition_mode ) state |= RecordingCompetition;
  }
  if( movie != FUSE_MOVIE_IDLE ) state |= RecordingMovieActive;
  if( movie == FUSE_MOVIE_PAUSED ) state |= RecordingMoviePaused;
  return state;
}

-(void) publishRecordingStateIfNeeded
{
  RecordingState state = [self recordingState];
  if( !state || state == publishedRecordingState ) return;
  publishedRecordingState = state;
  dispatch_async( dispatch_get_main_queue(), ^{
    [[FuseController singleton] updateRecordingMenus:state];
  });
}

/* Read back after failure too: a failed write may have ended recording. */
-(int) performRecordingOperation:(fuse_host_operation_result (^)(void))operation
                         failure:(const char *)message
{
  if( ![self recordingState] ) return 1;
  NSUInteger first = hostDiagnostics.count;
  fuse_host_operation_result result = operation();
  if( result == FUSE_HOST_OPERATION_MEDIA_ERROR && message && hostDiagnostics.count == first )
    cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_ERROR, message );
  [self publishRecordingStateIfNeeded];
  return result != FUSE_HOST_OPERATION_OK;
}

-(void) rzxInsertSnap
{
  RecordingState state = [self recordingState];
  if( !( state & RecordingRZXWriting ) || ( state & RecordingCompetition ) ) return;
  rollbackGeneration++;
  [self performRecordingOperation:^{ return fuse_host_insert_rzx_snapshot(); }
                         failure:"Could not insert a snapshot into the recording."];
}

/* Only snapshot blocks have rollback ordinals. The legacy list also
   appended elapsed recording length, which is not a restore point. */
-(NSArray *) rollbackFrames
{
  size_t *frames = NULL, count = 0;
  if( ![self canPerformPausedOperation] ||
      fuse_host_copy_rzx_rollback_points( &frames, &count ) != FUSE_HOST_OPERATION_OK ) return nil;
  NSMutableArray *values = [NSMutableArray arrayWithCapacity:count];
  for( size_t i = 0; i < count; i++ ) [values addObject:@(frames[i])];
  libspectrum_free( frames );
  return [NSArray arrayWithArray:values];
}

-(bycopy NSDictionary *) rollbackSnapshot
{
  NSArray *frames = [self rollbackFrames];
  if( !frames ) return nil;
  return @{ @"generation": @(++rollbackGeneration), @"frames": frames };
}

-(BOOL) performRollback:(NSInteger)point
{
  fuse_open_request request;
  NSUInteger first = hostDiagnostics.count;
  fuse_host_operation_result result = point < 0 ? fuse_host_rollback_rzx( &request ) :
    fuse_host_rollback_rzx_to( (size_t)point, &request );
  if( result == FUSE_HOST_OPERATION_MEDIA_ERROR && first == hostDiagnostics.count )
    cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_ERROR, "Could not restore the recording bookmark." );
  rollbackPending = result == FUSE_HOST_OPERATION_NEEDS_DECISION;
  [self beginMediaChange:result request:request incoming:NULL closing:NO];
  if( !rollbackPending ) [self refreshStoppedDebugger];
  return result == FUSE_HOST_OPERATION_OK || rollbackPending;
}

-(BOOL) rollbackTo:(NSInteger)point snapshot:(bycopy NSDictionary *)snapshot
{
  /* A selection (including Cancel) consumes exactly one presentation.
     A fresh list alone cannot distinguish two recordings with equal times. */
  uint64_t generation = [snapshot[@"generation"] unsignedLongLongValue];
  if( !generation || generation != rollbackGeneration ) return NO;
  rollbackGeneration++;
  if( point < 0 ) return NO;
  NSArray *current = [self rollbackFrames];
  if( (NSUInteger)point >= current.count || ![current isEqual:snapshot[@"frames"]] ) return NO;
  return [self performRollback:point];
}

-(void) rzxRollback
{
  RecordingState state = [self recordingState];
  if( !( state & RecordingRZXWriting ) || ( state & RecordingCompetition ) ) return;
  [self pause];
  rollbackGeneration++;
  if( [self canPerformPausedOperation] ) [self performRollback:-1];
  [self unpause];
}

-(int) rzxStartRecording:(const char *)filename embedSnapshot:(int)flag
{
  rollbackGeneration++;
  return [self performRecordingOperation:^{ return fuse_host_start_rzx_recording( filename, flag ); }
                                 failure:"Could not start RZX recording."];
}

-(void) rzxStop
{
  rollbackGeneration++;
  [self performRecordingOperation:^{ return fuse_host_stop_rzx(); }
                         failure:"Could not stop the RZX session."];
}

-(void) rzxRecord:(const char *)filename fromSnapshot:(const char *)snapshot
{
  if( ![self canPerformPausedOperation] ) return;
  fuse_open_request request;
  rollbackGeneration++;
  fuse_host_operation_result result = fuse_host_record_rzx_from_snapshot(
    snapshot, filename, settings_current.embed_snapshot, &request );
  [self beginMediaChange:result request:request incoming:NULL closing:NO];
}

-(void) rzxContinueRecording:(const char *)filename
{
  if( ![self canPerformPausedOperation] ) return;
  NSUInteger first = hostDiagnostics.count;
  fuse_open_request request;
  rollbackGeneration++;
  fuse_host_operation_result result = fuse_host_continue_rzx_recording( filename, &request );
  if( result == FUSE_HOST_OPERATION_MEDIA_ERROR && first == hostDiagnostics.count )
    cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_WARNING, "RZX file cannot be continued" );
  [self beginMediaChange:result request:request incoming:NULL closing:NO];
}

-(int) rzxFinaliseRecording:(const char *)filename
{
  /* The native Finalise action reports the result itself. */
  return [self performRecordingOperation:^{ return fuse_host_finalise_rzx( filename ); }
                                 failure:NULL];
}

-(void) changeMicrodrive:(int)slot filename:(const char *)filename eject:(BOOL)eject
{
  if( ![self canPerformPausedOperation] ) return;
  fuse_microdrive_info *info = NULL;
  if( fuse_host_copy_microdrive_info( slot, &info ) != FUSE_HOST_OPERATION_OK ) return;
  if( microdriveTargets[slot] && ( !info->inserted || info->filename ) )
    [self forgetMicrodriveTarget:slot];
  BOOL named = info->filename != NULL || microdriveTargets[slot] != nil;
  fuse_microdrive_info_free( info );
  fuse_media_decision_id identifier = 0;
  fuse_host_operation_result result = filename ? fuse_host_insert_microdrive( slot, filename, &identifier ) :
    eject ? fuse_host_eject_microdrive( slot, &identifier ) : fuse_host_new_microdrive( slot, &identifier );
  cocoa_invalidate_media_menus();
  if( result == FUSE_HOST_OPERATION_OK ) {
    [self forgetMicrodriveTarget:slot];
    if( filename ) publish_media_recent( @(filename) );
  }
  if( result != FUSE_HOST_OPERATION_NEEDS_DECISION ) return;
  pendingMicrodriveSlot = slot;
  pendingMediaPath = filename ? [@(filename) copy] : nil;
  pendingMediaID = identifier;
  pendingMediaQuestion = RuntimeMicrodriveSave;
  decisionPending = YES;
  [self stopEmulationTimer];
  BOOL confirm = settings_current.confirm_actions;
  dispatch_async( dispatch_get_main_queue(), ^{
    EmulationSessionController *session = [EmulationSessionController instance];
    if( [session isStopping] ) return;
    NSString *path = nil;
    fuse_media_decision_choice choice = FUSE_MEDIA_DECISION_DISCARD;
    if( confirm ) {
      [session releaseMouse];
      NSString *message = [NSString stringWithFormat:@"Save changes to Microdrive %d?", slot + 1];
      NSString *title = [NSString stringWithFormat:@"Write Microdrive Cartridge %d As", slot + 1];
      choice = cocoa_choose_media_save( message, eject, title, named ? nil : @[ @"mdr" ], &path );
    }
    NSString *target = path ? [NSString stringWithString:path] : nil;
    [session submitMediaDecision:^BOOL{
      return [self answerMedia:identifier question:RuntimeMicrodriveSave choice:choice path:target merge:NO];
    }];
  });
}

-(void) if1MdrNew:(int)drive
{
  [self changeMicrodrive:drive filename:NULL eject:NO];
}

-(void) if1MdrInsert:(const char *)filename inDrive:(int)drive
{
  if( filename ) [self changeMicrodrive:drive filename:filename eject:NO];
}

-(void) if1MdrCartEject:(int)drive
{
  [self changeMicrodrive:drive filename:NULL eject:YES];
}

-(void) if1MdrCartSave:(int)drive saveAs:(bool)saveas
{
  fuse_microdrive_info *info = NULL;
  if( ![self canPerformPausedOperation] ||
      fuse_host_copy_microdrive_info( drive, &info ) != FUSE_HOST_OPERATION_OK ) return;
  if( info->available && info->inserted ) {
    NSString *fallback = info->filename ? nil : microdriveTargets[drive];
    if( !saveas && ( info->filename || fallback ) ) {
      fuse_host_save_microdrive( drive, fallback.fileSystemRepresentation );
    } else {
      uint64_t generation = microdriveGeneration[drive];
      NSString *title = [NSString stringWithFormat:@"Write Microdrive Cartridge %i As", drive + 1];
      NSString *path = [proxy_session chooseDiskPath:title types:@[ @"mdr" ]];
      if( path && [self canPerformPausedOperation] && generation == microdriveGeneration[drive] &&
          fuse_host_save_microdrive( drive, path.fileSystemRepresentation ) == FUSE_HOST_OPERATION_OK ) {
        [self forgetMicrodriveTarget:drive];
        fuse_microdrive_info *saved = NULL;
        if( fuse_host_copy_microdrive_info( drive, &saved ) == FUSE_HOST_OPERATION_OK ) {
          if( saved->inserted && !saved->filename ) microdriveTargets[drive] = [path copy];
          fuse_microdrive_info_free( saved );
        }
        [proxy_session diskSaved:path];
      }
    }
  }
  fuse_microdrive_info_free( info );
}

-(void) if1MdrWriteProtect:(int)w inDrive:(int)drive
{
  if( [self canPerformPausedOperation] ) fuse_host_set_microdrive_write_protected( drive, w );
}

-(int) changeCartridge:(fuse_cartridge_slot)slot filename:(const char *)filename
{
  if( ![self canPerformPausedOperation] ) return FUSE_HOST_OPERATION_BUSY;
  fuse_cartridge_info *info = NULL;
  fuse_host_operation_result result = fuse_host_copy_cartridge_info( slot, &info );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  BOOL allowed = info->available && ( filename || info->loaded );
  fuse_cartridge_info_free( info );
  if( !allowed || stop_rzx_before_reset() ) return FUSE_HOST_OPERATION_CANCELLED;
  begin_settings_errors( hostDiagnostics );
  result = filename ? fuse_host_insert_cartridge( slot, filename ) : fuse_host_eject_cartridge( slot );
  if( result == FUSE_HOST_OPERATION_FAILED )
    [self finishMachineErrors:@"The emulator could not reset after changing the cartridge."];
  else
    selectionErrors = nil;
  return result;
}

-(int) if2Insert:(const char *)filename
{
  return [self changeCartridge:FUSE_CARTRIDGE_INTERFACE2 filename:filename];
}

-(int) if2Eject
{
  return [self changeCartridge:FUSE_CARTRIDGE_INTERFACE2 filename:NULL];
}

-(int) dckInsert:(const char *)filename
{
  return [self changeCartridge:FUSE_CARTRIDGE_TIMEX_DOCK filename:filename];
}

-(int) dckEject
{
  return [self changeCartridge:FUSE_CARTRIDGE_TIMEX_DOCK filename:NULL];
}

-(void) startEmulationTimer
{
  if( timer == nil && !isPaused && !decisionPending && !fuse_exiting && !workerDebugger.stopped ) {
    timer = [[NSTimer scheduledTimerWithTimeInterval: timerInterval
                      target:self selector:@selector(updateEmulation:)
                      userInfo:self repeats:true] retain];
  }
}

-(void) stopEmulationTimer
{
  if( timer != nil ) {
    [timer invalidate];
    [timer release];
    timer = nil;
  }
}

- (void)publishMouseEnabledIfNeeded
{
  if( machineFailure || decisionPending || !ui_mouse_present ) return;
  BOOL enabled = !!settings_current.kempston_mouse;
  if( enabled == publishedMouseEnabled ) return;
  publishedMouseEnabled = enabled;
  dispatch_async( dispatch_get_main_queue(), ^{
    [[EmulationSessionController instance] setMouseEnabled:enabled];
  });
}

-(oneway void) mouseMotionX:(int)dx y:(int)dy
{
  [self submitInput:^fuse_host_operation_result(Emulator *worker) {
    return fuse_host_mouse_motion( dx, dy );
  }];
}

-(oneway void) mouseRight:(BOOL)right pressed:(BOOL)pressed
{
  [self submitInput:^fuse_host_operation_result(Emulator *worker) {
    return fuse_host_mouse_event( right ? FUSE_HOST_MOUSE_RIGHT : FUSE_HOST_MOUSE_LEFT, pressed );
  }];
}

-(oneway void) releaseMouseButtons
{
  [self submitInput:^fuse_host_operation_result(Emulator *worker) {
    fuse_host_operation_result result = fuse_host_mouse_event( FUSE_HOST_MOUSE_LEFT, 0 );
    if( result != FUSE_HOST_OPERATION_OK ) return result;
    return fuse_host_mouse_event( FUSE_HOST_MOUSE_RIGHT, 0 );
  }];
}

-(GHashTable*) initKeySymsHash:(keysyms_map_t *)keysyms_map
{
  keysyms_map_t *ptr3;
  GHashTable* keysyms_hash = g_hash_table_new( g_int_hash, g_int_equal );

  for( ptr3 = keysyms_map; ptr3->ui; ptr3++ )
    g_hash_table_insert( keysyms_hash, &( ptr3->ui ), &( ptr3->fuse ) );

  return keysyms_hash;
}

-(void) initKeyboard
{
  heldKeys = [[NSMutableDictionary alloc] init];
  pendingInput = [[NSMutableArray alloc] init];
  unicode_keysyms_hash = [self initKeySymsHash:unicode_keysyms_map];
  recreated_keysyms_hash = [self initKeySymsHash:recreated_keysyms_map];
}

- (void)submitKeyboard:(WorkerInputAction)action
{
  /* Let the keyboard change its own bits, then overlay the held gamepad
     levels again. Never replay a key packet to reconstruct a shared bit. */
  [self submitInput:^fuse_host_operation_result(Emulator *worker) {
    fuse_host_operation_result result = fuse_engine_check_operation();
    if( result != FUSE_HOST_OPERATION_OK ) return result;
    result = cocoa_joystick_suspend();
    if( result != FUSE_HOST_OPERATION_OK ) return result;
    /* The release has no separate keyboard enable bit. Scope the gate to
       keyboard dispatch, preserving the configured output for snapshots. */
    if( cocoa_adapter.joy_keyboard ) {
      result = action( worker );
    } else {
      int output = settings_current.joystick_keyboard_output;
      settings_current.joystick_keyboard_output = JOYSTICK_TYPE_NONE;
      result = action( worker );
      settings_current.joystick_keyboard_output = output;
    }
    cocoa_joystick_resume();
    return result;
  }];
}

/* Nested connection callbacks can run while the core is busy. Keep the
   scalar packets in order until the outer worker loop resumes. */
- (void)drainInput
{
  while( pendingInput.count && !decisionPending && !fuse_exiting && !machineFailure ) {
    WorkerInputAction action = pendingInput.firstObject;
    if( action( self ) == FUSE_HOST_OPERATION_BUSY ) return;
    [pendingInput removeObjectAtIndex:0];
  }
}

- (void)submitInput:(WorkerInputAction)action
{
  if( fuse_exiting || machineFailure ) return;
  if( !pendingInput.count && !decisionPending && action( self ) != FUSE_HOST_OPERATION_BUSY ) return;
  [pendingInput addObject:[[action copy] autorelease]];
}

static fuse_host_operation_result
change_modifier( input_key key, BOOL *state, BOOL pressed )
{
  if( *state == pressed ) return FUSE_HOST_OPERATION_OK;
  fuse_host_operation_result result = fuse_host_keyboard_event( key, pressed );
  if( result == FUSE_HOST_OPERATION_OK ) *state = pressed;
  return result;
}

- (fuse_host_operation_result)applyFlags:(NSUInteger)flags
{
  BOOL command = !!( flags & NSEventModifierFlagCommand );
  if( command && !commandDown ) {
    /* Shortcuts cancel keyboard input only, not gamepad or mouse buttons. */
    for( NSNumber *code in heldKeys.allKeys ) {
      fuse_host_operation_result result = [self applyKey:code.unsignedShortValue character:0 pressed:NO];
      if( result != FUSE_HOST_OPERATION_OK ) return result;
    }
    /* Recreated key-up packets arrive as separate key-downs. There is no
       keyboard-only host cancellation in 1.10.2; clear the decoded matrix
       without cancelling the mouse and joystick interfaces on Command. */
    if( settings_current.recreated_spectrum ) {
      fuse_host_operation_result result = fuse_engine_check_operation();
      if( result != FUSE_HOST_OPERATION_OK ) return result;
      keyboard_release_all();
    }
  }
  if( command ) flags = 0;
  BOOL option = !!( flags & NSEventModifierFlagOption );
  BOOL control = !!( flags & NSEventModifierFlagControl );
  BOOL shift = !!( flags & NSEventModifierFlagShift );
  BOOL releasedSymbol = ( optDown && !option ) || ( ctrlDown && !control );
  fuse_host_operation_result result = change_modifier( INPUT_KEY_Alt_L, &optDown, option );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  result = change_modifier( INPUT_KEY_Control_L, &ctrlDown, control );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  /* Both native modifiers normally map to Symbol Shift. Reassert the
     surviving source after the core has cleared the shared matrix bit. */
  if( releasedSymbol && ( option || control ) && !settings_current.recreated_spectrum ) {
    result = fuse_host_keyboard_event( option ? INPUT_KEY_Alt_L : INPUT_KEY_Control_L, 1 );
    if( result != FUSE_HOST_OPERATION_OK ) return result;
  }
  result = change_modifier( INPUT_KEY_Shift_L, &shiftDown, shift );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  commandDown = command;
  return FUSE_HOST_OPERATION_OK;
}

-(BOOL) releaseKeyboardForModeChange
{
  /* Pause has withdrawn pad mappings. Release the old keyboard translation
     as for a shortcut, without touching mouse buttons or synthetic typing. */
  if( pendingInput.count || fuse_engine_check_operation() != FUSE_HOST_OPERATION_OK ) return NO;
  BOOL wasCommand = commandDown;
  if( [self applyFlags:NSEventModifierFlagCommand] != FUSE_HOST_OPERATION_OK ) return NO;
  commandDown = wasCommand;
  reset_keystate();
  return YES;
}

-(oneway void) flagsChanged:(NSUInteger)flags
{
  [self submitKeyboard:^fuse_host_operation_result(Emulator *worker) {
    return [worker applyFlags:flags];
  }];
}

-(input_key) otherKeysymsRemap:(libspectrum_dword)ui_keysym inHash:(GHashTable*)hash
{
  const input_key *ptr;

  ptr = g_hash_table_lookup( hash, &ui_keysym );

  return ptr ? *ptr : INPUT_KEY_NONE;
}

// Things that will be implemented as multiple key presses in the emulation
// core
-(BOOL) isSpecial:(input_key)type
{
    switch( type ) {
    case INPUT_KEY_BackSpace:
    case INPUT_KEY_minus:
    case INPUT_KEY_underscore:
    case INPUT_KEY_equal:
    case INPUT_KEY_plus:
    case INPUT_KEY_semicolon:
    case INPUT_KEY_colon:
    case INPUT_KEY_apostrophe:
    case INPUT_KEY_quotedbl:
    case INPUT_KEY_numbersign:
    case INPUT_KEY_comma:
    case INPUT_KEY_less:
    case INPUT_KEY_period:
    case INPUT_KEY_greater:
    case INPUT_KEY_slash:
    case INPUT_KEY_question:
    case INPUT_KEY_exclam:
    case INPUT_KEY_at:
    case INPUT_KEY_dollar:
    case INPUT_KEY_percent:
    case INPUT_KEY_ampersand:
    case INPUT_KEY_parenleft:
    case INPUT_KEY_parenright:
    case INPUT_KEY_asciicircum:
    case INPUT_KEY_asterisk:
      return YES;
      break;
    default:
      return NO;
    }
}

- (fuse_host_operation_result)releasePhysicalInput
{
  fuse_host_operation_result result = fuse_host_release_all();
  if( result == FUSE_HOST_OPERATION_OK ) {
    cocoa_joystick_clear();
    [heldKeys removeAllObjects];
    reset_keystate();
    optDown = ctrlDown = shiftDown = commandDown = NO;
  }
  return result;
}

-(oneway void) keyboardFocusGained
{
  [self submitKeyboard:^fuse_host_operation_result(Emulator *worker) {
    worker->joystickFocused = YES;
    return FUSE_HOST_OPERATION_OK;
  }];
}

-(oneway void) keyboardReleaseAll
{
  joystickFocused = NO;
  /* Focus loss supersedes all undelivered physical input. */
  [pendingInput removeAllObjects];
  [self submitKeyboard:^fuse_host_operation_result(Emulator *worker) {
    return [worker releasePhysicalInput];
  }];
}

- (fuse_host_operation_result)applyKey:(unsigned short)code character:(unichar)character pressed:(BOOL)pressed
{
  NSNumber *physical = @(code);
  NSNumber *held = heldKeys[physical];
  if( commandDown || pressed == ( held != nil ) ) return FUSE_HOST_OPERATION_OK;

  /* Pair releases with the original translation, even if the layout changed
     or the release has no character. Recreated packets use keycode first. */
  input_key key = held.intValue;
  if( pressed ) {
    if( settings_current.recreated_spectrum )
      key = [self otherKeysymsRemap:code inHash:recreated_keysyms_hash];
    else if( !character ) return FUSE_HOST_OPERATION_OK;
    /* Zero is the Mac A key, but terminates the released Fuse table. */
    if( !key ) key = code ? keysyms_remap( code ) : INPUT_KEY_a;
    if( !key && character ) key = [self otherKeysymsRemap:character inHash:unicode_keysyms_hash];
    if( !key ) return FUSE_HOST_OPERATION_OK;
  }

  /* Main and keypad keys can map to the same logical key. */
  NSNumber *logical = @(key);
  if( !settings_current.recreated_spectrum ) {
    NSUInteger sources = [heldKeys allKeysForObject:logical].count;
    if( sources > ( pressed ? 0 : 1 ) ) {
      if( pressed ) heldKeys[physical] = logical;
      else [heldKeys removeObjectForKey:physical];
      return FUSE_HOST_OPERATION_OK;
    }
  }
  enum events event = [self isSpecial:key] ? ( pressed ? PRESS_SPECIAL : RELEASE_SPECIAL ) :
                                             ( pressed ? PRESS_NORMAL : RELEASE_NORMAL );
  fuse_host_operation_result result = process_keyevent( event, key );
  if( result == FUSE_HOST_OPERATION_OK ) {
    if( pressed ) heldKeys[physical] = logical;
    else [heldKeys removeObjectForKey:physical];
  }
  return result;
}

-(oneway void) keyChange:(unsigned short)keyCode character:(unichar)character
                   type:(input_event_type)type
{
  [self submitKeyboard:^fuse_host_operation_result(Emulator *worker) {
    return [worker applyKey:keyCode character:character pressed:type == INPUT_EVENT_KEYPRESS];
  }];
}

-(ui_confirm_save_t) confirmSave:(NSString*)theMessage
{
  return [proxy_session confirmSave:theMessage];
}

-(int) confirm:(NSString*)theMessage
{
  return [proxy_session confirm:theMessage];
}

-(int) tapeWrite
{
  /* Nested legacy save-on-eject: only the chooser crosses to AppKit. */
  fuse_emulation_pause();
  NSString *path = [proxy_session chooseDiskPath:@"Write Tape As" types:@[ @"tzx", @"tap", @"pzx", @"csw" ]];
  fuse_emulation_unpause();
  if( !path ) return 1;
  int error = tape_write( path.fileSystemRepresentation );
  if( !error ) [proxy_session diskSaved:path];
  tapeDirty = YES;
  return error;
}

-(int) if1MdrWrite:(int)which saveAs:(bool)saveas
{
  /* Save-on-eject is nested in the legacy operation. Never re-enter the
     worker from the panel or submit a second host operation here. */
  NSString *path = nil;
  if( saveas ) {
    NSString *title = [NSString stringWithFormat:@"Write Microdrive Cartridge %i As", which + 1];
    fuse_emulation_pause();
    path = [proxy_session chooseDiskPath:title types:@[ @"mdr" ]];
    fuse_emulation_unpause();
    if( !path ) return 1;
  }
  int error = if1_mdr_write( which, path.fileSystemRepresentation );
  if( !error && path ) [proxy_session diskSaved:path];
  return error;
}

-(ui_confirm_joystick_t) confirmJoystick:(libspectrum_joystick)type inputs:(int)theInputs
{
  return [proxy_session confirmJoystick:type inputs:theInputs];
}

-(void)movieStartRecording:(const char *)filename
{
  /* NSSavePanel must have authorized the exact target, not a path to
     which the movie writer will append another extension. */
  if( !filename || strlen( filename ) < 4 ||
      strcasecmp( filename + strlen( filename ) - 4, ".fmf" ) ) return;
  [self performRecordingOperation:^{ return fuse_host_start_movie( filename ); }
                         failure:"Could not start movie recording."];
}

-(void)movieTogglePause
{
  [self performRecordingOperation:^{ return fuse_host_toggle_movie_pause(); } failure:NULL];
}

-(void)movieStop
{
  [self performRecordingOperation:^{ return fuse_host_stop_movie(); } failure:NULL];
}

-(void) didaktik80Snap
{
  if( !fuse_exiting && !machineFailure && !decisionPending && !pendingSettings.candidate )
    fuse_host_press_machine_button( FUSE_MACHINE_BUTTON_DIDAKTIK_SNAP );
}

-(void) multifaceRedButton
{
  if( !fuse_exiting && !machineFailure && !decisionPending && !pendingSettings.candidate )
    fuse_host_press_machine_button( FUSE_MACHINE_BUTTON_MULTIFACE_RED );
}

@end

@implementation Emulator (HostStartup)

- (BOOL)completeStartupTurn:(fuse_host_operation_result)result
{
  struct cocoa_parked_startup *startup = parkedStartup;
  if( result == FUSE_HOST_OPERATION_NEEDS_DECISION && [self presentParkedStartup] )
    return NO;
  BOOL consumed = !startup->actions.pending;
  const char *screenPath = startup->actions.argument[COCOA_START_SCREEN];
  if( screenPath && startup->actions.cursor > COCOA_START_SCREEN ) {
    publish_media_recent( @(screenPath) );
#ifdef FUSE_COCOA_TRACE_STARTUP
    fprintf( stderr, "host-execution: loaded startup screen %s\n", screenPath );
#endif
  }
  parkedStartup = NULL;
  startup->completion( result );
  discard_parked_startup( startup );
  return consumed;
}

- (void)requestLaunchFiles
{
  /* The worker run loop was published on this queue before preparation.
     Return to it without waiting for AppKit to finish launching. */
  dispatch_async( dispatch_get_main_queue(), ^{
    EmulationSessionController *session = [EmulationSessionController instance];
    if( [session isStopping] ) return;
    [[FuseController singleton] whenHostLaunchReady:^( NSArray<NSString *> *files ) {
      [session submitMediaDecision:^BOOL{
        struct cocoa_parked_startup *startup = parkedStartup;
        if( !startup || startup->actions.active ) return NO;
        for( NSString *path in files ) {
          fuse_host_operation_result result = cocoa_stage_launch_file( &startup->actions,
                                                                       path.fileSystemRepresentation );
          if( result == FUSE_HOST_OPERATION_INVALID_ARGUMENT ) {
            NSString *message = [NSString stringWithFormat:@"Cannot open “%@” on this machine.", path.lastPathComponent];
            cocoa_copy_host_diagnostic( hostDiagnostics, FUSE_DIAGNOSTIC_ERROR, message.UTF8String );
            result = FUSE_HOST_OPERATION_MEDIA_ERROR;
          }
          if( result != FUSE_HOST_OPERATION_OK ) return [self completeStartupTurn:result];
        }
        return [self completeStartupTurn:cocoa_dispatch_startup( &startup->dispatch )];
      }];
    }];
  } );
}

- (BOOL)presentParkedStartup
{
  /* The main queue never borrows the worker's cursor or file strings. */
  return cocoa_present_media_question( parkedStartup->dispatch.request, parkedStartup->prompt, NO,
    ^( fuse_media_decision_id identifier, fuse_open_question question,
       cocoa_startup_choice choice, NSString *path ) {
      [[EmulationSessionController instance] submitMediaDecision:^BOOL{
        struct cocoa_parked_startup *startup = parkedStartup;
        if( !startup || !cocoa_startup_question_matches( &startup->dispatch, identifier, question ) )
          return NO;
        fuse_host_operation_result result = cocoa_consume_startup_reply(
          &startup->dispatch, identifier, question, choice, path );
        return [self completeStartupTurn:result];
      }];
    } );
}

- (BOOL)parkStartup:(cocoa_startup_dispatch *)dispatch prompt:(BOOL)prompt
         completion:(cocoa_startup_completion)completion
{
  if( !hostDiagnostics || parkedStartup || decisionPending || fuse_exiting || !completion ||
      !dispatch || !dispatch->actions || dispatch->actions->error ||
      dispatch->actions->pending != dispatch->request.id ) return NO;
  BOOL awaitingFiles = !dispatch->actions->active;
  if( awaitingFiles ? ( dispatch->actions->cursor || dispatch->request.id ) : !dispatch->request.id )
    return NO;
  struct cocoa_parked_startup *startup = calloc( 1, sizeof( *startup ) );
  if( !startup ) return NO;
  startup->actions = *dispatch->actions;
  startup->dispatch = *dispatch;
  startup->dispatch.actions = &startup->actions;
  startup->prompt = prompt;
  startup->completion = [completion copy];
  parkedStartup = startup;
  if( !awaitingFiles && ![self presentParkedStartup] ) {
    parkedStartup = NULL;
    [startup->completion release];
    free( startup );
    return NO;
  }
  *dispatch->actions = (cocoa_startup_actions){ 0 };
  *dispatch = (cocoa_startup_dispatch){ 0 };
  decisionPending = YES;
  [self stopEmulationTimer];
  if( awaitingFiles ) [self requestLaunchFiles];
  return YES;
}

@end
