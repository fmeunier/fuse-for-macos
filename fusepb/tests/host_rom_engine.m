/* Exercise host preparation with controlled resources on the native worker. */
#include <config.h>

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "controllers/FuseController.h"
#import "controllers/RollbackController.h"
#import "models/Emulator.h"

#include <assert.h>
#include "fuse.h"
#include "event.h"
#include "z80/z80.h"
#include "main.h"
#include "fuse-filesystem.h"
#include "fuse-host-input.h"
#include "fuse-engine.h"
#include "keyboard.h"
#include "CocoaJoystick.h"
#include "cocoa/SDL_joystick/SDL_sysjoystick.h"
#include "fuse-host-memory.h"
#include "fuse-host-media.h"
#include "HostLaunchFiles.h"
#include "memory_pages.h"
#include "spectrum.h"
#include "peripherals/scld.h"
#include "periph.h"
#include "peripherals/disk/drive.h"
#include "peripherals/disk/fdd.h"
#include "peripherals/ide/zxcf.h"
#include "peripherals/joystick.h"
#include "tape.h"
#include "snapshot.h"
#include "rzx.h"
#include "phantom_typist.h"
#include "ui/ui.h"
#include "ui/scaler/scaler.h"
#include "HostROMPreflight.h"
#include "HostLifecycle.h"
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations" /* Session's NSConnection ivar. */
#import "EmulationSessionController.h"
#pragma clang diagnostic pop
#include "HostStartupQuestions.h"

static NSMutableArray *inbox;
static BOOL shutdown_returned, runtime_error;
static unsigned startup_errors, terminal_alerts;

static unsigned profile_writes;

static int
fail_profile_write( compat_fd file, const unsigned char *bytes, size_t length, size_t *written )
{
  profile_writes++;
  if( written ) *written = 0;
  return 1;
}

static void
check_profile_write_failure( void )
{
  Emulator *worker = [Emulator instance];
  compat_file_test_hooks saved, failing;
  assert( ![NSThread isMainThread] );
  assert( [[worker performLoggingCommand:LoggingStartProfile path:nil] isEqual:@YES] );
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  /* Duplicate Start is BUSY and must not clear the counters. */
  assert( [[worker performLoggingCommand:LoggingStartProfile path:nil] isEqual:@YES] );
  compat_file_test_get_hooks( &saved );
  failing = saved;
  failing.write = fail_profile_write;
  NSUInteger first = inbox.count;
  assert( !compat_file_test_set_hooks( &failing ) );
  NSNumber *active = [worker performLoggingCommand:LoggingFinishProfile path:@"partial.profile"];
  assert( !compat_file_test_set_hooks( &saved ) );
  assert( [active isEqual:@NO] && profile_writes == 1 );
  assert( inbox.count == first + 1 && [inbox[first][@"level"] intValue] == FUSE_DIAGNOSTIC_ERROR );
  assert( [inbox[first][@"message"] containsString:@"profile"] );
  [inbox removeObjectAtIndex:first];
  fprintf( stderr, "host-logging: partial profile write stopped once without retry\n" );
}

static NSModalResponse
observe_terminal_alert( NSAlert *alert, SEL selector )
{
  assert( [NSThread isMainThread] && shutdown_returned && !terminal_alerts );
  NSString *bank = !strcmp( getenv( "FUSE_ROM_PROBE" ), "reset-failure" ) ? @"48.rom" : @"128-0.rom";
  assert( [alert.informativeText containsString:bank] );
  assert( [alert.informativeText containsString:@"will quit"] );
  terminal_alerts++;
  return NSAlertFirstButtonReturn;
}

static void
receive_diagnostics( NSArray *batch )
{
  assert( [NSThread isMainThread] );
  for( NSDictionary *entry in batch ) {
    NSString *text = entry[@"message"];
    fprintf( stderr, "host-diagnostic: %s\n", text.UTF8String );
    if( [entry[@"level"] intValue] != FUSE_DIAGNOSTIC_ERROR ) continue;
    if( [text containsString:@"probe-unknown"] || [text containsString:@"Could not load a valid ROM"] )
      startup_errors++;
    if( [text containsString:@"missing-probe.tap"] ) runtime_error = YES;
  }
}

/* Observe the real shutdown without replacing the worker's exit policy. */
void
probe_host_shutdown( void )
{
  assert( ![NSThread isMainThread] && inbox );
  fuse_shutdown();
  assert( !settings_current_is_owned() && !shutdown_returned );
  shutdown_returned = YES;
}

static int probe_host_rom_init( int argc, char **argv );

@interface Emulator (HostLaunchProbe)
- (void)startHostWithProvider:(cocoa_rom_provider *)provider;
- (BOOL)runWorkerFrame:(BOOL)frame budget:(unsigned long)budget;
@end

/* Replace only modal user input in the isolated app. */
static unsigned panel_count, mapping_count, movie_panels;
@interface ReplayPanelProbe : NSObject
@property(copy) NSString *title;
@property(copy) NSArray *allowedFileTypes;
@end
@implementation ReplayPanelProbe
- (NSModalResponse)runModal
{
  assert( [NSThread isMainThread] && !panel_count++ );
  assert( [self.title isEqual:@"Load Replay Snapshot"] );
  assert( [self.allowedFileTypes containsObject:@"szx"] && [self.allowedFileTypes containsObject:@"ezx"] );
  if( !strcmp( getenv( "FUSE_ROM_PROBE" ), "replay-panel-quit" ) ) {
    [[EmulationSessionController instance] stop];
    return NSModalResponseCancel;
  }
  const char *mode = getenv( "FUSE_ROM_PROBE" );
  return !strcmp( mode, "replay-panel-cancel" ) || !strcmp( mode, "interactive-cancel" ) ||
         strstr( mode, "-early-cancel" ) ? NSModalResponseCancel : NSModalResponseOK;
}
- (NSArray *)URLs
{
  return @[ [NSURL fileURLWithPath:@(getenv( "FUSE_TEST_SNAPSHOT" ))] ];
}
@end

static unsigned save_questions, merge_questions, close_panels, cancelled_quits;
static NSArray *previousRecents;
static void check_runtime_change( Emulator *worker, const char *mode );

@interface Emulator (RuntimeMediaProbe)
- (BOOL)answerQuit:(uint64_t)identifier choice:(fuse_media_decision_choice)choice path:(NSString *)path;
- (void)publishMediaMenusIfNeeded;
- (BOOL)answerMedia:(fuse_media_decision_id)identifier question:(RuntimeMediaQuestion)kind
             choice:(fuse_media_decision_choice)choice path:(NSString *)path merge:(BOOL)merge;
@end

static NSModalResponse
answer_media( NSAlert *alert, SEL selector )
{
  const char *mode = getenv( "FUSE_ROM_PROBE" );
  assert( [NSThread isMainThread] && strcmp( mode, "sides-quiet" ) );
  if( !strncmp( mode, "quit-", 5 ) ) {
    assert( [alert.informativeText containsString:@"close it"] );
    NSString *subject = strstr( mode, "-divmmc" ) ? @"DivMMC" : strstr( mode, "-zxmmc" ) ? @"ZXMMC" :
      strstr( mode, "-mdr" ) ? @"Microdrive 2" : strstr( mode, "-disk" ) && save_questions ? @"drive A" : @"current tape";
    assert( [alert.messageText containsString:subject] && ++save_questions <= 3 );
    if( cancelled_quits ) return NSAlertSecondButtonReturn;
    if( save_questions == 2 ) return NSAlertThirdButtonReturn;
    return NSAlertFirstButtonReturn;
  }
  if( !strncmp( mode, "swap-", 5 ) ) {
    if( [alert.messageText containsString:@"merge both sides"] ) {
      assert( save_questions == 1 && !merge_questions++ );
      return strstr( mode, "-only" ) ? NSAlertSecondButtonReturn : NSAlertFirstButtonReturn;
    }
    if( [alert.messageText containsString:@"current drive image"] ) {
      assert( !save_questions++ && !strstr( mode, "-quiet" ) );
      assert( [alert.informativeText containsString:strstr( mode, "-eject" ) ? @"close it" : @"replace it"] );
      if( strstr( mode, "-cancel" ) ) return NSAlertThirdButtonReturn;
      if( strstr( mode, "-failure" ) ) assert( !unlink( getenv( "FUSE_TEST_INCOMING" ) ) );
      return strstr( mode, "-save" ) ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn;
    }
    NSString *subject = strstr( mode, "-mdr-" ) ? @"Microdrive 2" :
      strstr( mode, "-disk-" ) ? @"current disk" : @"current tape";
    assert( [alert.messageText containsString:subject] && !save_questions++ );
    if( strstr( mode, "-cancel" ) ) return NSAlertThirdButtonReturn;
    if( strstr( mode, "-named-eject-save" ) ) return NSAlertFirstButtonReturn;
    if( strstr( mode, "-only" ) || strstr( mode, "-new" ) || strstr( mode, "-eject" ) )
      return NSAlertSecondButtonReturn;
    return NSAlertFirstButtonReturn;
  }
  if( !strncmp( mode, "close-tape-", 11 ) ) {
    assert( [alert.informativeText containsString:@"close it"] );
    if( strstr( mode, "-quit" ) ) {
      [[EmulationSessionController instance] stop];
      return NSAlertThirdButtonReturn;
    }
    /* A second menu action must not open a second question. */
    [[EmulationSessionController instance] tapeClear];
  }
  if( !strncmp( mode, "dirty-", 6 ) || !strncmp( mode, "close-tape-", 11 ) ) {
    NSString *subject = strstr( mode, "-tape-" ) ? @"current tape" : @"current drive image";
    assert( [alert.messageText containsString:subject] && !save_questions++ );
    if( strstr( mode, "-cancel" ) ) return NSAlertThirdButtonReturn;
    if( strstr( mode, "-discard" ) ) return NSAlertSecondButtonReturn;
    return NSAlertFirstButtonReturn;
  }
  if( [alert.messageText containsString:@"Save changes"] ) {
    assert( !save_questions++ && !merge_questions );
    if( !strcmp( mode, "sides-discard" ) ) return NSAlertSecondButtonReturn;
    return NSAlertFirstButtonReturn;
  }
  assert( [alert.messageText containsString:@"merge both sides"] && !merge_questions++ );
  return !strcmp( mode, "sides-only" ) ? NSAlertSecondButtonReturn : NSAlertFirstButtonReturn;
}

static NSModalResponse
answer_mapping( NSAlert *alert, SEL selector )
{
  assert( [NSThread isMainThread] && [alert.messageText isEqual:@"Configure joystick"] );
  NSArray *titles = @[ @"None", @"Joystick 2", @"Joystick 1", @"Keyboard" ];
  assert( [[alert.buttons valueForKey:@"title"] isEqual:titles] );
  assert( ++mapping_count <= 2 );
  if( getenv( "FUSE_TEST_LATE" ) && mapping_count == 1 ) {
    FuseController *delegate = (FuseController *)NSApp.delegate;
    NSMutableString *late = [@(getenv( "FUSE_TEST_LATE" )) mutableCopy];
    assert( [delegate application:NSApp openFile:late] );
    [late setString:@"/changed.tap"];
    assert( access( getenv( "FUSE_TEST_RECORDING" ), F_OK ) != 0 );
  }
  return mapping_count == 1 ? NSAlertThirdButtonReturn : NSAlertThirdButtonReturn + 1;
}

@interface HostLaunchProbe : NSObject
@end
@implementation HostLaunchProbe
+ (void)load
{
  const char *mode = getenv( "FUSE_ROM_PROBE" );
  if( !mode ) return;
  Method start = class_getInstanceMethod( Emulator.class, @selector(startHostWithProvider:) );
  assert( start );
  method_setImplementation( start, imp_implementationWithBlock( ^(id worker, cocoa_rom_provider *unused) {
    int result = probe_host_rom_init( ac, av );
    assert( !result );
  } ) );
  if( !strncmp( mode, "quit-", 5 ) || !strncmp( mode, "swap-", 5 ) || !strncmp( mode, "sides-", 6 ) ||
      !strncmp( mode, "dirty-", 6 ) || !strncmp( mode, "close-tape-", 11 ) ) {
    method_setImplementation( class_getInstanceMethod( NSAlert.class, @selector(runModal) ), (IMP)answer_media );
    method_setImplementation( class_getInstanceMethod( FuseController.class, @selector(chooseMediaSavePath:types:) ),
      imp_implementationWithBlock( ^NSString *(id receiver, NSString *title, NSArray *types) {
        assert( [NSThread isMainThread] && !strstr( mode, "-zxcf-" ) );
        if( strstr( mode, "-mdr-" ) ) assert( [types isEqual:@[ @"mdr" ]] );
        else if( strstr( mode, "-tape-" ) ) assert( [types containsObject:@"tap"] );
        else if( strstr( mode, "quit-disk-" ) ) assert( [types containsObject:@"tap"] );
        else assert( [types isEqual:@[ @"dsk" ]] );
        if( !strncmp( mode, "quit-", 5 ) ) {
          assert( !close_panels++ );
          return strstr( mode, "-panel" ) ? nil : @(getenv( "FUSE_TEST_SAVE" ));
        }
        if( !strncmp( mode, "swap-", 5 ) ) {
          if( !strcmp( mode, "swap-mdr-named-new" ) && close_panels == 1 ) {
            close_panels++;
            return nil; /* Cancel the fresh cartridge's first Save. */
          }
          assert( !close_panels++ && strcmp( mode, "swap-disk-save" ) );
          if( strstr( mode, "-panel" ) ) return nil;
        }
        if( !strncmp( mode, "close-tape-", 11 ) ) assert( !close_panels++ );
        return !strcmp( mode, "sides-cancel" ) || !strcmp( mode, "close-tape-panel" ) ? nil : @(getenv( "FUSE_TEST_SAVE" ));
      } ) );
  }
  if( !strncmp( mode, "interactive-", 12 ) ) {
    method_setImplementation( class_getInstanceMethod( FuseController.class, @selector(chooseReplayMovie) ),
      imp_implementationWithBlock( ^NSString *(id receiver) {
        assert( NSThread.isMainThread && panel_count == 1 && mapping_count == 2 && !movie_panels++ );
        if( strstr( mode, "-cancel" ) ) return nil;
        return strstr( mode, "-failure" ) ? @"missing/movie.fmf" : @"movie.fmf";
      } ) );
  }
  if( !strncmp( mode, "replay-panel", 12 ) || !strncmp( mode, "interactive-", 12 ) ) {
    method_setImplementation( class_getClassMethod( NSOpenPanel.class, @selector(openPanel) ),
                              imp_implementationWithBlock( ^id(id receiver) { return [ReplayPanelProbe new]; } ) );
    method_setImplementation( class_getInstanceMethod( NSAlert.class, @selector(runModal) ), (IMP)answer_mapping );
  }
  if( !strcmp( mode, "runtime-failure" ) || !strcmp( mode, "reset-failure" ) )
    method_setImplementation( class_getInstanceMethod( NSAlert.class, @selector(runModal) ),
                              (IMP)observe_terminal_alert );
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  [center addObserverForName:NSApplicationWillTerminateNotification object:nil
    queue:nil usingBlock:^(NSNotification *note) {
      assert( shutdown_returned && [NSThread isMainThread] );
      assert( !ui_mouse_present && !inbox.count );
      BOOL failed = !strcmp( mode, "invalid-machine" ) || !strcmp( mode, "missing" ) ||
                    !strcmp( mode, "optional" );
      assert( startup_errors == ( failed ? 1 : 0 ) );
      if( !strcmp( mode, "diagnostics" ) ) assert( runtime_error );
      if( !strncmp( mode, "interactive-", 12 ) ) {
        NSArray *recent = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"] ?: @[];
        if( strstr( mode, "-finder" ) ) {
          assert( [[recent.firstObject lastPathComponent] isEqual:@"queued.tap"] && [recent[1] isEqual:@(getenv( "FUSE_TEST_REPLAY" ))] );
        } else if( strstr( mode, "-open" ) || strstr( mode, "-quiet" ) || strstr( mode, "-recent" ) )
          assert( [recent.firstObject isEqual:@(getenv( "FUSE_TEST_REPLAY" ))] );
        else assert( [recent isEqual:previousRecents] );
      }
      if( !strncmp( mode, "swap-", 5 ) ) {
        NSArray *recent = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"] ?: @[];
        if( !strstr( mode, "-eject" ) && ( strstr( mode, "-save" ) || strstr( mode, "-only" ) ||
            strstr( mode, "-discard" ) || strstr( mode, "-quiet" ) ) )
          assert( [recent.firstObject isEqual:@(getenv( "FUSE_TEST_INCOMING" ))] );
        else assert( [recent isEqual:previousRecents] );
      }
      if( !strncmp( mode, "close-tape-", 11 ) ) {
        NSArray *recent = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"];
        if( !strcmp( mode, "close-tape-save" ) ) assert( [recent.firstObject isEqual:@(getenv( "FUSE_TEST_SAVE" ))] );
        else assert( [( recent ?: @[] ) isEqual:previousRecents] );
        if( !strcmp( mode, "close-tape-quit" ) )
          fprintf( stderr, "host-rom-engine: %s passed (shutdown while parked)\n", mode );
      }
      if( !strcmp( mode, "runtime-failure" ) || !strcmp( mode, "reset-failure" ) ) assert( terminal_alerts == 1 );
      if( !strcmp( mode, "replay-panel-quit" ) ) {
        assert( panel_count == 1 && !mapping_count );
        fprintf( stderr, "host-rom-engine: %s passed (quit while parked)\n", mode );
      }
      NSInteger speed = [NSUserDefaults.standardUserDefaults integerForKey:@"speed"];
      BOOL quit = !strncmp( mode, "quit-", 5 );
      NSInteger expected = quit || !strncmp( mode, "autosave", 8 ) ? 117 : 109;
      if( quit ) {
        BOOL retry = strstr( mode, "-failure" ) || strstr( mode, "-panel" ) || strstr( mode, "-cancel" );
        assert( cancelled_quits == retry );
        if( retry ) expected = 129;
        assert( save_questions == ( strstr( mode, "-quiet" ) || strstr( mode, "-clean" ) ? 0 :
          strstr( mode, "-disk" ) ? 3 : retry ? 2 : 1 ) );
        fprintf( stderr, "host-rom-engine: %s passed (committed quit)\n", mode );
      }
      if( !strcmp( mode, "autosave-breakpoint" ) ) expected = 129;
      assert( speed == expected );
      fprintf( stderr, "host-lifecycle: %s terminated after delivery\n", mode );
    }];
  if( strncmp( mode, "document-", 9 ) ) return;
  method_setImplementation( class_getInstanceMethod( NSAlert.class, @selector(runModal) ), (IMP)answer_mapping );
}
@end

static cocoa_rom_provider provider;
static NSString *resource_path;
static unsigned requests, acquired, released;

typedef struct {
  fuse_host_rom owned;
} probe_lease;

static void
release_rom( void *context )
{
  probe_lease *lease = context;
  assert( ![NSThread isMainThread] );
  lease->owned.release( lease->owned.context );
  free( lease );
  released++;
}

static int
acquire_rom( void *context, const char *name, fuse_host_rom *rom )
{
  assert( ![NSThread isMainThread] );
  requests++;
  if( cocoa_acquire_rom( context, name, rom ) ) return 1;
  probe_lease *lease = malloc( sizeof( *lease ) );
  assert( lease && rom->release );
  lease->owned = *rom;
  rom->release = release_rom;
  rom->context = lease;
  acquired++;
  return 0;
}

static void
check_endpoints( cocoa_startup_dispatch *dispatch, BOOL missing )
{
  fuse_rs232_info rx, tx;
  assert( cocoa_dispatch_startup( dispatch ) == ( missing ? FUSE_HOST_OPERATION_MEDIA_ERROR :
                                                            FUSE_HOST_OPERATION_OK ) );
  assert( fuse_host_copy_rs232_info( FUSE_RS232_RX, &rx ) == FUSE_HOST_OPERATION_OK );
  assert( fuse_host_copy_rs232_info( FUSE_RS232_TX, &tx ) == FUSE_HOST_OPERATION_OK );
  assert( rx.available && rx.connected && tx.available && !!tx.connected == !missing );
  struct stat expected, actual;
  assert( !stat( dispatch->actions->argument[COCOA_START_SNET], &expected ) );
  BOOL connected = NO;
  for( int fd = 0; fd < getdtablesize(); fd++ ) {
    if( !fstat( fd, &actual ) && actual.st_dev == expected.st_dev && actual.st_ino == expected.st_ino ) {
      connected = YES;
      break;
    }
  }
  assert( connected == !missing );
  if( missing ) assert( dispatch->actions->cursor == COCOA_START_RS232_TX );
}

static void
prepare_dirty_media( BOOL tape_input )
{
  const char *path = getenv( "FUSE_TEST_OUTGOING" );
  fuse_media_decision_id id = 0;
  if( tape_input ) {
    assert( fuse_host_insert_tape_file( path, &id ) == FUSE_HOST_OPERATION_OK && !id );
    tape_modified = 1;
    return;
  }
  assert( fuse_host_insert_mass_storage( PERIPH_TYPE_ZXCF, LIBSPECTRUM_IDE_MASTER,
                                         path, &id ) == FUSE_HOST_OPERATION_OK && !id );
  /* Write sector zero through the emulated ZXCF, as in filesystemtest.c. */
  writeport_internal( 0x02b4, 1 );
  writeport_internal( 0x03b4, 0 );
  writeport_internal( 0x04b4, 0 );
  writeport_internal( 0x05b4, 0 );
  writeport_internal( 0x06b4, 0xe0 );
  writeport_internal( 0x07b4, 0x30 );
  for( int i = 0; i < 512; i++ ) writeport_internal( 0x00b4, 0x5a );
  assert( zxcf_has_dirty_media() );
}

static void
check_storage_menus( Emulator *worker )
{
  NSArray *targets = [worker storageTargets];
  assert( targets );
  [worker publishMediaMenusIfNeeded];
  dispatch_sync( dispatch_get_main_queue(), ^{
    FuseController *controller = [FuseController singleton];
    for( NSUInteger slot = 0; slot < 2; slot++ ) {
      NSMenuItem *parent = [controller valueForKey:slot ? @"ideSlave" : @"ideMaster"];
      BOOL active = slot < targets.count;
      BOOL mounted = active && targets[slot][@"backing"] != NSNull.null;
      assert( parent && parent.enabled == active );
      SEL actions[] = { @selector(ide_insert:), @selector(ide_commit:), @selector(ide_eject:) };
      for( int i = 0; i < 3; i++ ) {
        NSMenuItem *item = [parent.submenu itemWithTag:41 + slot + 10 * i];
        assert( item.target == controller && item.action == actions[i] );
        assert( [(id<NSMenuItemValidation>)controller validateMenuItem:item] == ( i ? mounted : active ) );
      }
    }
  } );
}

/* Exercise the actual card ports as in upstream filesystemtest.c: select
   card zero, initialize SDHC and write a distinct pattern to sector zero. */
static void
prepare_dirty_mmc( BOOL zx )
{
  static const unsigned char commands[][6] = {
    { 0x48, 0, 0, 1, 0xaa, 0x87 }, { 0x77, 0, 0, 0, 0, 1 },
    { 0x69, 0x40, 0, 0, 0, 1 }, { 0x58, 0, 0, 0, 0, 1 }
  };
  libspectrum_word select = zx ? 0x1f : 0xe7, data = zx ? 0x3f : 0xeb;
  fuse_media_decision_id request = 0;
  assert( fuse_host_insert_mass_storage( zx ? PERIPH_TYPE_ZXMMC : PERIPH_TYPE_DIVMMC,
    LIBSPECTRUM_IDE_MASTER, getenv( "FUSE_TEST_OUTGOING" ), &request ) == FUSE_HOST_OPERATION_OK );
  writeport_internal( select, 2 );
  for( size_t i = 0; i < sizeof(commands) / sizeof(commands[0]); i++ )
    for( size_t j = 0; j < sizeof(commands[0]); j++ ) writeport_internal( data, commands[i][j] );
  writeport_internal( data, 0xfe );
  for( int i = 0; i < 512; i++ ) writeport_internal( data, 0xa5 );
  writeport_internal( data, 0 );
  writeport_internal( data, 0 );
  writeport_internal( select, 3 );
}

/* Observe the real reply delivery, including a fresh ID for a second
   question. Only alert and save-panel responses are supplied by the test. */
/* Save As must establish a reusable destination without remounting. The
   panel stub rejects a second chooser, including during replacement/Quit. */
static void
prepare_new_microdrive( Emulator *worker, const char *mode )
{
  [worker if1MdrNew:1];
  if( strstr( mode, "-named-" ) ) {
    NSString *path = @(getenv( "FUSE_TEST_SAVE" ));
    [worker if1MdrCartSave:1 saveAs:YES];
    NSData *original = [NSData dataWithContentsOfFile:path];
    assert( original.length && close_panels == 1 );
    [worker if1MdrWriteProtect:1 inDrive:1];
    [worker if1MdrCartSave:1 saveAs:NO];
    NSData *changed = [NSData dataWithContentsOfFile:path];
    assert( changed.length == original.length && ![changed isEqual:original] );
    assert( close_panels == 1 && !unlink( path.fileSystemRepresentation ) );
    /* The pending operation must recreate the file at that same path. */
    [worker if1MdrWriteProtect:0 inDrive:1];
  } else {
    [worker if1MdrWriteProtect:1 inDrive:1];
  }
}

static void
check_quit( Emulator *worker, const char *mode )
{
  BOOL disk = !!strstr( mode, "-disk" );
  if( disk || strstr( mode, "-zxmmc" ) )
    assert( fuse_host_select_machine( "plus3" ) == FUSE_HOST_OPERATION_OK );
  [worker pause];
  if( disk || strstr( mode, "-tape" ) ) prepare_dirty_media( YES );
  if( disk ) {
    [worker diskInsertNew:0];
    disk_drive_find( FUSE_DISK_CONTROLLER_PLUS3, 0 )->fdd->disk.dirty = 1;
  } else if( strstr( mode, "-mdr" ) ) {
    prepare_new_microdrive( worker, mode );
  } else if( strstr( mode, "mmc-" ) ) prepare_dirty_mmc( !!strstr( mode, "-zxmmc" ) );
  [worker unpause];

  Method method = class_getInstanceMethod( Emulator.class, @selector(resolveMediaDecision:) );
  void (*resolve)(id, SEL, BOOL (^)(void)) = (void *)method_getImplementation( method );
  method_setImplementation( method, imp_implementationWithBlock( ^(Emulator *owner, BOOL (^reply)(void)) {
    uint64_t old = [[owner valueForKey:@"pendingQuitID"] unsignedLongLongValue];
    assert( old && [owner valueForKey:@"quitPreferences"] && ![owner valueForKey:@"exitPreferences"] );
    assert( ![owner runWorkerFrame:YES budget:0] );
    assert( ![owner answerQuit:old + 1 choice:FUSE_MEDIA_DECISION_DISCARD path:nil] );
    assert( ![owner answerQuit:old choice:FUSE_MEDIA_DECISION_CANCEL path:@"invalid"] );
    resolve( owner, @selector(resolveMediaDecision:), reply );
    uint64_t next = [[owner valueForKey:@"pendingQuitID"] unsignedLongLongValue];
    if( next ) {
      assert( disk && next != old && !reply() && ![owner runWorkerFrame:YES budget:0] );
    } else if( !fuse_exiting ) {
      assert( ![owner valueForKey:@"quitPreferences"] && ![owner valueForKey:@"exitPreferences"] );
      assert( !reply() && !cancelled_quits++ );
      if( disk ) {
        assert( ![[owner tapeSnapshot][@"rows"] count] );
        assert( disk_drive_find( FUSE_DISK_CONTROLLER_PLUS3, 0 )->fdd->disk.dirty );
      } else assert( tape_modified );
      assert( [owner runWorkerFrame:YES budget:0] );
      settings_current.emulation_speed = 129;
      dispatch_async( dispatch_get_main_queue(), ^{
        assert( [NSUserDefaults.standardUserDefaults integerForKey:@"speed"] == 109 );
        [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0];
      } );
    } else assert( [owner valueForKey:@"exitPreferences"] );
  } ) );
  dispatch_async( dispatch_get_main_queue(), ^{
    [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0];
  } );
}

static void
check_bookmark_panel( Emulator *worker )
{
  /* Three snapshots plus a subsequent frame which is not a bookmark. */
  settings_current.joystick_1_output = JOYSTICK_TYPE_KEMPSTON;
  settings_current.joystick_2_output = JOYSTICK_TYPE_SINCLAIR_1;
  z80.pc.w = 0x8123;
  assert( ![worker rzxStartRecording:"bookmarks.rzx" embedSnapshot:1] );
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  z80.pc.w = 0x8234;
  [worker rzxInsertSnap];
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  z80.pc.w = 0x8345;
  [worker rzxInsertSnap];
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  settings_current.joystick_1_output = settings_current.joystick_2_output = JOYSTICK_TYPE_NONE;
  [worker pause];
  NSDictionary *original = [worker rollbackSnapshot];
  assert( [original[@"frames"] isEqual:( @[ @0, @1, @2 ] )] );
  Method method = class_getInstanceMethod( Emulator.class, @selector(resolveMediaDecision:) );
  void (*resolve)(id, SEL, BOOL (^)(void)) = (void *)method_getImplementation( method );
  method_setImplementation( method, imp_implementationWithBlock( ^(Emulator *owner, BOOL (^reply)(void)) {
    assert( ![owner runWorkerFrame:YES budget:0] );
    resolve( owner, @selector(resolveMediaDecision:), reply );
    assert( !reply() );
    if( [[owner valueForKey:@"decisionPending"] boolValue] ) {
      assert( mapping_count == 1 && ![owner rollbackSnapshot] );
      return;
    }
    assert( mapping_count == 2 && z80.pc.w == 0x8234 && rzx_recording );
    assert( [[owner valueForKey:@"isPaused"] intValue] == 1 );
    assert( [[owner rollbackSnapshot][@"frames"] isEqual:( @[ @0, @1 ] )] );
    assert( [original[@"frames"] count] == 3 && ![owner rollbackTo:0 snapshot:original] );
    [owner unpause];
    assert( [owner runWorkerFrame:YES budget:0] );
    [owner rzxStop];
    assert( !rzx_recording );
    fprintf( stderr, "host-rom-engine: interactive-bookmark passed (panel, chained mapping and resume)\n" );
    [owner stop];
  } ) );
  dispatch_async( dispatch_get_main_queue(), ^{
    previousRecents = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"] ?: @[];
    FuseController *controller = [FuseController singleton];
    for( int pass = 0; pass < 3; pass++ ) {
      __block BOOL checked = NO;
      NSTimer *timer = [NSTimer timerWithTimeInterval:0.05 repeats:NO block:^(NSTimer *unused) {
        RollbackController *panel = [controller valueForKey:@"rollbackController"];
        NSTableView *table = [panel valueForKey:@"rollbackPoints"];
        NSButton *ok = [panel valueForKey:@"okButton"];
        assert( panel.window == NSApp.modalWindow && table.numberOfRows == 3 && !ok.enabled );
        assert( [[panel tableView:table objectValueForTableColumn:table.tableColumns.firstObject row:1]
                  isEqual:@"0.02"] );
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        assert( ok.enabled );
        checked = YES;
        if( !pass ) [panel cancel:nil];
        else if( pass == 1 ) [panel.window performClose:nil];
        else [ok performClick:nil];
      }];
      [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
      [controller showRollbackPane:nil];
      assert( checked && !NSApp.modalWindow && !mapping_count );
    }
  } );
}

static void
check_interactive_open( Emulator *worker, const char *mode )
{
  BOOL movie = !!strstr( mode, "-movie" ), cancel = !!strstr( mode, "-cancel" );
  BOOL early = cancel && ( !movie || strstr( mode, "-early" ) );
  BOOL record = !!strstr( mode, "-record" ), resume = !!strstr( mode, "-continue" );
  BOOL finder = !!strstr( mode, "-finder" );
  const char *input = getenv( "FUSE_TEST_REPLAY" );
  NSString *queuedPath = [[@(input) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"queued.tap"];
  if( finder ) {
    assert( [[NSData dataWithBytes:"\x03\x00\xff\x42\xbd" length:5] writeToFile:queuedPath atomically:YES] );
    Method open = class_getInstanceMethod( Emulator.class, @selector(openFile:) );
    void (*invoke)(id, SEL, const char *) = (void *)method_getImplementation( open );
    __block int sequence = 0;
    method_setImplementation( open, imp_implementationWithBlock( ^(Emulator *owner, const char *path) {
      assert( !strcmp( path, sequence < 2 ? input : queuedPath.fileSystemRepresentation ) );
      invoke( owner, @selector(openFile:), path );
      if( ++sequence == 2 ) assert( [owner recordingState] & RecordingRZXPlayback );
      if( sequence == 3 ) {
        assert( [owner recordingState] == RecordingReady && [[owner tapeSnapshot][@"rows"] count] == 1 );
        fprintf( stderr, "host-rom-engine: %s passed (queued Finder)\n", mode );
        [owner stop];
      }
    } ) );
  }
  Method method = class_getInstanceMethod( Emulator.class, @selector(resolveMediaDecision:) );
  void (*resolve)(id, SEL, BOOL (^)(void)) = (void *)method_getImplementation( method );
  method_setImplementation( method, imp_implementationWithBlock( ^(Emulator *owner, BOOL (^reply)(void)) {
    uint64_t old = [[owner valueForKey:@"pendingMediaID"] unsignedLongLongValue];
    assert( ![owner runWorkerFrame:YES budget:0] );
    if( !old ) assert( movie && rzx_playback && movie_panels == 1 );
    resolve( owner, @selector(resolveMediaDecision:), reply );
    if( [[owner valueForKey:@"decisionPending"] boolValue] ) {
      uint64_t next = [[owner valueForKey:@"pendingMediaID"] unsignedLongLongValue];
      assert( old && next != old && ( next || movie ) && ![owner runWorkerFrame:YES budget:0] );
      assert( !reply() );
      return;
    }
    assert( !reply() );
    assert( panel_count == !( record || resume ) && movie_panels == ( movie && !early ) );
    assert( mapping_count == ( early || strstr( mode, "-quiet" ) ? 0 : 2 ) );
    RecordingState state = [owner recordingState];
    assert( state & RecordingReady );
    assert( !!( state & RecordingRZXWriting ) == ( record || resume ) );
    assert( !!( state & RecordingRZXPlayback ) == !( cancel || record || resume ) );
    assert( !!( state & RecordingMovieActive ) == ( movie && !cancel && !strstr( mode, "-failure" ) ) );
    if( finder ) {
      assert( [[owner valueForKey:@"pendingDocuments"] count] == 2 );
      return;
    }
    if( state & RecordingMovieActive ) [owner movieStop];
    if( state & RecordingRZXActive ) [owner rzxStop];
    assert( [owner runWorkerFrame:YES budget:0] );
    fprintf( stderr, "host-rom-engine: %s passed (interactive Open)\n", mode );
    [owner stop];
  } ) );
  dispatch_async( dispatch_get_main_queue(), ^{
    previousRecents = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"] ?: @[];
    FuseController *controller = (FuseController *)NSApp.delegate;
    EmulationSessionController *session = [EmulationSessionController instance];
    if( strstr( mode, "-recent" ) ) {
      NSMenuItem *item = [NSMenuItem new];
      item.representedObject = @(input);
      [controller openRecent:item];
    } else if( strstr( mode, "-finder" ) ) {
      [controller finishHostLaunch];
      assert( [controller application:NSApp openFile:@(input)] );
      assert( [controller application:NSApp openFile:@(input)] );
      NSMutableString *queued = [queuedPath mutableCopy];
      assert( [controller application:NSApp openFile:queued] );
      [queued setString:@"changed.tap"];
    } else {
      [session pause];
      if( record ) [session rzxRecord:getenv( "FUSE_TEST_RECORDING" ) fromSnapshot:getenv( "FUSE_TEST_SNAPSHOT" )];
      else if( resume ) [session rzxContinueRecording:input];
      else if( movie || strstr( mode, "-quiet" ) ) [session rzxStartPlayback:input movie:movie];
      else [controller openFile:input];
      [session unpause];
    }
    assert( !panel_count && !mapping_count && !movie_panels );
  } );
}

static void
check_runtime_change( Emulator *worker, const char *mode )
{
  BOOL tape = !!strstr( mode, "-tape-" ), disk = !!strstr( mode, "-disk-" );
  BOOL mmc = !!strstr( mode, "mmc-" ), zx = !!strstr( mode, "-zxmmc-" );
  BOOL storage = mmc || strstr( mode, "-zxcf-" );
  BOOL fresh = !!strstr( mode, "-new" ), eject = !!strstr( mode, "-eject" );
  BOOL kept = strstr( mode, "-cancel" ) || strstr( mode, "-panel" ) || strstr( mode, "-failure" );
  const char *incoming = getenv( "FUSE_TEST_INCOMING" );
  dispatch_sync( dispatch_get_main_queue(), ^{
    previousRecents = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"] ?: @[];
  } );
  Method method = class_getInstanceMethod( Emulator.class, @selector(resolveMediaDecision:) );
  void (*resolve)(id, SEL, BOOL (^)(void)) = (void *)method_getImplementation( method );
  method_setImplementation( method, imp_implementationWithBlock( ^(Emulator *owner, BOOL (^reply)(void)) {
    assert( !NSThread.isMainThread );
    uint64_t oldID = [[owner valueForKey:@"pendingMediaID"] unsignedLongLongValue];
    assert( oldID && ![owner runWorkerFrame:YES budget:0] );
    resolve( owner, @selector(resolveMediaDecision:), reply );
    if( [[owner valueForKey:@"decisionPending"] boolValue] ) {
      uint64_t next = [[owner valueForKey:@"pendingMediaID"] unsignedLongLongValue];
      assert( disk && next && next != oldID && ![owner runWorkerFrame:YES budget:0] );
      assert( ![owner answerMedia:oldID question:RuntimeDiskSave choice:FUSE_MEDIA_DECISION_DISCARD path:nil merge:NO] );
      assert( ![owner answerMedia:next question:RuntimeDiskSave choice:FUSE_MEDIA_DECISION_DISCARD path:nil merge:NO] );
      return;
    }
    assert( save_questions == !strstr( mode, "-quiet" ) && merge_questions == ( disk && !fresh && !eject && !kept ) );
    assert( ![owner valueForKey:@"pendingMediaPath"] );
    if( storage ) {
      assert( !close_panels );
      BOOL cancelled = !!strstr( mode, "-cancel" );
      NSArray *targets = [owner storageTargets];
      assert( targets.count == 1 );
      id backing = targets[0][@"backing"];
      if( !cancelled && ( eject || strstr( mode, "-failure" ) ) ) assert( backing == NSNull.null );
      else {
        const char *expected = cancelled ? getenv( "FUSE_TEST_OUTGOING" ) : incoming;
        assert( [backing isEqual:[NSData dataWithBytes:expected length:strlen( expected )]] );
      }
      if( !mmc ) assert( !!zxcf_has_dirty_media() == cancelled );
      check_storage_menus( owner );
    } else if( tape ) {
      assert( [[owner tapeSnapshot][@"rows"] count] == ( kept ? 2 : 1 ) && !!tape_modified == kept );
    } else if( disk ) {
      const disk_drive_info_t *drive = disk_drive_find( FUSE_DISK_CONTROLLER_PLUS3, 0 );
      assert( !!drive->fdd->loaded == !eject );
      if( kept ) assert( drive->fdd->disk.dirty && !drive->fdd->disk.filename );
      else if( fresh ) assert( !drive->fdd->disk.filename );
      else if( !eject ) assert( drive->fdd->disk.sides == ( strstr( mode, "-only" ) ? 1 : 2 ) );
    } else {
      fuse_microdrive_info *info = NULL;
      assert( fuse_host_copy_microdrive_info( 0, &info ) == FUSE_HOST_OPERATION_OK && !info->inserted );
      fuse_microdrive_info_free( info );
      assert( fuse_host_copy_microdrive_info( 1, &info ) == FUSE_HOST_OPERATION_OK );
      assert( !!info->inserted == !eject );
      if( kept ) assert( info->modified && info->write_protected && !info->filename );
      else if( !fresh && !eject ) assert( info->filename && !strcmp( info->filename, incoming ) );
      fuse_microdrive_info_free( info );
      if( !strcmp( mode, "swap-mdr-named-new" ) ) {
        [owner pause];
        [owner if1MdrCartSave:1 saveAs:NO];
        assert( close_panels == 2 && access( getenv( "FUSE_TEST_SAVE" ), F_OK ) != 0 );
        [owner unpause];
      }
    }
    assert( [owner runWorkerFrame:YES budget:0] );
    fprintf( stderr, "host-rom-engine: %s passed (runtime media)\n", mode );
    [owner stop];
  } ) );
  if( disk || zx ) assert( fuse_host_select_machine( "plus3" ) == FUSE_HOST_OPERATION_OK );
  [worker pause];
  if( storage ) {
    if( mmc ) prepare_dirty_mmc( zx );
    else prepare_dirty_media( NO );
    NSDictionary *target = [worker storageTargets].firstObject;
    assert( target && ![worker changeStorage:target path:eject ? nil : @(incoming) eject:eject] );
    uint64_t identifier = [[worker valueForKey:@"pendingMediaID"] unsignedLongLongValue];
    assert( identifier && ![worker changeStorage:target path:nil eject:YES] );
    assert( ![worker answerMedia:identifier question:RuntimeStorageSave choice:FUSE_MEDIA_DECISION_SAVE
                             path:@"unauthorized.hdf" merge:NO] );
    assert( ![worker answerMedia:identifier question:RuntimeDiskSave choice:FUSE_MEDIA_DECISION_DISCARD
                             path:nil merge:NO] );
  } else if( tape ) {
    prepare_dirty_media( YES );
    assert( [worker tapeOpen:incoming] == FUSE_HOST_OPERATION_NEEDS_DECISION );
  } else if( disk ) {
    if( !strcmp( mode, "swap-disk-save" ) ) {
      fuse_open_request request;
      const char *target = getenv( "FUSE_TEST_SAVE" );
      assert( fuse_host_insert_disk_file( FUSE_DISK_CONTROLLER_PLUS3, 0, target, &request ) == FUSE_HOST_OPERATION_OK );
      assert( !unlink( target ) );
    } else [worker diskInsertNew:0];
    disk_drive_find( FUSE_DISK_CONTROLLER_PLUS3, 0 )->fdd->disk.dirty = 1;
    if( fresh ) [worker diskInsertNew:0];
    else if( eject ) [worker diskEject:0];
    else [worker diskInsert:incoming inDrive:0];
  } else {
    prepare_new_microdrive( worker, mode );
    if( strstr( mode, "-named-" ) ) {
      /* Explicit Save As precedes the operation under test. */
      dispatch_sync( dispatch_get_main_queue(), ^{
        previousRecents = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"];
        assert( [previousRecents.firstObject isEqual:@(getenv( "FUSE_TEST_SAVE" ))] );
      } );
    }
    if( fresh ) [worker if1MdrNew:1];
    else if( eject ) [worker if1MdrCartEject:1];
    else [worker if1MdrInsert:incoming inDrive:1];
  }
  assert( [[worker valueForKey:@"decisionPending"] boolValue] );
  [worker unpause];
}

static void
check_dirty_media( const char *mode, fuse_host_operation_result status )
{
  BOOL cancel = strstr( mode, "-cancel" ) != NULL;
  BOOL failure = strstr( mode, "-failure" ) != NULL;
  assert( save_questions == 1 && !merge_questions );
  assert( status == ( cancel ? FUSE_HOST_OPERATION_CANCELLED :
                      failure ? FUSE_HOST_OPERATION_MEDIA_ERROR : FUSE_HOST_OPERATION_OK ) );
  if( strstr( mode, "-tape-" ) ) {
    fuse_tape_info *info = NULL;
    assert( fuse_host_copy_tape_info( &info ) == FUSE_HOST_OPERATION_OK );
    assert( info->present && !!info->modified == ( cancel || failure ) );
    assert( info->block_count == ( cancel || failure ? 2 : 1 ) );
    fuse_tape_info_free( info );
  } else {
    fuse_mass_storage_info *info = NULL;
    const char *expected = getenv( cancel ? "FUSE_TEST_OUTGOING" : "FUSE_TEST_MASTER" );
    assert( fuse_host_copy_mass_storage_info( PERIPH_TYPE_ZXCF, LIBSPECTRUM_IDE_MASTER, &info ) == FUSE_HOST_OPERATION_OK );
    assert( info->active && info->backing_name && !strcmp( info->backing_name, expected ) );
    assert( !!zxcf_has_dirty_media() == cancel );
    fuse_mass_storage_info_free( info );
  }
}

static void
check_storage( cocoa_startup_dispatch *dispatch, const char *device )
{
  const char *master = getenv( "FUSE_TEST_MASTER" ), *slave = getenv( "FUSE_TEST_SLAVE" );
  BOOL inactive = !strcmp( device, "inactive" ) || !strcmp( device, "unavailable" );
  periph_type controller = PERIPH_TYPE_ZXCF;
  if( !strcmp( device, "simpleide" ) ) controller = PERIPH_TYPE_SIMPLEIDE;
  if( !strcmp( device, "zxatasp" ) ) controller = PERIPH_TYPE_ZXATASP;
  if( !strcmp( device, "divide" ) ) controller = PERIPH_TYPE_DIVIDE;
  if( !strcmp( device, "divmmc" ) ) controller = PERIPH_TYPE_DIVMMC;
  if( !strcmp( device, "zxmmc" ) ) {
    controller = PERIPH_TYPE_ZXMMC;
    assert( !periph_is_active( controller ) );
    assert( fuse_host_select_machine( "plus3" ) == FUSE_HOST_OPERATION_OK );
  }
  if( !strcmp( device, "auto" ) || !strcmp( device, "unavailable" ) ) {
    assert( cocoa_stage_launch_file( dispatch->actions, master ) == FUSE_HOST_OPERATION_OK );
    assert( dispatch->actions->automatic_zxcf && !periph_is_active( controller ) );
  }
  assert( cocoa_dispatch_startup( dispatch ) == ( inactive ? FUSE_HOST_OPERATION_MEDIA_ERROR :
                                                             FUSE_HOST_OPERATION_OK ) );
  Emulator *worker = [Emulator instance];
  [worker pause];
  NSArray *targets = [worker storageTargets];
  assert( targets && targets.count == ( inactive ? 0 : slave ? 2 : 1 ) );
  check_storage_menus( worker );
  for( int i = 0; i < ( slave ? 2 : 1 ); i++ ) {
    fuse_mass_storage_info *info = NULL;
    libspectrum_ide_unit unit = i ? LIBSPECTRUM_IDE_SLAVE : LIBSPECTRUM_IDE_MASTER;
    assert( fuse_host_copy_mass_storage_info( controller, unit, &info ) == FUSE_HOST_OPERATION_OK );
    assert( !!info->active == !inactive );
    if( inactive ) assert( !info->backing_name );
    else assert( info->backing_name && !strcmp( info->backing_name, i ? slave : master ) );
    fuse_mass_storage_info_free( info );
    if( inactive ) continue;
    NSDictionary *target = targets[i];
    assert( [target[@"controller"] isEqual:@(controller)] && [target[@"slot"] isEqual:@(i)] );
    assert( [worker changeStorage:target path:nil eject:NO] );
    assert( [worker changeStorage:target path:nil eject:YES] );
    assert( ![worker changeStorage:target path:nil eject:NO] );
    assert( [worker storageTargets][i][@"backing"] == [NSNull null] );
    check_storage_menus( worker );
    assert( [worker changeStorage:[worker storageTargets][i] path:@(i ? slave : master) eject:NO] );
    assert( [[worker storageTargets][i] isEqual:target] );
  }
  [worker unpause];
}

@interface Emulator (InputProbe)
- (void)drainInput;
@end

#if !COCOA_PINNED_SETTINGS
/* The release exposes the physical half-rows but not the fork's key lookup.
   Check the active-low matrix directly, excluding synthetic input. */
static int
keyboard_state( keyboard_key_name key )
{
  switch( key ) {
  case KEYBOARD_Caps:   return !( keyboard_return_values[0] & 1 );
  case KEYBOARD_a:      return !( keyboard_return_values[1] & 1 );
  case KEYBOARD_s:      return !( keyboard_return_values[1] & 2 );
  case KEYBOARD_q:      return !( keyboard_return_values[2] & 1 );
  case KEYBOARD_r:      return !( keyboard_return_values[2] & 8 );
  case KEYBOARD_1:      return !( keyboard_return_values[3] & 1 );
  case KEYBOARD_5:      return !( keyboard_return_values[3] & 16 );
  case KEYBOARD_Symbol: return !( keyboard_return_values[7] & 2 );
  case KEYBOARD_b:      return !( keyboard_return_values[7] & 16 );
  default: assert( 0 ); return 0;
  }
}
#endif

static void
check_keyboard( Emulator *worker )
{
  int recreated = settings_current.recreated_spectrum;
  int shifted = settings_current.keyboard_arrows_shifted;
  int joy = cocoa_adapter.joy_keyboard;
  settings_current.recreated_spectrum = 0;
  cocoa_set_keyboard_joystick( 0 );
  settings_current.keyboard_arrows_shifted = 1;
  [worker keyboardReleaseAll];

  /* Code zero is A, even when its translated character differs. */
  [worker keyChange:0 character:0 type:INPUT_EVENT_KEYPRESS];
  assert( !keyboard_state( KEYBOARD_a ) );
  [worker keyChange:0 character:'q' type:INPUT_EVENT_KEYPRESS];
  assert( keyboard_state( KEYBOARD_a ) );
  [worker keyChange:0 character:0 type:INPUT_EVENT_KEYRELEASE];
  assert( !keyboard_state( KEYBOARD_a ) );
  [worker keyChange:18 character:'1' type:INPUT_EVENT_KEYPRESS];
  [worker keyChange:83 character:'1' type:INPUT_EVENT_KEYPRESS];
  [worker keyChange:18 character:'1' type:INPUT_EVENT_KEYRELEASE];
  assert( keyboard_state( KEYBOARD_1 ) );
  [worker keyChange:83 character:'1' type:INPUT_EVENT_KEYRELEASE];
  assert( !keyboard_state( KEYBOARD_1 ) );

  [worker flagsChanged:NSEventModifierFlagControl | NSEventModifierFlagOption];
  [worker flagsChanged:NSEventModifierFlagOption];
  assert( keyboard_state( KEYBOARD_Symbol ) );
  [worker flagsChanged:NSEventModifierFlagShift];
  assert( keyboard_state( KEYBOARD_Caps ) && !keyboard_state( KEYBOARD_Symbol ) );
  [worker keyChange:43 character:'<' type:INPUT_EVENT_KEYPRESS];
  assert( keyboard_state( KEYBOARD_r ) && keyboard_state( KEYBOARD_Symbol ) && !keyboard_state( KEYBOARD_Caps ) );
  [worker flagsChanged:0];
  [worker keyChange:43 character:',' type:INPUT_EVENT_KEYRELEASE];
  assert( !keyboard_state( KEYBOARD_r ) && !keyboard_state( KEYBOARD_Symbol ) );
  /* Use an unmapped hardware code to exercise character fallback without
     changing the physical number-row mapping on shifted key presses. */
  static const struct { unichar symbol; int row, bit; } symbols[] = {
    { '@', 3, 2 }, { '%', 3, 16 }, { '^', 6, 16 }, { '&', 4, 16 },
    { '(', 4, 4 }, { '_', 4, 1 }, { '"', 5, 1 }, { '>', 2, 16 }, { '?', 0, 8 }
  };
  for( size_t i = 0; i < sizeof( symbols ) / sizeof( symbols[0] ); i++ ) {
    [worker keyChange:44 character:symbols[i].symbol type:INPUT_EVENT_KEYPRESS];
    assert( keyboard_state( KEYBOARD_Symbol ) );
    assert( !( keyboard_return_values[symbols[i].row] & symbols[i].bit ) );
    [worker keyChange:44 character:0 type:INPUT_EVENT_KEYRELEASE];
    assert( !keyboard_state( KEYBOARD_Symbol ) );
    assert( keyboard_return_values[symbols[i].row] & symbols[i].bit );
  }
  [worker keyChange:123 character:NSLeftArrowFunctionKey type:INPUT_EVENT_KEYPRESS];
  assert( keyboard_state( KEYBOARD_5 ) && keyboard_state( KEYBOARD_Caps ) );
  [worker flagsChanged:NSEventModifierFlagCommand];
  [worker keyChange:0 character:'a' type:INPUT_EVENT_KEYPRESS];
  assert( !keyboard_state( KEYBOARD_a ) && !keyboard_state( KEYBOARD_5 ) && !keyboard_state( KEYBOARD_Caps ) );
  [worker flagsChanged:0];
  [worker keyChange:0 character:'a' type:INPUT_EVENT_KEYRELEASE];

  /* Command must release the keyboard joystick without cancelling Fire
     from a separate physical joystick on the same interface. */
  int slot = settings_current.joystick_1_output;
  int output = settings_current.joystick_keyboard_output;
  int up = settings_current.joystick_keyboard_up;
  libspectrum_byte attached;
  settings_current.joystick_1_output = settings_current.joystick_keyboard_output = JOYSTICK_TYPE_KEMPSTON;
  settings_current.joystick_keyboard_up = INPUT_KEY_question;
  cocoa_set_keyboard_joystick( 1 );
  [worker keyChange:44 character:'?' type:INPUT_EVENT_KEYPRESS];
  assert( joystick_kempston_read( 0, &attached ) == 8 && !keyboard_state( KEYBOARD_Symbol ) );
  [worker keyChange:44 character:0 type:INPUT_EVENT_KEYRELEASE];
  assert( !joystick_kempston_read( 0, &attached ) );
  settings_current.joystick_keyboard_up = INPUT_KEY_q;
  assert( fuse_host_joystick_event( FUSE_HOST_JOYSTICK_1, FUSE_HOST_JOYSTICK_FIRE, 1 ) == FUSE_HOST_OPERATION_OK );
  [worker keyChange:12 character:'q' type:INPUT_EVENT_KEYPRESS];
  assert( !keyboard_state( KEYBOARD_q ) && joystick_kempston_read( 0, &attached ) == 0x18 );
  [worker flagsChanged:NSEventModifierFlagCommand];
  assert( joystick_kempston_read( 0, &attached ) == 0x10 );
  [worker flagsChanged:0];
  [worker keyboardReleaseAll];
  assert( !joystick_kempston_read( 0, &attached ) );
  cocoa_set_keyboard_joystick( 0 );
  [worker keyChange:12 character:'q' type:INPUT_EVENT_KEYPRESS];
  assert( keyboard_state( KEYBOARD_q ) && !joystick_kempston_read( 0, &attached ) );
  [worker keyChange:12 character:'q' type:INPUT_EVENT_KEYRELEASE];
  assert( settings_current.joystick_keyboard_output == JOYSTICK_TYPE_KEMPSTON );
  settings_current.joystick_keyboard_up = up;
  settings_current.joystick_1_output = slot;
  settings_current.joystick_keyboard_output = output;

  /* Acquiring and releasing the actual pointer is left to desktop tests. */
  [worker keyChange:53 character:27 type:INPUT_EVENT_KEYPRESS];
  assert( keyboard_state( KEYBOARD_1 ) && keyboard_state( KEYBOARD_Caps ) );
  [worker keyChange:53 character:27 type:INPUT_EVENT_KEYRELEASE];
  [worker keyChange:122 character:NSF1FunctionKey type:INPUT_EVENT_KEYPRESS];
  [worker keyChange:122 character:NSF1FunctionKey type:INPUT_EVENT_KEYRELEASE];
  assert( !keyboard_state( KEYBOARD_1 ) && !keyboard_state( KEYBOARD_Caps ) );

  fuse_engine_begin_operation();
  [worker keyChange:0 character:'a' type:INPUT_EVENT_KEYPRESS];
  [worker keyChange:11 character:'b' type:INPUT_EVENT_KEYPRESS];
  [worker keyChange:0 character:'a' type:INPUT_EVENT_KEYRELEASE];
  assert( !keyboard_state( KEYBOARD_a ) && !keyboard_state( KEYBOARD_b ) );
  fuse_engine_end_operation();
  [worker drainInput];
  assert( !keyboard_state( KEYBOARD_a ) && keyboard_state( KEYBOARD_b ) );
  fuse_engine_begin_operation();
  [worker keyChange:0 character:'a' type:INPUT_EVENT_KEYPRESS];
  [worker keyboardReleaseAll];
  [worker keyChange:1 character:'s' type:INPUT_EVENT_KEYPRESS];
  fuse_engine_end_operation();
  [worker drainInput];
  assert( !keyboard_state( KEYBOARD_a ) && !keyboard_state( KEYBOARD_b ) && keyboard_state( KEYBOARD_s ) );
  [worker keyboardReleaseAll];

  settings_current.recreated_spectrum = 1;
  [worker keyChange:43 character:0 type:INPUT_EVENT_KEYPRESS];
  [worker keyChange:43 character:0 type:INPUT_EVENT_KEYRELEASE];
  assert( keyboard_state( KEYBOARD_b ) );
  [worker keyChange:47 character:0 type:INPUT_EVENT_KEYPRESS];
  [worker keyChange:47 character:0 type:INPUT_EVENT_KEYRELEASE];
  assert( !keyboard_state( KEYBOARD_b ) );
  [worker flagsChanged:NSEventModifierFlagShift];
  [worker keyboardReleaseAll];
  [worker keyChange:0 character:0 type:INPUT_EVENT_KEYPRESS];
  assert( keyboard_state( KEYBOARD_1 ) && !keyboard_state( KEYBOARD_r ) );
  [worker flagsChanged:NSEventModifierFlagCommand];
  assert( !keyboard_state( KEYBOARD_1 ) );
  [worker keyboardReleaseAll];
  settings_current.recreated_spectrum = recreated;
  settings_current.keyboard_arrows_shifted = shifted;
  cocoa_set_keyboard_joystick( joy );
  fprintf( stderr, "worker keyboard: normal, composite, shortcuts, BUSY and Recreated passed\n" );
}

static void
check_mouse( Emulator *worker )
{
  int enabled = settings_current.kempston_mouse;
  int swapped = settings_current.mouse_swap_buttons;
  settings_current.kempston_mouse = 1;
  (void)periph_update();
  [worker keyboardReleaseAll];
  libspectrum_byte x = readport_internal( 0xfbdf ), y = readport_internal( 0xffdf );
  for( int swap = 0; swap < 2; swap++ ) {
    settings_current.mouse_swap_buttons = swap;
    [worker mouseRight:NO pressed:YES];
    assert( ( readport_internal( 0xfadf ) & 3 ) == ( swap ? 2 : 1 ) );
    [worker mouseRight:YES pressed:YES];
    assert( !( readport_internal( 0xfadf ) & 3 ) );
    [worker mouseRight:NO pressed:NO];
    assert( ( readport_internal( 0xfadf ) & 3 ) == ( swap ? 1 : 2 ) );
    [worker releaseMouseButtons];
    assert( ( readport_internal( 0xfadf ) & 3 ) == 3 );
  }
  fuse_engine_begin_operation();
  [worker mouseMotionX:-7 y:9];
  [worker mouseRight:YES pressed:YES];
  [worker keyChange:1 character:'s' type:INPUT_EVENT_KEYPRESS];
  [worker releaseMouseButtons];
  fuse_engine_end_operation();
  assert( readport_internal( 0xfbdf ) == x && !keyboard_state( KEYBOARD_s ) );
  [worker drainInput];
  assert( readport_internal( 0xfbdf ) == (libspectrum_byte)( x - 7 ) );
  assert( readport_internal( 0xffdf ) == (libspectrum_byte)( y - 9 ) );
  assert( ( readport_internal( 0xfadf ) & 3 ) == 3 && keyboard_state( KEYBOARD_s ) );
  [worker mouseRight:NO pressed:YES];
  [worker keyboardReleaseAll];
  assert( ( readport_internal( 0xfadf ) & 3 ) == 3 && !keyboard_state( KEYBOARD_s ) );
  assert( readport_internal( 0xfbdf ) == (libspectrum_byte)( x - 7 ) );
  settings_current.kempston_mouse = enabled;
  settings_current.mouse_swap_buttons = swapped;
  (void)periph_update();
  fprintf( stderr, "worker mouse: swapped buttons, relative motion, BUSY and focus passed\n" );
}

static void
check_gamepads( Emulator *worker )
{
  /* Keep the same owned strings. This probe changes only numeric bindings. */
  settings_info saved = settings_current;
  int savedKeyboard = cocoa_adapter.joy_keyboard;
  cocoa_pad_sample pads[2] = { 0 };
  libspectrum_byte attached;
  /* Exercise the real SDL getters with synthetic device state. */
  int16_t axes[] = { 1234, -2345, 32767 };
  uint8_t buttons[16] = { 0 };
  SDL_Joystick device = { .naxes = 3, .axes = axes, .nbuttons = 16, .buttons = buttons };
  buttons[0] = buttons[14] = buttons[15] = 1;
  cocoa_pad_sample sample = cocoa_joystick_sample( &device, 2, 0 );
  assert( sample.x == 32767 && sample.y == 1234 && sample.buttons == 0x4001 );
  sample = cocoa_joystick_sample( &device, -1, 3 );
  assert( !sample.x && !sample.y && sample.buttons == 0x4001 );
  sample = cocoa_joystick_sample( NULL, 0, 1 );
  assert( !sample.x && !sample.y && !sample.buttons );
  [worker keyboardReleaseAll];
  settings_current.recreated_spectrum = 0;
  cocoa_set_keyboard_joystick( 1 );
  settings_current.joystick_keyboard_up = INPUT_KEY_q;
  settings_current.joystick_keyboard_output = JOYSTICK_TYPE_KEMPSTON;
  settings_current.joystick_1_output = settings_current.joystick_2_output = JOYSTICK_TYPE_KEMPSTON;
  settings_current.joystick_1_fire_1 = KEYBOARD_JOYSTICK_FIRE;
  settings_current.joystick_1_fire_2 = KEYBOARD_MENU;
  settings_current.joystick_1_fire_15 = KEYBOARD_s;
  settings_current.joystick_2_fire_1 = KEYBOARD_JOYSTICK_FIRE;
  settings_current.joystick_2_fire_10 = KEYBOARD_s;

  pads[0] = (cocoa_pad_sample){ -16384, 16384, 0 };
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK );
  assert( !joystick_kempston_read( 0, &attached ) );
  pads[0] = (cocoa_pad_sample){ -16385, -16385, 3 };
  pads[1] = (cocoa_pad_sample){ 16385, 16385, 1 };
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK );
  assert( joystick_kempston_read( 0, &attached ) == 0x1f );
  pads[1] = (cocoa_pad_sample){ 0 };
  pads[0].buttons = 2;
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK );
  assert( joystick_kempston_read( 0, &attached ) == 0x1a );
  pads[0].buttons = 0;
  fuse_engine_begin_operation();
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_BUSY );
  fuse_engine_end_operation();
  assert( joystick_kempston_read( 0, &attached ) == 0x1a );
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK );
  assert( joystick_kempston_read( 0, &attached ) == 0x0a );

  /* The pad and keyboard joystick share Up. Release in both orders. */
  [worker keyChange:12 character:'q' type:INPUT_EVENT_KEYPRESS];
  pads[0] = (cocoa_pad_sample){ 0 };
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK );
  assert( joystick_kempston_read( 0, &attached ) == 0x08 );
  pads[0].y = -32768;
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK );
  [worker keyChange:12 character:'q' type:INPUT_EVENT_KEYRELEASE];
  assert( joystick_kempston_read( 0, &attached ) == 0x08 );
  cocoa_joystick_clear();
  assert( !joystick_kempston_read( 0, &attached ) );

  /* Two buttons plus a real key share one matrix bit until all release. */
  pads[0] = (cocoa_pad_sample){ 0, 0, 1u << 14 };
  pads[1].buttons = 1u << 9;
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK && keyboard_state( KEYBOARD_s ) );
  pads[0].buttons = 0;
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK && keyboard_state( KEYBOARD_s ) );
  [worker keyChange:1 character:'s' type:INPUT_EVENT_KEYPRESS];
  pads[1].buttons = 0;
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK && keyboard_state( KEYBOARD_s ) );
  [worker keyChange:1 character:'s' type:INPUT_EVENT_KEYRELEASE];
  assert( !keyboard_state( KEYBOARD_s ) );

  settings_current.joystick_1_output = JOYSTICK_TYPE_CURSOR;
  settings_current.joystick_2_output = JOYSTICK_TYPE_SINCLAIR_2;
  pads[0].x = -32768;
  pads[1].buttons = 1;
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK && keyboard_state( KEYBOARD_5 ) );
  pads[0].x = 0;
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK && keyboard_state( KEYBOARD_5 ) );
  [worker keyboardReleaseAll];
  assert( !keyboard_state( KEYBOARD_5 ) );
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK && keyboard_state( KEYBOARD_5 ) );
  cocoa_joystick_clear();
  assert( !keyboard_state( KEYBOARD_5 ) );
  settings_current.joystick_1_output = JOYSTICK_TYPE_TIMEX_1;
  settings_current.joystick_2_output = JOYSTICK_TYPE_FULLER;
  pads[0].buttons = 1;
  assert( cocoa_joystick_apply( pads ) == FUSE_HOST_OPERATION_OK );
  assert( joystick_timex_read( 0, 0 ) == 0x80 && joystick_fuller_read( 0, &attached ) == 0x7f );
  cocoa_joystick_clear();
  assert( !joystick_timex_read( 0, 0 ) && joystick_fuller_read( 0, &attached ) == 0xff );
  settings_current.recreated_spectrum = saved.recreated_spectrum;
  cocoa_set_keyboard_joystick( savedKeyboard );
  settings_current.joystick_keyboard_up = saved.joystick_keyboard_up;
  settings_current.joystick_keyboard_output = saved.joystick_keyboard_output;
  settings_current.joystick_1_output = saved.joystick_1_output;
  settings_current.joystick_2_output = saved.joystick_2_output;
  settings_current.joystick_1_fire_1 = saved.joystick_1_fire_1;
  settings_current.joystick_1_fire_2 = saved.joystick_1_fire_2;
  settings_current.joystick_1_fire_15 = saved.joystick_1_fire_15;
  settings_current.joystick_2_fire_1 = saved.joystick_2_fire_1;
  settings_current.joystick_2_fire_10 = saved.joystick_2_fire_10;
  fprintf( stderr, "worker gamepads: thresholds, aliases, BUSY, focus and remapping passed\n" );
}

@interface Emulator (MenuProbe)
- (void)publishRecordingStateIfNeeded;
- (void)publishMachineControlsIfNeeded;
@end

static void
count_nmi( gpointer data, gpointer count )
{
  if( ((event_t *)data)->type == z80_nmi_event ) ++*(int *)count;
}

static void
check_machine_buttons( Emulator *worker, BOOL didaktik, BOOL multiface )
{
  [worker publishMachineControlsIfNeeded];
  dispatch_sync( dispatch_get_main_queue(), ^{
    id<NSMenuItemValidation> controller = (id)[FuseController singleton];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
    item.tag = 174;
    assert( [controller validateMenuItem:item] == didaktik );
    item.tag = 175;
    assert( [controller validateMenuItem:item] == multiface );
  });
  int count = 0;
  [worker didaktik80Snap];
  [worker multifaceRedButton];
  if( multiface ) [worker multifaceRedButton]; /* Already latched. */
  event_foreach( count_nmi, &count );
  assert( count == didaktik + multiface );
  event_remove_type( z80_nmi_event );
  assert( [worker machineSnapshot] && !fuse_exiting );
}

static void
check_keyboard_modes( Emulator *worker )
{
  assert( !settings_current.recreated_spectrum && settings_current.keyboard_arrows_shifted );
  NSDictionary *before = [worker settingsSnapshot];
  [worker keyChange:123 character:NSLeftArrowFunctionKey type:INPUT_EVENT_KEYPRESS];
  assert( keyboard_state( KEYBOARD_5 ) && keyboard_state( KEYBOARD_Caps ) );
  NSDictionary *reply = [worker toggleKeyboardOption:@"keyboardarrowsshifted"];
  assert( [reply[@"values"][@"keyboardarrowsshifted"] isEqual:@NO] );
  assert( !keyboard_state( KEYBOARD_5 ) && !keyboard_state( KEYBOARD_Caps ) );
  [worker keyChange:123 character:0 type:INPUT_EVENT_KEYRELEASE];
  [worker keyChange:123 character:NSLeftArrowFunctionKey type:INPUT_EVENT_KEYPRESS];
  assert( keyboard_state( KEYBOARD_5 ) && !keyboard_state( KEYBOARD_Caps ) );
  [worker toggleKeyboardOption:@"keyboardarrowsshifted"];
  [worker toggleKeyboardOption:@"recreatedspectrum"];
  [worker keyChange:43 character:0 type:INPUT_EVENT_KEYPRESS];
  [worker keyChange:43 character:0 type:INPUT_EVENT_KEYRELEASE];
  assert( keyboard_state( KEYBOARD_b ) );
  [worker toggleKeyboardOption:@"recreatedspectrum"];
  assert( !keyboard_state( KEYBOARD_b ) );
  [worker keyChange:0 character:'a' type:INPUT_EVENT_KEYPRESS];
  assert( keyboard_state( KEYBOARD_a ) );
  [worker toggleKeyboardOption:@"keyboard"];
  assert( !keyboard_state( KEYBOARD_a ) && cocoa_adapter.joy_keyboard != [before[@"keyboard"] boolValue] );
  [worker toggleKeyboardOption:@"keyboard"];
  assert( ![worker toggleKeyboardOption:@"machine"] && [[worker settingsSnapshot] isEqual:before] );
  [worker nmi];
  int count = 0;
  event_foreach( count_nmi, &count );
  assert( count == 1 );
  event_remove_type( z80_nmi_event );
  fprintf( stderr, "host-controls: NMI and held keyboard mode changes passed\n" );
}

static void
check_recording_menus( Emulator *worker, RecordingState expected )
{
  assert( [worker recordingState] == ( RecordingReady | expected ) );
  [worker publishRecordingStateIfNeeded];
  dispatch_sync( dispatch_get_main_queue(), ^{
    id<NSMenuItemValidation> controller = (id)[FuseController singleton];
    BOOL active = !!( expected & RecordingRZXActive );
    BOOL editable = ( expected & RecordingRZXWriting ) && !( expected & RecordingCompetition );
    BOOL movie = !!( expected & RecordingMovieActive );
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
    for( NSNumber *tag in @[ @6, @7, @8, @9, @17, @18, @19, @170, @171, @172, @173 ] ) {
      item.tag = tag.integerValue;
      BOOL enabled = [controller validateMenuItem:item];
      switch( item.tag ) {
      case 6: case 7: case 8: assert( enabled == !active ); break;
      case 9: assert( enabled == active ); break;
      case 17: case 18: case 19: assert( enabled == editable ); break;
      case 170: assert( enabled == !movie ); break;
      case 171: assert( enabled == ( !movie && !active ) ); break;
      case 172:
        assert( [item.title isEqual:( expected & RecordingMoviePaused ) ? @"Resume" : @"Pause"] );
        assert( enabled == movie ); break;
      case 173: assert( enabled == movie ); break;
      }
    }
  });
}

static void
check_recording_commands( Emulator *worker )
{
  const char *path = "session.rzx";
  check_recording_menus( worker, 0 );
  [worker movieStartRecording:"missing/invalid.fmf"];
  check_recording_menus( worker, 0 );
  [worker movieStartRecording:"movie.fmf"];
  check_recording_menus( worker, RecordingMovieActive );
  [worker movieTogglePause];
  check_recording_menus( worker, RecordingMovieActive | RecordingMoviePaused );
  [worker movieStartRecording:"duplicate.fmf"];
  assert( ![NSFileManager.defaultManager fileExistsAtPath:@"duplicate.fmf"] );
  [worker movieTogglePause];
  check_recording_menus( worker, RecordingMovieActive );
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  [worker movieTogglePause];
  [worker movieStop];
  check_recording_menus( worker, 0 );
  NSData *movie = [NSData dataWithContentsOfFile:@"movie.fmf"];
  assert( movie.length > 7 && !memcmp( movie.bytes, "FMF_V1", 6 ) );

  assert( ![worker rzxStartRecording:path embedSnapshot:1] );
  check_recording_menus( worker, RecordingRZXWriting );
  assert( [worker rzxStartRecording:"duplicate.rzx" embedSnapshot:1] );
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  [worker rzxInsertSnap];
  size_t *points = NULL, count = 0;
  assert( fuse_host_copy_rzx_rollback_points( &points, &count ) == FUSE_HOST_OPERATION_OK );
  assert( count >= 2 );
  libspectrum_free( points );
  assert( ![worker rollbackSnapshot] );
  [worker pause];
  NSDictionary *old = [worker rollbackSnapshot];
  NSDictionary *current = [worker rollbackSnapshot];
  assert( old && current && ![worker rollbackTo:0 snapshot:old] );
  assert( ![worker rollbackTo:count snapshot:current] );
  assert( ![worker rollbackTo:0 snapshot:current] );
  current = [worker rollbackSnapshot];
  assert( ![worker rollbackTo:-1 snapshot:current] && ![worker rollbackTo:0 snapshot:current] );
  current = [worker rollbackSnapshot];
  [worker unpause];
  [worker pause];
  assert( ![worker rollbackTo:0 snapshot:current] );
  [worker unpause];
  libspectrum_word savedPC = z80.pc.w;
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  z80.pc.w = savedPC ^ 0x1234;
  [worker rzxRollback];
  assert( z80.pc.w == savedPC && ( [worker recordingState] & RecordingRZXWriting ) );
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  [worker rzxStop];
  check_recording_menus( worker, 0 );
  assert( ![worker rzxFinaliseRecording:path] );
  fuse_open_request request;
  assert( fuse_host_play_rzx( path, &request ) == FUSE_HOST_OPERATION_OK );
  check_recording_menus( worker, RecordingRZXPlayback );
  for( int i = 0; i < 10 && rzx_playback; i++ ) assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  check_recording_menus( worker, 0 );

  assert( fuse_host_play_rzx( path, &request ) == FUSE_HOST_OPERATION_OK );
  check_recording_menus( worker, RecordingRZXPlayback );
  [worker pause];
  assert( [worker resetMachineHard:NO] == FUSE_HOST_OPERATION_OK );
  check_recording_menus( worker, 0 );
  [worker unpause];

  /* An ordinal and identical timestamps do not identify a recording. */
  [worker pause];
  assert( ![worker rzxStartRecording:"first.rzx" embedSnapshot:1] );
  old = [worker rollbackSnapshot];
  [worker rzxStop];
  z80.pc.w = 0x8210;
  assert( ![worker rzxStartRecording:"second.rzx" embedSnapshot:1] );
  z80.pc.w = 0x8320;
  assert( ![worker rollbackTo:0 snapshot:old] && z80.pc.w == 0x8320 );
  current = [worker rollbackSnapshot];
  assert( [current[@"frames"] isEqual:old[@"frames"]] );
  assert( [worker rollbackTo:0 snapshot:current] && z80.pc.w == 0x8210 );
  assert( ![worker rollbackTo:0 snapshot:current] && rzx_recording );
  [worker rzxStop];
  [worker unpause];

  int competition = settings_current.competition_mode;
  settings_current.competition_mode = 1;
  assert( ![worker rzxStartRecording:"missing/competition.rzx" embedSnapshot:1] );
  check_recording_menus( worker, RecordingRZXWriting | RecordingCompetition );
  /* Pause before the next frame: the speed guard can independently end a
     competition recording on a fast test host. */
  NSUInteger first = inbox.count;
  [worker pause];
  assert( !rzx_recording && inbox.count > first );
  assert( [inbox[first][@"message"] containsString:@"Stopping competition mode"] );
  assert( [inbox.lastObject[@"message"] containsString:@"competition.rzx"] );
  NSUInteger after = inbox.count;
  [worker pause];
  assert( inbox.count == after );
  check_recording_menus( worker, 0 );
  [worker unpause];
  assert( fuse_run_frame() == FUSE_RUN_PAUSED );
  [worker unpause];
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  settings_current.competition_mode = competition;
  fprintf( stderr, "host-recording: movie, RZX, automatic end and competition pause passed\n" );
}

static void
check_tape_record_menu( NSString *title )
{
  dispatch_sync( dispatch_get_main_queue(), ^{
    NSMenuItem *item = [[FuseController singleton] valueForKey:@"tapeRecord"];
    assert( [item.title isEqual:title] );
  });
}

static void
check_disk_menus( Emulator *worker )
{
  NSDictionary *a = [worker diskSnapshot:0], *b = [worker diskSnapshot:1];
  [worker publishMediaMenusIfNeeded];
  dispatch_sync( dispatch_get_main_queue(), ^{
    FuseController *controller = [FuseController singleton];
    for( NSString *suffix in @[ @"A", @"B" ] ) {
      NSDictionary *drive = [suffix isEqual:@"A"] ? a : b;
      NSMenuItem *parent = [controller valueForKey:[@"disk" stringByAppendingString:suffix]];
      NSMenuItem *flip = [controller valueForKey:[@"diskFlip" stringByAppendingString:suffix]];
      NSMenuItem *wp = [controller valueForKey:[@"diskWp" stringByAppendingString:suffix]];
      assert( parent && flip && wp && parent.enabled == [drive[@"enabled"] boolValue] );
      BOOL loaded = parent.enabled && [drive[@"loaded"] boolValue];
      assert( [(id<NSMenuItemValidation>)controller validateMenuItem:flip] == loaded );
      assert( flip.state == ( loaded && [drive[@"flipped"] boolValue] ) );
      assert( wp.state == ( loaded && [drive[@"protected"] boolValue] ) );
    }
  });
}

static void
check_generic_disk( cocoa_startup_dispatch *dispatch, const char *mode )
{
  const char *path = getenv( "FUSE_TEST_DISK" );
  fuse_disk_controller controller;
  fuse_disk_drive_info *info = NULL;
  Emulator *worker = [Emulator instance];
  assert( ![worker diskSnapshot:-1] && ![worker diskSnapshot:2] );
  if( !strcmp( mode, "disk-inactive" ) ) {
    assert( [[worker diskSnapshot:0] isEqual:@{}] && [[worker diskSnapshot:1] isEqual:@{}] );
    check_disk_menus( worker );
    assert( cocoa_stage_launch_file( dispatch->actions, path ) == FUSE_HOST_OPERATION_INVALID_ARGUMENT );
    assert( cocoa_dispatch_startup( dispatch ) == FUSE_HOST_OPERATION_MEDIA_ERROR );
    assert( dispatch->actions->cursor == COCOA_START_PLUSD );
    return;
  }
  if( !strcmp( mode, "disk-plus3" ) ) {
    assert( fuse_host_select_machine( "plus3" ) == FUSE_HOST_OPERATION_OK );
    controller = FUSE_DISK_CONTROLLER_PLUS3;
  } else if( !strcmp( mode, "disk-beta128" ) ) controller = FUSE_DISK_CONTROLLER_BETA;
  else if( !strcmp( mode, "disk-plusd" ) ) controller = FUSE_DISK_CONTROLLER_PLUSD;
  else if( !strcmp( mode, "disk-disciple" ) ) controller = FUSE_DISK_CONTROLLER_DISCIPLE;
  else if( !strcmp( mode, "disk-didaktik80" ) ) controller = FUSE_DISK_CONTROLLER_DIDAKTIK;
  else controller = FUSE_DISK_CONTROLLER_OPUS;
  assert( cocoa_stage_launch_file( dispatch->actions, path ) == FUSE_HOST_OPERATION_OK );
  unsigned before = requests;
  assert( cocoa_dispatch_startup( dispatch ) == FUSE_HOST_OPERATION_OK );
  assert( fuse_host_copy_disk_drive_info( controller, 0, &info ) == FUSE_HOST_OPERATION_OK );
  assert( info->available && info->loaded && info->filename && !strcmp( info->filename, path ) );
  NSDictionary *a = [worker diskSnapshot:0], *b = [worker diskSnapshot:1];
  assert( [a[@"controller"] isEqual:@(controller)] && [a[@"name"] isEqual:@(info->name)] );
  assert( [a[@"enabled"] boolValue] && [a[@"loaded"] boolValue] );
  assert( b && ![b[@"loaded"] boolValue] );
  BOOL flipped = info->flipped, protected = info->write_protected;
  fuse_disk_drive_info_free( info );
  check_disk_menus( worker );
  [worker pause];
  [worker diskFlip:0 side:!flipped];
  [worker diskWriteProtect:0 protect:!protected];
  [worker unpause];
  NSDictionary *changed = [worker diskSnapshot:0];
  assert( [changed[@"flipped"] boolValue] != flipped );
  assert( [changed[@"protected"] boolValue] != protected );
  assert( [a[@"flipped"] boolValue] == flipped && [a[@"protected"] boolValue] == protected );
  assert( [[worker diskSnapshot:1] isEqual:b] );
  check_disk_menus( worker );
  if( controller == FUSE_DISK_CONTROLLER_BETA || controller == FUSE_DISK_CONTROLLER_PLUS3 )
    assert( requests > before ); /* The autoload hook reset the machine. */
}

static void
check_plus3( cocoa_startup_dispatch *dispatch, const char *mode )
{
  BOOL missing = !strcmp( mode, "plus3-missing" );
  fuse_disk_drive_info *info = NULL;
  const char *path = dispatch->actions->argument[COCOA_START_PLUS3];
  assert( path && cocoa_startup_destination( dispatch->actions, LIBSPECTRUM_CLASS_DISK_GENERIC ) == COCOA_START_COUNT );
  assert( cocoa_dispatch_startup( dispatch ) == ( missing ? FUSE_HOST_OPERATION_MEDIA_ERROR :
                                                            FUSE_HOST_OPERATION_OK ) );
  assert( !strcmp( machine_current->id, missing ? "48" : "plus3" ) );
  if( missing ) return;
  assert( cocoa_startup_destination( dispatch->actions, LIBSPECTRUM_CLASS_DISK_GENERIC ) == COCOA_START_PLUS3 );
  assert( fuse_host_copy_disk_drive_info( FUSE_DISK_CONTROLLER_PLUS3, 0, &info ) == FUSE_HOST_OPERATION_OK );
  assert( info->available && info->loaded && info->filename && !strcmp( info->filename, path ) );
  fuse_disk_drive_info_free( info );
}

static void
check_dock( cocoa_startup_dispatch *dispatch, const char *mode )
{
  BOOL missing = !strcmp( mode, "dock-missing" );
  BOOL timex = !strcmp( mode, "dock-ts" );
  fuse_cartridge_info *info = NULL;
  settings_info *actual = NULL;
  const char *path = dispatch->actions->argument[COCOA_START_DOCK];
  assert( path );
  NSDictionary *before = [[Emulator instance] machineSnapshot];
  if( timex ) assert( fuse_host_select_machine( "ts2068" ) == FUSE_HOST_OPERATION_OK );
  assert( cocoa_dispatch_startup( dispatch ) == ( missing ? FUSE_HOST_OPERATION_MEDIA_ERROR :
                                                            FUSE_HOST_OPERATION_OK ) );
  assert( fuse_host_copy_settings( &actual ) == FUSE_HOST_OPERATION_OK );
  assert( !strcmp( actual->start_machine, missing ? "48" : timex ? "ts2068" : "2068" ) );
  NSDictionary *current = [[Emulator instance] machineSnapshot];
  assert( [before[@"id"] isEqual:@"48"] );
  assert( [current[@"id"] isEqual:@(actual->start_machine)] );
  assert( [current[@"type"] intValue] == ( missing ? LIBSPECTRUM_MACHINE_48 :
    timex ? LIBSPECTRUM_MACHINE_TS2068 : LIBSPECTRUM_MACHINE_TC2068 ) );
  assert( !!( [current[@"capabilities"] unsignedLongLongValue] &
              LIBSPECTRUM_MACHINE_CAPABILITY_TIMEX_DOCK ) == !missing );
  fuse_host_free_settings( actual );
  assert( fuse_host_copy_cartridge_info( FUSE_CARTRIDGE_TIMEX_DOCK, &info ) == FUSE_HOST_OPERATION_OK );
  assert( !!info->available == !missing && !!info->loaded == !missing );
  if( !missing ) assert( info->filename && !strcmp( info->filename, path ) );
  fuse_cartridge_info_free( info );
  if( !missing ) {
    Emulator *worker = [Emulator instance];
    [worker pause];
    NSDictionary *pixels = [worker screenshotPixels];
    assert( [pixels[@"width"] intValue] == 640 && [pixels[@"height"] intValue] == 480 );
    assert( [pixels[@"rgb"] length] == 640 * 480 * 3 );
    NSUInteger messages = inbox.count;
    assert( ![worker screenshotScrWrite:"timex.mlt"] );
    assert( ![worker screenshotScrRead:"timex.mlt"] && inbox.count == messages );
    NSMutableData *image = [NSMutableData dataWithLength:12288];
    memset( image.mutableBytes, 0x5a, 6144 );
    memset( (unsigned char *)image.mutableBytes + 6144, 0x47, 6144 );
    assert( [image writeToFile:@"generic.MLT" atomically:YES] );
    [worker openFile:"generic.MLT"];
    /* Export reads the last rendered frame. While paused, inspect both
       Timex planes directly instead of round-tripping stale pixels. */
    assert( inbox.count == messages );
    assert( !memcmp( RAM[memory_current_screen], image.bytes, 6144 ) );
    assert( !memcmp( RAM[memory_current_screen] + ALTDFILE_OFFSET,
                     (const unsigned char *)image.bytes + 6144, 6144 ) );
    assert( [worker dckEject] == FUSE_HOST_OPERATION_OK );
    assert( [worker dckInsert:path] == FUSE_HOST_OPERATION_OK );
    [worker unpause];
  }
}

static void
check_microdrives( cocoa_startup_dispatch *dispatch, const char *mode )
{
  const char *path = dispatch->actions->argument[COCOA_START_MDR8];
  int occupied = !strcmp( mode, "mdr-full" ) ? 8 : !strcmp( mode, "mdr" );
  assert( path && !access( path, R_OK ) );
  for( int i = 0; i < occupied; i++ ) {
    fuse_media_decision_id id = 0;
    assert( fuse_host_new_microdrive( i, &id ) == FUSE_HOST_OPERATION_OK && !id );
  }
  assert( cocoa_dispatch_startup( dispatch ) == ( occupied == 1 ? FUSE_HOST_OPERATION_OK :
                                                                FUSE_HOST_OPERATION_MEDIA_ERROR ) );
  assert( !dispatch->request.id );
  for( int i = 0; i < 8; i++ ) {
    fuse_microdrive_info *info = NULL;
    assert( fuse_host_copy_microdrive_info( i, &info ) == FUSE_HOST_OPERATION_OK );
    assert( !!info->available == !!occupied );
    assert( !!info->inserted == ( i < occupied || ( occupied == 1 && i == 1 ) ) );
    if( occupied == 1 && i == 1 ) assert( info->filename && !strcmp( info->filename, path ) );
    else assert( !info->filename );
    fuse_microdrive_info_free( info );
  }
  if( occupied == 1 ) {
    Emulator *worker = [Emulator instance];
    [worker pause];
    fuse_microdrive_info *before = NULL, *after = NULL;
    assert( fuse_host_copy_microdrive_info( 1, &before ) == FUSE_HOST_OPERATION_OK );
    [worker if1MdrWriteProtect:!before->write_protected inDrive:1];
    [worker if1MdrCartSave:1 saveAs:NO];
    assert( fuse_host_copy_microdrive_info( 1, &after ) == FUSE_HOST_OPERATION_OK );
    assert( !after->modified && after->write_protected != before->write_protected );
    fuse_microdrive_info_free( before );
    fuse_microdrive_info_free( after );
    [worker unpause];
  }
}

static void
check_tape( size_t blocks, int autoload )
{
  fuse_tape_info *info = NULL;
  assert( fuse_host_copy_tape_info( &info ) == FUSE_HOST_OPERATION_OK );
  assert( info && info->block_count == blocks );
  fuse_tape_info_free( info );
  assert( !!phantom_typist_is_active() == autoload );
}

static void
check_replay_panel( const char *mode, BOOL prompt, fuse_host_operation_result result )
{
  BOOL cancel = !strcmp( mode, "replay-panel-cancel" );
  assert( ![NSThread isMainThread] && strcmp( mode, "replay-panel-quit" ) );
  assert( prompt == !!strcmp( mode, "replay-panel-quiet" ) );
  assert( panel_count == 1 && mapping_count == ( prompt && !cancel ? 2 : 0 ) );
  assert( !!rzx_playback == !cancel );
  assert( result == ( cancel ? FUSE_HOST_OPERATION_CANCELLED : FUSE_HOST_OPERATION_OK ) );
  if( !cancel ) {
    settings_info *actual = NULL;
    assert( fuse_host_copy_settings( &actual ) == FUSE_HOST_OPERATION_OK );
    assert( actual->joystick_1_output == ( prompt ? JOYSTICK_TYPE_KEMPSTON : JOYSTICK_TYPE_NONE ) );
    assert( actual->joystick_keyboard_output == ( prompt ? JOYSTICK_TYPE_SINCLAIR_1 : JOYSTICK_TYPE_NONE ) );
    fuse_host_free_settings( actual );
  }
}

static void
check_replay( cocoa_startup_dispatch *dispatch, const char *mode )
{
  cocoa_startup_actions *actions = dispatch->actions;
  const char *snapshot = getenv( "FUSE_TEST_SNAPSHOT" );
  fuse_host_operation_result result = cocoa_dispatch_startup( dispatch );
  int mappings = 0;
  assert( result == FUSE_HOST_OPERATION_NEEDS_DECISION && actions->cursor == COCOA_START_PLAYBACK );
  assert( actions->ignored[COCOA_START_RECORD] && !rzx_recording && !rzx_playback );
  /* The host owns the pending recording, even while the chooser is open. */
  assert( !unlink( actions->argument[COCOA_START_PLAYBACK] ) );
  if( strcmp( mode, "replay-embedded" ) ) {
    fuse_media_decision_id id = dispatch->request.id;
    assert( id && dispatch->request.question == FUSE_OPEN_RZX_EXTERNAL_SNAPSHOT );
    assert( fuse_run_frame() == FUSE_RUN_NEEDS_DECISION );
    assert( cocoa_answer_startup_joystick( dispatch, id, NULL ) == FUSE_HOST_OPERATION_STALE );
    assert( cocoa_answer_startup_rzx_snapshot( dispatch, id, "" ) == FUSE_HOST_OPERATION_INVALID_ARGUMENT );
    assert( dispatch->request.id == id && actions->pending == id );
    if( !strcmp( mode, "replay-cancel" ) ) snapshot = NULL;
    if( !strcmp( mode, "replay-missing" ) ) snapshot = "missing.szx";
    result = cocoa_answer_startup_rzx_snapshot( dispatch, id, snapshot );
    assert( cocoa_answer_startup_rzx_snapshot( dispatch, id, NULL ) == FUSE_HOST_OPERATION_STALE );
    if( strcmp( mode, "replay-external" ) ) {
      assert( result == ( snapshot ? FUSE_HOST_OPERATION_MEDIA_ERROR : FUSE_HOST_OPERATION_CANCELLED ) );
      assert( !actions->pending && !dispatch->request.id && !rzx_playback );
      assert( cocoa_dispatch_startup( dispatch ) == result && !rzx_recording );
      return;
    }
  }
  while( result == FUSE_HOST_OPERATION_NEEDS_DECISION ) {
    fuse_media_decision_id id = dispatch->request.id;
    assert( ++mappings <= 2 && dispatch->request.question == FUSE_OPEN_MAP_JOYSTICK );
    assert( !rzx_playback && fuse_run_frame() == FUSE_RUN_NEEDS_DECISION );
    assert( cocoa_answer_startup_rzx_snapshot( dispatch, id, snapshot ) == FUSE_HOST_OPERATION_STALE );
    result = cocoa_answer_startup_joystick( dispatch, id, NULL );
  }
  assert( mappings == 2 && result == FUSE_HOST_OPERATION_OK && actions->cursor == COCOA_START_COUNT );
  assert( rzx_playback && !rzx_recording && !dispatch->request.id );
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED && rzx_playback );
  assert( fuse_host_stop_rzx() == FUSE_HOST_OPERATION_OK && !rzx_playback );
  assert( access( getenv( "FUSE_TEST_RECORDING" ), F_OK ) != 0 );
}

static void
check_startup_actions( cocoa_startup_dispatch *dispatch )
{
  cocoa_startup_actions *actions = dispatch->actions;
  int answers = 0;
  const char *path = actions->argument[COCOA_START_SNAPSHOT];
  Emulator *worker = [Emulator instance];
  NSDictionary *original = [worker machineSnapshot];
  double interval = [[worker valueForKey:@"timerInterval"] doubleValue];
  assert( fabs( 0.5 / interval - [original[@"processorSpeed"] doubleValue] /
                [original[@"tstatesPerFrame"] doubleValue] ) < 0.001 );
  int pauses = fuse_emulation_paused;
  fuse_host_operation_result result = cocoa_dispatch_startup( dispatch );
  assert( result == FUSE_HOST_OPERATION_NEEDS_DECISION );
  assert( path && actions->cursor == COCOA_START_SNAPSHOT );
  if( actions->argument[COCOA_START_PLUS3] ) {
    fuse_disk_drive_info *info = NULL;
    assert( !strcmp( machine_current->id, "plus3" ) && requests == 5 ); /* Selection only, no autoload reset. */
    double changed = [[worker valueForKey:@"timerInterval"] doubleValue];
    assert( changed != interval && fuse_emulation_paused == pauses );
    assert( fabs( 0.5 / changed - (double)machine_current->timings.processor_speed /
                  machine_current->timings.tstates_per_frame ) < 0.001 );
    assert( fuse_host_copy_disk_drive_info( FUSE_DISK_CONTROLLER_PLUS3, 0, &info ) == FUSE_HOST_OPERATION_OK );
    assert( info->loaded && !strcmp( info->filename, actions->argument[COCOA_START_PLUS3] ) );
    fuse_disk_drive_info_free( info );
  }
  while( actions->pending ) {
    fuse_media_decision_id id = dispatch->request.id;
    fuse_host_joystick invalid = (fuse_host_joystick)99;
    assert( ++answers <= 2 && dispatch->request.question == FUSE_OPEN_MAP_JOYSTICK );
    assert( cocoa_answer_startup_joystick( dispatch, id, &invalid ) == FUSE_HOST_OPERATION_INVALID_ARGUMENT );
    assert( cocoa_dispatch_startup( dispatch ) == FUSE_HOST_OPERATION_NEEDS_DECISION );
    assert( dispatch->request.id == id && actions->pending == id );
    assert( !cocoa_begin_startup_action( actions ) );
    assert( cocoa_stage_launch_file( actions, path ) == FUSE_HOST_OPERATION_BUSY );
    assert( fuse_run_frame() == FUSE_RUN_NEEDS_DECISION );
    assert( access( getenv( "FUSE_TEST_RECORDING" ), F_OK ) != 0 );
    /* Test-only choice: decline each mapping, not the snapshot. */
    result = cocoa_answer_startup_joystick( dispatch, id, NULL );
    assert( cocoa_answer_startup_joystick( dispatch, id, NULL ) == FUSE_HOST_OPERATION_STALE );
  }
  assert( answers == 2 && result == FUSE_HOST_OPERATION_OK );
  if( actions->argument[COCOA_START_PLUS3] ) {
    /* The 48K snapshot implicitly replaces the +3 without a Settings edit. */
    assert( [original[@"id"] isEqual:@"48"] && [[worker machineSnapshot] isEqual:original] );
    assert( [[worker valueForKey:@"timerInterval"] doubleValue] == interval );
    assert( fuse_emulation_paused == pauses );
    fprintf( stderr, "host-video: snapshot restored 48K timing after +3 selection\n" );
  }
  if( actions->argument[COCOA_START_TAPE] ) check_tape( 1, 0 );
  path = actions->argument[COCOA_START_RECORD];
  assert( path && !dispatch->request.id && cocoa_dispatch_startup( dispatch ) == FUSE_HOST_OPERATION_OK );
  assert( !cocoa_begin_startup_action( actions ) && actions->cursor == COCOA_START_COUNT );
  assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
  assert( fuse_host_stop_rzx() == FUSE_HOST_OPERATION_OK && !access( path, F_OK ) );
}

int
probe_host_rom_init( int argc, char **argv )
{
  const char *mode = getenv( "FUSE_ROM_PROBE" );
  __block settings_info native = { 0 };
  settings_info host = { 0 }, restored = { 0 }, *copy;
  fuse_host_resources resources = { &provider, acquire_rom };
  assert( mode && ![NSThread isMainThread] );
  BOOL custom = !strcmp( mode, "custom" );
  BOOL missing = !strcmp( mode, "missing" );
  BOOL optional = !strcmp( mode, "optional" );
  BOOL saved = !strcmp( mode, "saved" );
  BOOL guarded = !strcmp( mode, "guarded" );
  BOOL invalid = !strcmp( mode, "invalid-machine" );
  BOOL reset_failure = !strcmp( mode, "reset-failure" );
  BOOL terminal = !strcmp( mode, "runtime-failure" ) || reset_failure;
  BOOL breakpoint = strstr( mode, "-breakpoint" ) != NULL;
  BOOL quit = !strncmp( mode, "quit-", 5 );
  BOOL autosave = terminal || quit || !strncmp( mode, "autosave", 8 );
  resource_path = ( missing || optional || saved || guarded || terminal ) ?
    NSFileManager.defaultManager.currentDirectoryPath : NSBundle.mainBundle.resourcePath;
  inbox = [NSMutableArray array];
  [[Emulator instance] beginHostSessionWithInbox:inbox receive:^(NSArray *batch) {
    receive_diagnostics( batch );
  }];
  provider = cocoa_host_rom_provider( resource_path.fileSystemRepresentation, inbox );
  settings_defaults( &native );
  native.autosave_settings = 1;
  dispatch_sync( dispatch_get_main_queue(), ^{
    assert( !cocoa_read_preferences( &native, NSUserDefaults.standardUserDefaults ) );
  });
  assert( native.autosave_settings && native.emulation_speed == 109 );
  int explicit_machine;
  int first_arg = cocoa_parse_launch_options( &native, argc, argv, &explicit_machine );
  BOOL launch_path = !strcmp( mode, "launch-path" );
  assert( first_arg == argc - launch_path && explicit_machine == !saved );
  assert( !strcmp( native.start_machine, saved ? "128" : "48" ) );
  BOOL sides = !strncmp( mode, "sides-", 6 );
  assert( !native.sound && native.autosave_settings == autosave );
  BOOL replacement = !strncmp( mode, "dirty-", 6 );
  BOOL closing = !strncmp( mode, "close-tape-", 11 );
  BOOL swapping = !strncmp( mode, "swap-", 5 );
  assert( !!native.confirm_actions == ( ( ( swapping || quit ) && !strstr( mode, "-quiet" ) ) || replacement ||
                                        ( closing && strcmp( mode, "close-tape-quiet" ) ) ||
                                        ( sides && strcmp( mode, "sides-quiet" ) ) ) );
  assert( native.emulation_speed == 117 );
  BOOL mdr = !strcmp( mode, "mdr" ) || !strcmp( mode, "mdr-full" ) || !strncmp( mode, "swap-mdr-", 9 ) || !strncmp( mode, "quit-mdr-", 9 );
  BOOL endpoints = !strncmp( mode, "endpoints", 9 );
  native.interface1 = optional || guarded || mdr || endpoints;
  BOOL fixture = !strcmp( mode, "snapshot-fixture" ) || !strcmp( mode, "external-fixture" );
  BOOL replay = !strncmp( mode, "replay-", 7 );
  BOOL startup = launch_path || !strcmp( mode, "startup-actions" ) || !strcmp( mode, "plus3-snapshot" );
  BOOL document = !strcmp( mode, "document-open" );
  BOOL interactive = !strncmp( mode, "interactive-", 12 );
  if( fixture || replay || startup || document || interactive ) {
    native.joystick_1_output = fixture ? JOYSTICK_TYPE_KEMPSTON : JOYSTICK_TYPE_NONE;
    native.joystick_2_output = fixture ? JOYSTICK_TYPE_SINCLAIR_1 : JOYSTICK_TYPE_NONE;
    native.joystick_keyboard_output = JOYSTICK_TYPE_NONE;
    native.joy_kempston = 0;
  }
  if( startup ) {
    assert( native.snapshot && !strcmp( native.snapshot, launch_path ? "overridden.szx" :
                                      getenv( "FUSE_TEST_SNAPSHOT" ) ) );
    assert( native.record_file && !strcmp( native.record_file, getenv( "FUSE_TEST_RECORDING" ) ) );
  }
  if( custom || !strcmp( mode, "bad-size" ) )
    settings_set_string( settings_get_rom_setting( &native, 1, 0 ), getenv( "FUSE_ROM_OVERRIDE" ) );
  if( missing || optional ) {
    /* Negative controls: prove why preflight must precede preparation. */
    assert( !cocoa_copy_rom_settings( &host, &native, 1 ) );
  } else {
    cocoa_rom_preflight report;
    NSMutableArray *disabled = [NSMutableArray array];
    assert( !cocoa_preflight_host_roms( &provider, &native, explicit_machine, &host, &report, disabled ) );
    assert( report.used_48 == saved && !strcmp( host.start_machine, "48" ) );
    if( saved ) {
      assert( !strcmp( native.start_machine, "128" ) );
      assert( !strcmp( report.missing_bank, "128-1.rom" ) );
    }
    assert( disabled.count == (guarded ? 1 : 0) );
    if( guarded ) {
      assert( [disabled.firstObject isEqual:@"interface1"] );
      assert( native.interface1 && !host.interface1 );
    }
  }
  cocoa_startup_actions actions = cocoa_extract_startup_actions( &host );
  cocoa_startup_dispatch dispatch = { &actions, native.embed_snapshot, { 0 } };
  if( startup ) assert( native.snapshot && native.record_file && !host.snapshot && !host.record_file );
  if( invalid ) settings_set_string( &host.start_machine, "probe-unknown" );
  assert( !inbox.count );
  cocoa_prepare_typist( &host, &cocoa_adapter );
  fuse_init_result result = cocoa_prepare_host( &host, &resources, inbox );
  assert( ui_mouse_present == ( result == FUSE_INIT_READY ) );
  if( result == FUSE_INIT_FAILED ) {
    NSString *expected = invalid ? @"probe-unknown" : optional ? @"if1-2.rom" : @"48.rom";
    assert( inbox.count == 1 && [inbox.firstObject[@"message"] containsString:expected] );
  }
  cocoa_deliver_host_diagnostics( inbox, ^(NSArray *batch) { receive_diagnostics( batch ); } );
  settings_free( &host );
  assert( acquired == released );
  if( invalid ) {
    assert( result == FUSE_INIT_FAILED && !requests );
  } else if( optional ) {
    /* A missing optional bank currently consumes the only preparation too. */
    assert( result == FUSE_INIT_FAILED && requests == 2 && acquired == 1 );
  } else if( missing ) {
    assert( result == FUSE_INIT_FAILED && requests == 1 && !acquired );
  } else {
    BOOL disk = !strncmp( mode, "disk-", 5 );
    BOOL disk_bank = disk && strcmp( mode, "disk-plus3" ) && strcmp( mode, "disk-inactive" );
    BOOL multiface = !strcmp( mode, "multiface" );
    assert( result == FUSE_INIT_READY && requests == ( mdr || endpoints || disk_bank || multiface ? 2 : 1 ) && acquired == requests );
    assert( !!memory_custom_rom() == custom );
    assert( fuse_host_copy_settings( &copy ) == FUSE_HOST_OPERATION_OK );
    assert( !cocoa_copy_rom_settings( &restored, copy, 0 ) );
    fuse_host_free_settings( copy );
    assert( restored.autosave_settings == autosave && restored.emulation_speed == 117 );
    assert( !restored.debugger_command );
    assert( !strcmp( *settings_get_rom_setting( &restored, 1, 0 ), *settings_get_rom_setting( &native, 1, 0 ) ) );
    assert( !strcmp( restored.start_machine, "48" ) && !!restored.interface1 == ( mdr || endpoints ) );
    if( endpoints ) check_endpoints( &dispatch, !strcmp( mode, "endpoints-missing" ) );
    if( !strncmp( mode, "mdr", 3 ) ) check_microdrives( &dispatch, mode );
    if( !strncmp( mode, "dock", 4 ) ) check_dock( &dispatch, mode );
    if( !startup && !strncmp( mode, "plus3", 5 ) ) check_plus3( &dispatch, mode );
    if( !strcmp( mode, "trdos" ) ) {
      fuse_disk_drive_info *info = NULL;
      assert( cocoa_dispatch_startup( &dispatch ) == FUSE_HOST_OPERATION_OK );
      assert( !strcmp( machine_current->id, "scorpion" ) );
      assert( fuse_host_copy_disk_drive_info( FUSE_DISK_CONTROLLER_BETA, 0, &info ) == FUSE_HOST_OPERATION_OK );
      assert( info->loaded && !strcmp( info->filename, native.betadisk_file ) );
      fuse_disk_drive_info_free( info );
    }
    if( disk ) check_generic_disk( &dispatch, mode );
    if( multiface || !strcmp( mode, "disk-didaktik80" ) )
      check_machine_buttons( [Emulator instance], !multiface, multiface );
    if( !strncmp( mode, "storage-", 8 ) ) check_storage( &dispatch, mode + 8 );
    if( !strcmp( mode, "if2" ) ) {
      fuse_cartridge_info *info = NULL;
      libspectrum_byte byte;
      assert( cocoa_dispatch_startup( &dispatch ) == FUSE_HOST_OPERATION_OK );
      assert( fuse_host_copy_cartridge_info( FUSE_CARTRIDGE_INTERFACE2, &info ) == FUSE_HOST_OPERATION_OK );
      assert( info->loaded && info->filename && !strcmp( info->filename, native.if2_file ) );
      fuse_cartridge_info_free( info );
      assert( fuse_host_copy_memory( 0x3fff, 1, &byte ) == FUSE_HOST_OPERATION_OK && byte == 0x52 );
      Emulator *worker = [Emulator instance];
      [worker pause];
      assert( [worker if2Eject] == FUSE_HOST_OPERATION_OK );
      assert( [worker if2Insert:native.if2_file] == FUSE_HOST_OPERATION_OK );
      [worker unpause];
    }
    if( !strcmp( mode, "bundled" ) ) {
      /* Exercise the real Settings worker boundary, not a hand-encoded edit. */
      Emulator *worker = [Emulator instance];
      NSString *override = @( getenv( "FUSE_ROM_OVERRIDE" ) );
      libspectrum_byte original, byte;
      [worker pause];
      check_machine_buttons( worker, NO, NO );
      check_keyboard( worker );
      check_keyboard_modes( worker );
      check_gamepads( worker );
      check_mouse( worker );
      NSDictionary *opening = [worker settingsSnapshot];
      assert( [opening[@"rom480"] isEqual:@"48.rom"] );
      assert( [opening[@"graphicsfilter"] isEqual:@"normal"] && current_scaler == SCALER_NORMAL );
      /* Framebuffer installation is synchronous. A change must install once,
         and selecting the active filter must not replace the framebuffer. */
      SEL install = @selector(applyFramebufferWithValue:);
      Method method = class_getInstanceMethod( EmulationSessionController.class, install );
      IMP originalInstall = method_getImplementation( method );
      __block unsigned installs = 0;
      IMP observer = imp_implementationWithBlock( ^(id session, NSValue *framebuffer) {
        assert( [NSThread isMainThread] );
        installs++;
        ((void (*)(id, SEL, NSValue *))originalInstall)( session, install, framebuffer );
      } );
      method_setImplementation( method, observer );
      for( NSString *mode in @[ @"tv2x", @"tv2x", @"paltv3x", @"normal" ] ) {
        unsigned expected = installs + ![@(scaler_id( current_scaler )) isEqual:mode];
        NSDictionary *selection = [worker submitSettings:@{ @"graphicsfilter": mode }];
        assert( [selection[@"result"] intValue] == FUSE_HOST_OPERATION_OK );
        assert( current_scaler < SCALER_NUM && [@(scaler_id( current_scaler )) isEqual:mode] );
        assert( [selection[@"values"][@"graphicsfilter"] isEqual:mode] );
        assert( [[worker settingsSnapshot][@"graphicsfilter"] isEqual:mode] );
        assert( installs == expected );
      }
      method_setImplementation( method, originalInstall );
      imp_removeBlock( observer );
      fprintf( stderr, "host-video: scaler selection, framebuffer installs and readback passed\n" );
      /* Disabled is projected to Cocoa, never submitted as a host mode.
         Re-enabling must restore either value of the independent switch. */
      for( NSNumber *requested in @[ @NO, @YES ] ) {
        NSDictionary *disabled = [worker submitSettings:@{ @"phantomtypistmode": @"Disabled",
                                                          @"autoload": requested }];
        assert( [disabled[@"result"] intValue] == FUSE_HOST_OPERATION_OK );
        assert( [disabled[@"values"][@"phantomtypistmode"] isEqual:@"Disabled"] );
        assert( !settings_current.auto_load && !strcmp( settings_current.phantom_typist_mode, "Auto" ) );
        assert( [[worker settingsSnapshot][@"autoload"] isEqual:requested] );
        NSDictionary *enabled = [worker submitSettings:@{ @"phantomtypistmode": @"Keyword" }];
        assert( [enabled[@"values"][@"phantomtypistmode"] isEqual:@"Keyword"] );
        assert( settings_current.auto_load == requested.boolValue );
      }
      [worker submitSettings:@{ @"phantomtypistmode": opening[@"phantomtypistmode"],
                                @"autoload": opening[@"autoload"] }];
      assert( [[worker settingsSnapshot] isEqual:opening] );
      assert( fuse_host_copy_memory( 0x3fff, 1, &original ) == FUSE_HOST_OPERATION_OK );
      NSDictionary *reply = [worker submitSettings:@{ @"rom480": override }];
      assert( [reply[@"result"] intValue] == FUSE_HOST_OPERATION_OK );
      assert( [reply[@"values"][@"rom480"] isEqual:override] );
      assert( [reply[@"values"][@"rom1280"] isEqual:opening[@"rom1280"]] );
      assert( [[worker settingsSnapshot][@"rom480"] isEqual:override] );
      assert( fuse_host_copy_memory( 0x3fff, 1, &byte ) == FUSE_HOST_OPERATION_OK && byte == original );
      assert( requests == 1 && !memory_custom_rom() );
      NSString *path = [NSFileManager.defaultManager.currentDirectoryPath
                         stringByAppendingPathComponent:@"mémoire.bin"];
      NSData *input = [NSData dataWithBytes:"AB" length:2];
      assert( [input writeToFile:path atomically:YES] );
      assert( [worker transferBinary:path start:0xfffe length:2 load:YES] );
      assert( ![worker transferBinary:path start:0xfffd length:3 load:YES] );
      assert( ![worker transferBinary:path start:0xffff length:2 load:NO] );
      assert( ![worker transferBinary:path start:0 length:0 load:YES] );
      assert( [worker transferBinary:path start:0xffff length:1 load:NO] );
      assert( [[NSData dataWithContentsOfFile:path] isEqual:[NSData dataWithBytes:"B" length:1]] );
      assert( fuse_host_add_custom_pok_trainer( 8, 0xffff, 256 ) == FUSE_HOST_OPERATION_OK );
      NSArray *rows = [worker trainerSnapshot];
      assert( rows.count == 1 && [rows[0][@"asksValue"] boolValue] );
      uint64_t generation = [rows[0][@"generation"] unsignedLongLongValue];
      assert( ![worker setTrainer:0 generation:generation enabled:YES value:256] );
      assert( [worker setTrainer:0 generation:generation enabled:YES value:255] );
      assert( ![rows[0][@"active"] boolValue] && [[worker trainerSnapshot][0][@"active"] boolValue] );
      assert( fuse_host_copy_memory( 0xffff, 1, &byte ) == FUSE_HOST_OPERATION_OK && byte == 255 );
      assert( [worker setTrainer:0 generation:generation enabled:NO value:-1] );
      assert( fuse_host_copy_memory( 0xffff, 1, &byte ) == FUSE_HOST_OPERATION_OK && byte == 'B' );
      NSDictionary *baseline = [worker pokeFinder:PokeFinderOpen value:0];
      assert( [baseline[@"count"] integerValue] > 20 && ![baseline[@"locations"] count] );
      assert( [worker pokeFinder:PokeFinderExact value:1] );
      assert( [[worker pokeFinder:PokeFinderExact value:2][@"count"] isEqual:@0] );
      assert( [worker resetMachineHard:YES] == FUSE_HOST_OPERATION_OK );
      assert( ![worker setTrainer:0 generation:generation enabled:YES value:1] );
      assert( [rows[0][@"trainer"] length] );
      /* A stale command cannot apply to the replacement RAM. Only reopening
         starts a fresh search, even if the old search had zero matches. */
      assert( ![worker pokeFinder:PokeFinderIncremented value:0] );
      assert( ![worker watchPokeBank:2 offset:0x1000] );
      assert( [[worker pokeFinder:PokeFinderOpen value:0] isEqual:baseline] );
      assert( requests == 2 && acquired == 2 && released == 2 && memory_custom_rom() );
      assert( fuse_host_copy_memory( 0x3fff, 1, &byte ) == FUSE_HOST_OPERATION_OK && byte == (original ^ 1) );
      reply = [worker submitSettings:@{ @"rom480": @"" }];
      assert( [reply[@"values"] isEqual:opening] && requests == 2 );
      assert( fuse_host_reset( FUSE_HOST_RESET_HARD ) == FUSE_HOST_OPERATION_OK );
      assert( requests == 3 && released == 3 && !memory_custom_rom() );
      assert( fuse_host_copy_memory( 0x3fff, 1, &byte ) == FUSE_HOST_OPERATION_OK && byte == original );
      [worker unpause];
      assert( ![worker trainerSnapshot] && ![worker transferBinary:path start:0 length:1 load:NO] );
    }
    settings_free( &restored );
    if( fixture ) {
      BOOL embedded = !strcmp( mode, "snapshot-fixture" );
      if( !embedded ) assert( fuse_host_save_snapshot_file( getenv( "FUSE_TEST_SNAPSHOT" ) ) == FUSE_HOST_OPERATION_OK );
      assert( fuse_host_start_rzx_recording( getenv( "FUSE_TEST_REPLAY" ), embedded ) == FUSE_HOST_OPERATION_OK );
      for( int i = 0; i < 5; i++ ) assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
      assert( fuse_host_stop_rzx() == FUSE_HOST_OPERATION_OK );
    }
    if( quit ) {
      cocoa_discard_startup_actions( &actions );
      settings_free( &native );
      check_quit( [Emulator instance], mode );
      return 0;
    }
    if( interactive ) {
      cocoa_discard_startup_actions( &actions );
      settings_free( &native );
      if( !strcmp( mode, "interactive-bookmark" ) ) check_bookmark_panel( [Emulator instance] );
      else check_interactive_open( [Emulator instance], mode );
      return 0;
    }
    if( swapping ) {
      cocoa_discard_startup_actions( &actions );
      settings_free( &native );
      check_runtime_change( [Emulator instance], mode );
      return 0;
    }
    if( closing ) {
      Emulator *worker = [Emulator instance];
      prepare_dirty_media( YES );
      BOOL clean = !!strstr( mode, "-clean" );
      if( clean ) tape_modified = 0;
      cocoa_discard_startup_actions( &actions );
      settings_free( &native );
      dispatch_async( dispatch_get_main_queue(), ^{
        EmulationSessionController *session = [EmulationSessionController instance];
        BOOL nested = !!strstr( mode, "-cancel" );
        if( nested ) [session pause];
        previousRecents = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"] ?: @[];
        [(FuseController *)NSApp.delegate tape_clear:nil];
        /* The command has returned; the main-queue question is still queued. */
        assert( !save_questions && !close_panels );
        __block uint64_t identifier;
        [session submitMediaDecision:^BOOL{
          identifier = [[worker valueForKey:@"pendingMediaID"] unsignedLongLongValue];
          assert( !!identifier == !clean );
          if( !clean ) {
            assert( ![worker answerMedia:identifier + 1 question:RuntimeTapeSave choice:FUSE_MEDIA_DECISION_DISCARD path:nil merge:NO] );
            assert( ![worker answerMedia:identifier question:RuntimeTapeSave choice:FUSE_MEDIA_DECISION_SAVE path:nil merge:NO] );
            [worker checkMediaChangedForClose];
            assert( ![worker valueForKey:@"quitPreferences"] && [worker tapeOpen:"missing.tap"] );
            assert( tape_modified && ![worker runWorkerFrame:YES budget:0] );
          }
          return NO;
        }];
        dispatch_async( dispatch_get_main_queue(), ^{
          if( strstr( mode, "-quit" ) ) return;
          assert( save_questions == ( !clean && !strstr( mode, "-quiet" ) ) );
          assert( close_panels == !!( strstr( mode, "-panel" ) || strstr( mode, "-save" ) || strstr( mode, "-failure" ) ) );
          [session submitMediaDecision:^BOOL{
            BOOL kept = strstr( mode, "-cancel" ) || strstr( mode, "-panel" ) || strstr( mode, "-failure" );
            assert( ![[worker valueForKey:@"decisionPending"] boolValue] );
            assert( ![[worker valueForKey:@"pendingMediaID"] unsignedLongLongValue] );
            assert( [[worker tapeSnapshot][@"rows"] count] == ( kept ? 2 : 0 ) );
            assert( !!tape_modified == kept && [[worker valueForKey:@"isPaused"] intValue] == nested );
            assert( ![worker answerMedia:identifier question:RuntimeTapeSave choice:FUSE_MEDIA_DECISION_DISCARD path:nil merge:NO] );
            if( nested ) [worker unpause];
            assert( [worker runWorkerFrame:YES budget:0] );
            fprintf( stderr, "host-rom-engine: %s passed (runtime close)\n", mode );
            [worker stop];
            return NO;
          }];
        });
      });
      return 0;
    }
    if( sides || replacement || !strncmp( mode, "replay-panel", 12 ) ) {
      if( replacement ) prepare_dirty_media( strstr( mode, "-tape-" ) != NULL );
      BOOL dirty = sides && ( !strcmp( mode, "sides-save" ) || !strcmp( mode, "sides-discard" ) ||
                              !strcmp( mode, "sides-cancel" ) || !strcmp( mode, "sides-failure" ) );
      if( dirty ) {
        fuse_media_decision_id id = 0;
        assert( fuse_host_select_machine( "plus3" ) == FUSE_HOST_OPERATION_OK );
        if( !strcmp( mode, "sides-save" ) ) {
          fuse_open_request request;
          const char *target = getenv( "FUSE_TEST_SAVE" );
          assert( fuse_host_insert_disk_file( FUSE_DISK_CONTROLLER_PLUS3, 0, target, &request ) == FUSE_HOST_OPERATION_OK );
          assert( !unlink( target ) ); /* Save must recreate the retained backing file. */
        } else {
          assert( fuse_host_new_disk( FUSE_DISK_CONTROLLER_PLUS3, 0, &id ) == FUSE_HOST_OPERATION_OK );
        }
        disk_drive_find( FUSE_DISK_CONTROLLER_PLUS3, 0 )->fdd->disk.dirty = 1;
      }
      Emulator *worker = [Emulator instance];
      BOOL prompt = native.joy_prompt;
      assert( cocoa_dispatch_startup( &dispatch ) == FUSE_HOST_OPERATION_NEEDS_DECISION );
      assert( fuse_run_frame() == FUSE_RUN_NEEDS_DECISION );
      BOOL parked = [worker parkStartup:&dispatch prompt:prompt completion:^( fuse_host_operation_result status ) {
        if( replacement ) {
          check_dirty_media( mode, status );
        } else if( sides ) {
          BOOL cancel = !strcmp( mode, "sides-cancel" );
          const disk_drive_info_t *drive = disk_drive_find( FUSE_DISK_CONTROLLER_PLUS3, 0 );
          BOOL failure = !strcmp( mode, "sides-failure" );
          assert( status == ( cancel ? FUSE_HOST_OPERATION_CANCELLED : failure ? FUSE_HOST_OPERATION_MEDIA_ERROR : FUSE_HOST_OPERATION_OK ) );
          assert( save_questions == dirty && merge_questions == ( !cancel && !failure && strcmp( mode, "sides-quiet" ) ) );
          assert( drive->fdd->loaded );
          if( cancel || failure ) assert( drive->fdd->disk.dirty && !drive->fdd->disk.filename );
          else assert( drive->fdd->disk.sides == ( !strcmp( mode, "sides-only" ) ? 1 : 2 ) );
          if( !failure ) assert( !access( getenv( "FUSE_TEST_SAVE" ), F_OK ) == !strcmp( mode, "sides-save" ) );
        } else {
          check_replay_panel( mode, prompt, status );
        }
        /* Completion still runs inside the final reply. Only a subsequent
           worker turn may execute, including after a cancelled replay. */
        assert( ![worker runWorkerFrame:YES budget:0] );
        CFRunLoopPerformBlock( CFRunLoopGetCurrent(), kCFRunLoopDefaultMode, ^{
          assert( [worker runWorkerFrame:YES budget:0] );
          if( replay && status == FUSE_HOST_OPERATION_OK ) {
            assert( rzx_playback && fuse_host_stop_rzx() == FUSE_HOST_OPERATION_OK );
          }
          assert( acquired == released );
          fprintf( stderr, "host-rom-engine: %s passed (worker resumed)\n", mode );
          [worker stop];
          CFRunLoopStop( CFRunLoopGetCurrent() );
        } );
      }];
      assert( parked && !dispatch.actions && !actions.pending && !actions.argument[COCOA_START_PLAYBACK] );
      settings_free( &native );
      return 0; /* Return to the real scheduler, not a probe wait loop. */
    }
    if( replay ) check_replay( &dispatch, mode );
    if( launch_path ) {
      char *path = strdup( argv[first_arg] );
      assert( cocoa_stage_launch_file( &actions, path ) == FUSE_HOST_OPERATION_OK );
      free( path );
      assert( !strcmp( actions.argument[COCOA_START_SNAPSHOT], getenv( "FUSE_TEST_SNAPSHOT" ) ) );
      assert( !strcmp( native.snapshot, "overridden.szx" ) );
    }
    if( document || !strcmp( mode, "document-empty" ) ) {
      assert( !native.snapshot && !!native.record_file == document );
      if( document ) assert( native.joy_prompt && !native.auto_load );
      Emulator *worker = [Emulator instance];
      BOOL parked = [worker parkStartup:&dispatch prompt:native.joy_prompt completion:^( fuse_host_operation_result status ) {
        assert( status == FUSE_HOST_OPERATION_OK && mapping_count == ( document ? 2 : 0 ) );
        assert( !!rzx_recording == document );
        check_tape( 0, 0 );
        if( document ) assert( fuse_host_stop_rzx() == FUSE_HOST_OPERATION_OK );
        dispatch_async( dispatch_get_main_queue(), ^{
          FuseController *delegate = (FuseController *)NSApp.delegate;
          [delegate finishHostLaunch];
          assert( ![delegate takeHostLaunchFilesEndingCapture:YES] );
          /* Successful Open now publishes history asynchronously. */
          dispatch_async( dispatch_get_main_queue(), ^{
            NSArray *recent = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"];
            if( document ) assert( [recent.firstObject isEqual:@(getenv( "FUSE_TEST_LATE" ))] );
            else assert( !recent.count );
          } );
          [[EmulationSessionController instance] submitMediaDecision:^BOOL{
            check_tape( document ? 1 : 0, 0 );
            assert( [worker runWorkerFrame:YES budget:0] && acquired == released );
            fprintf( stderr, "host-rom-engine: %s passed (AppKit handoff)\n", mode );
            [worker stop];
            return YES;
          }];
        } );
      }];
      assert( parked && !dispatch.actions );
      settings_free( &native );
      return 0;
    }
    if( startup ) check_startup_actions( &dispatch );
    if( !strcmp( mode, "tape-alone" ) ) {
      assert( cocoa_dispatch_startup( &dispatch ) == FUSE_HOST_OPERATION_OK );
      check_tape( 1, 1 );
      Emulator *worker = [Emulator instance];
      NSDictionary *first = [worker tapeSnapshot];
      unsigned long generation = [first[@"generation"] unsignedLongValue];
      assert( [first[@"rows"] count] == 1 && ![worker selectTapeBlock:-1 generation:generation] );
      [worker tapeTogglePlay];
      assert( [[worker tapeSnapshot][@"playing"] boolValue] );
      [worker tapeTogglePlay];
      assert( ![[worker tapeSnapshot][@"playing"] boolValue] );
      [worker tapeRewind];
      assert( [worker selectTapeBlock:0 generation:generation] );
      fuse_media_decision_id request = 0;
      assert( fuse_host_request_tape_eject( &request ) == FUSE_HOST_OPERATION_OK && !request );
      assert( ![[worker tapeSnapshot][@"rows"] count] );
      assert( fuse_host_insert_tape_file( "block.tap", &request ) == FUSE_HOST_OPERATION_OK );
      assert( ![worker selectTapeBlock:0 generation:generation] );
      assert( [first[@"rows"] count] == 1 );
      [worker pause];
      [worker pause];
      assert( ![worker tapeWrite:"copy.tap"] );
      assert( [[NSData dataWithContentsOfFile:@"block.tap"] isEqual:[NSData dataWithContentsOfFile:@"copy.tap"]] );
      NSUInteger messages = inbox.count;
      assert( ![worker screenshotScrWrite:"mono.mlt"] );
      assert( ![worker screenshotScrRead:"mono.mlt"] );
      assert( inbox.count == messages + 1 );
      assert( [inbox[messages][@"level"] intValue] == FUSE_DIAGNOSTIC_INFO );
      assert( [inbox[messages][@"message"] isEqual:@"The file contained a MLT high-colour screen, loaded as mono"] );
      [inbox removeObjectAtIndex:messages];
      fprintf( stderr, "host-screen: verified 48K MLT mono diagnostic before delivery\n" );
      NSString *directory = NSFileManager.defaultManager.currentDirectoryPath;
      NSString *valid = [directory stringByAppendingPathComponent:@"Screen.SCR"];
      NSString *invalid = [directory stringByAppendingPathComponent:@"Invalid.scr"];
      assert( ![worker screenshotScrWrite:valid.fileSystemRepresentation] );
      assert( [@"short" writeToFile:invalid atomically:YES encoding:NSUTF8StringEncoding error:NULL] );
      assert( ![worker rzxStartRecording:"screen.rzx" embedSnapshot:1] );
      [worker openFile:valid.fileSystemRepresentation];
      assert( !rzx_recording && inbox.count == messages );
      [worker openFile:invalid.fileSystemRepresentation];
      assert( inbox.count == messages + 1 && [inbox.lastObject[@"level"] intValue] == FUSE_DIAGNOSTIC_ERROR );
      [inbox removeLastObject];
      dispatch_sync( dispatch_get_main_queue(), ^{
        NSArray *recent = [NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"];
        assert( [recent.firstObject isEqual:valid] && ![recent containsObject:invalid] );
      } );
      assert( [worker screenshotScrRead:"block.tap"] );
      assert( [worker screenshotScrWrite:"missing/test.scr"] && [worker snapshotWrite:"missing/test.szx"] );
      assert( settings_current.tape_traps );
      [worker tapeToggleRecord];
      assert( ![[worker tapeSnapshot][@"recording"] boolValue] );
      assert( ![[worker submitSettings:@{ @"tapetraps": @NO }][@"values"][@"tapetraps"] boolValue] );
      /* Drain startup and Settings invalidations before testing recording. */
      [worker publishMediaMenusIfNeeded];
      check_tape_record_menu( @"Record" );
      [worker tapeToggleRecord];
      assert( [[worker tapeSnapshot][@"recording"] boolValue] );
      /* The real notification must defer publication to the worker turn. */
      check_tape_record_menu( @"Record" );
      [worker publishMediaMenusIfNeeded];
      check_tape_record_menu( @"Stop Recording" );
      /* Legacy paths and conflicting flags are not authoritative. */
      assert( !ui_menu_item_set_active( "/Media/Tape/Record Stop", 0 ) );
      assert( !ui_menu_item_set_active( "unrelated", 1 ) );
      [worker publishMediaMenusIfNeeded];
      check_tape_record_menu( @"Stop Recording" );
      assert( !ui_get_save_filename( "Fuse - Write Tape" ) );
      assert( [worker tapeWrite:"missing/test.tzx"] );
      assert( ![[worker tapeSnapshot][@"recording"] boolValue] );
      [worker publishMediaMenusIfNeeded];
      check_tape_record_menu( @"Record" );
      [worker unpause];
      assert( ![worker tapeWrite:"copy.tzx"] );
      [worker unpause];
      assert( [worker tapeWrite:"unpaused.tzx"] );
      fprintf( stderr, "host-tape: stale selection, deck controls and file failures passed\n" );
    } else if( !strcmp( mode, "tape-failure" ) ) {
      assert( cocoa_dispatch_startup( &dispatch ) == FUSE_HOST_OPERATION_MEDIA_ERROR );
      NSUInteger errors = inbox.count;
      assert( errors && actions.cursor == COCOA_START_TAPE );
      assert( cocoa_dispatch_startup( &dispatch ) == FUSE_HOST_OPERATION_MEDIA_ERROR );
      assert( inbox.count == errors && access( getenv( "FUSE_TEST_RECORDING" ), F_OK ) != 0 );
      check_tape( 0, 0 );
    }
    if( custom ) {
      libspectrum_snap *snap = libspectrum_snap_alloc();
      assert( !snapshot_copy_to( snap ) && libspectrum_snap_custom_rom( snap ) );
      assert( !snapshot_copy_from( snap ) );
      assert( !libspectrum_snap_free( snap ) );
      assert( requests == 1 && memory_custom_rom() );
    }
    if( breakpoint ) {
      assert( actions.argument[COCOA_START_DEBUGGER] && z80.pc.w == 0 );
      assert( cocoa_dispatch_startup( &dispatch ) == FUSE_HOST_OPERATION_OK && z80.pc.w == 0 );
      assert( !cocoa_begin_startup_action( &actions ) && actions.cursor == COCOA_START_COUNT );
    } else {
      assert( fuse_run_frame() == FUSE_RUN_COMPLETED );
    }
    if( !strcmp( mode, "diagnostics" ) ) {
      check_profile_write_failure();
      check_recording_commands( [Emulator instance] );
      /* Leave the last real runtime diagnostic for the shutdown drain. */
      fuse_open_request request;
      assert( fuse_host_open_file( "missing-probe.tap", &request ) == FUSE_HOST_OPERATION_MEDIA_ERROR );
      assert( !request.id && inbox.count );
    }
  }
  assert( acquired == released );
  cocoa_discard_startup_actions( &actions );
  settings_free( &native );
  if( result != FUSE_INIT_READY ) {
    fuse_exiting = 1;
  } else if( breakpoint ) {
    Emulator *worker = [Emulator instance];
    [worker pause];
    NSDictionary *reply = [worker submitSettings:@{ @"speed": @129 }];
    assert( [reply[@"values"][@"speed"] intValue] == 129 );
    [worker unpause];
    assert( !fuse_exiting );
    assert( ![worker runWorkerFrame:autosave budget:autosave ? 0 : 512] && fuse_exiting );
    assert( fuse_host_copy_settings( &copy ) == FUSE_HOST_OPERATION_EXITING && !copy );
  } else if( reset_failure ) {
    Emulator *worker = [Emulator instance];
    [worker pause];
    assert( [NSFileManager.defaultManager removeItemAtPath:@"48.rom" error:NULL] );
    assert( [worker resetMachineHard:YES] == FUSE_HOST_OPERATION_FAILED );
    assert( ![worker machineSnapshot] && !inbox.count );
    [worker stop];
  } else if( terminal ) {
    Emulator *worker = [Emulator instance];
    [worker pause];
    NSDictionary *reply = [worker submitSettings:@{ @"machine": @"128", @"speed": @147 }];
    assert( [reply[@"result"] intValue] == FUSE_HOST_OPERATION_FAILED );
    assert( !reply[@"values"] && [reply[@"message"] containsString:@"128-0.rom"] );
    assert( !inbox.count );
    [worker stop];
  } else if( !strcmp( mode, "autosave-debugger" ) ) {
    Emulator *worker = [Emulator instance];
    [worker cocoaBreak];
    assert( ![worker runWorkerFrame:YES budget:0] && !fuse_exiting );
    /* First park invalidates the old generation, then publishes generation 2. */
    [worker submitDebuggerCommand:@"exit 0" generation:2 top:0];
  } else {
    [[Emulator instance] stop];
  }
  assert( fuse_exiting );
  fprintf( stderr, "host-rom-engine: %s passed (%u requests, %u releases)\n",
           mode, requests, released );
  return 0;
}
