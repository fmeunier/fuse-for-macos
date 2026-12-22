/* Linked only into the isolated test app by test_worker_execution.py. */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "../models/PokeFinderCommand.h"
#import "../models/RecordingState.h"
#import "../content_arrays/CAMachines.h"

#include <assert.h>
#include <math.h>

extern NSArray *cocoa_machine_ids( void );
extern NSArray *cocoa_machine_names( void );
extern BOOL cocoa_video_machine_is_timex_enabled( const char *machine );
extern unsigned int spectrum_get_frame_count( void );
extern int tape_present( void );
extern int fuse_host_copy_memory( size_t start, size_t length, unsigned char *buffer );
extern unsigned char keyboard_return_values[8];
extern unsigned char readport_internal( unsigned short port );
extern int fuse_host_add_custom_pok_trainer( size_t bank, size_t address, int value );

@protocol ScreenDocumentController <NSApplicationDelegate>
- (void)openRecent:(id)sender;
@end

@interface PreferencesController : NSWindowController
- (void)selectPrefPanel:(NSToolbarItem *)item;
- (void)chooseROMFile:(id)sender;
- (void)chooseFile:(id)sender;
@end
@interface JoystickConfigurationContainerView : NSView
- (NSDictionary *)defaultsValues;
- (void)configureForTargetNumber:(NSNumber *)target xAxis:(NSNumber *)x yAxis:(NSNumber *)y
                     fireValues:(NSArray *)buttons;
@end
@interface JoystickConfigurationController : NSWindowController
- (void)showWindow:(id)sender draftStore:(NSUserDefaults *)store;
- (void)apply:(id)sender;
- (void)cancel:(id)sender;
@end
@interface PokeFinderContainerView : NSView
@property(copy) void (^searchHandler)(NSInteger);
@property(copy) void (^resetHandler)(void);
@property(copy) void (^incrementHandler)(void);
@property(copy) void (^decrementHandler)(void);
@property(copy) void (^breakpointHandler)(NSInteger, NSInteger);
@property(copy) void (^closeHandler)(void);
@end
@interface EmulationSessionController : NSObject
+ (instancetype)instance;
- (void)cocoaBreak;
- (void)resetMachineHard:(BOOL)hard;
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;
- (void)mouseMoved:(NSEvent *)event;
- (void)mouseDown:(NSEvent *)event;
- (void)mouseUp:(NSEvent *)event;
- (void)rightMouseDown:(NSEvent *)event;
- (void)otherMouseDown:(NSEvent *)event;
- (void)otherMouseUp:(NSEvent *)event;
- (void)enterFullscreenMouse;
- (void)releaseMouse;
- (void)setMouseEnabled:(BOOL)enabled;
- (void)pause;
- (void)unpause;
- (RecordingState)recordingState;
- (void)movieStartRecording:(const char *)filename;
- (void)movieTogglePause;
- (void)movieStop;
- (int)rzxStartRecording:(const char *)filename embedSnapshot:(int)flag;
- (void)rzxInsertSnap;
- (void)rzxStop;
- (NSDictionary *)settingsSnapshot;
- (NSData *)mappedMemorySnapshot;
- (BOOL)transferBinary:(NSString *)path start:(NSUInteger)start length:(NSUInteger)length load:(BOOL)load;
- (NSArray *)trainerSnapshot;
- (NSDictionary *)pokeFinder:(PokeFinderCommand)command value:(NSInteger)value;
- (BOOL)watchPokeBank:(NSInteger)bank offset:(NSInteger)offset;
- (NSDictionary *)machineSnapshot;
- (int)tapeOpen:(const char *)path;
- (void)tapeRewind;
- (int)tapeWrite:(const char *)path;
- (void)tapeClear;
- (int)snapshotWrite:(const char *)path;
- (int)screenshotScrWrite:(const char *)path;
- (int)screenshotScrRead:(const char *)path;
- (void)screenshotWrite:(const char *)path;
@end
@interface DebuggerController : NSWindowController
+ (instancetype)singleton;
- (void)debugger_cmd_evaluate:(id)sender;
- (void)debugger_done_step:(id)sender;
- (void)debugger_done_continue:(id)sender;
@end

/* Sample only on the core owner, after a successful turn. Deliver values,
   never emulator objects, to the main thread. */
static BOOL (*runTurn)(id, SEL, BOOL, unsigned long);
static unsigned int phase;
static BOOL audio;
static BOOL quitting;
static BOOL earlyBreak, failureProbe, finderProbe;
static int failureStage, failureAlerts;
static BOOL finderFallback, finderInvalid, finderFatal, finderScreen, finderMLT;
static unsigned finderAlerts;

static NSModalResponse
answer_finder_alert( NSAlert *alert, SEL selector )
{
  assert( [NSThread isMainThread] && ++finderAlerts == 1 );
  fprintf( stderr, "execution: Finder diagnostic: %s\n", alert.informativeText.UTF8String );
  if( finderFatal ) {
    assert( alert.alertStyle == NSAlertStyleCritical && [alert.informativeText containsString:@"48.rom"] );
  } else if( finderMLT ) {
    assert( alert.alertStyle == NSAlertStyleInformational );
    assert( [alert.informativeText containsString:@"MLT high-colour screen, loaded as mono"] );
  } else if( finderFallback ) {
    assert( alert.alertStyle == NSAlertStyleWarning );
    assert( [alert.informativeText containsString:@"128-0.rom"] );
    assert( [alert.informativeText containsString:@"interface1"] );
  } else {
    assert( finderInvalid && alert.alertStyle == NSAlertStyleCritical );
    assert( [alert.informativeText containsString:@"Unsupported.bin"] );
  }
  return NSAlertFirstButtonReturn;
}

static NSWindow *
emulator_window( void )
{
  for( NSWindow *window in NSApp.windows )
    if( [window.frameAutosaveName isEqual:@"MainWindow"] ) return window;
  return nil;
}

static void
check_joystick_draft( NSUserDefaults *store )
{
  JoystickConfigurationController *panel = [[JoystickConfigurationController alloc] init];
  NSButton *sender = [NSButton new];
  sender.tag = 2;
  NSUserDefaults *shared = [NSUserDefaults standardUserDefaults];
  NSInteger original = [shared integerForKey:@"joy2x"];
  NSInteger initial = [store integerForKey:@"joy2x"];
  NSInteger changed = initial == 0 ? 1 : 0;
  for( int pass = 0; pass < 2; pass++ ) {
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.15 repeats:NO block:^(NSTimer *timer) {
      JoystickConfigurationContainerView *editor = [panel valueForKey:@"containerView"];
      NSDictionary *values = [editor defaultsValues];
      assert( [values[@"joy2x"] integerValue] == ( pass ? changed : initial ) );
      NSMutableArray *buttons = [NSMutableArray array];
      for( int i = 1; i <= 15; i++ )
        [buttons addObject:values[[NSString stringWithFormat:@"joystick2fire%d", i]]];
      [editor configureForTargetNumber:@2 xAxis:@(pass ? initial : changed)
                                 yAxis:values[@"joy2y"] fireValues:buttons];
      if( pass ) [panel cancel:nil];
      else [panel apply:nil];
    }];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
    [panel showWindow:sender draftStore:store];
    assert( [store integerForKey:@"joy2x"] == changed );
    assert( [shared integerForKey:@"joy2x"] == original );
  }
  [store setInteger:initial forKey:@"joy2x"];
  fprintf( stderr, "execution: nested joystick draft Apply and Cancel passed\n" );
}

/* Run last: an approved switch to a missing ROM consumes the engine. */
static NSModalResponse
answer_failure_alert( NSAlert *alert, SEL selector )
{
  assert( [NSThread isMainThread] && !NSApp.modalWindow );
  fprintf( stderr, "execution: failure alert %d: %s %s\n", failureStage,
           alert.messageText.UTF8String, alert.informativeText.UTF8String );
  failureAlerts++;
  if( failureStage == 1 ) {
    assert( failureAlerts == 1 && [alert.messageText containsString:@"printer output"] );
    assert( [alert.informativeText containsString:@"text printout disabled"] );
  } else {
    assert( failureStage == 3 && failureAlerts == 2 );
    assert( [alert.informativeText containsString:@"will quit"] );
    assert( [alert.informativeText containsString:@"missing-test.rom"] ||
            [alert.informativeText containsString:@"128-0.rom"] );
    assert( [alert.buttons.firstObject.title isEqual:@"Quit"] );
    quitting = YES;
    fprintf( stderr, "execution: terminal Settings failure passed\n" );
  }
  return NSAlertFirstButtonReturn;
}

static void
check_settings_failures( void )
{
  PreferencesController *prefs = [[PreferencesController alloc] init];
  NSUserDefaults *shared = NSUserDefaults.standardUserDefaults;
  NSString *machine = [shared stringForKey:@"machine"];
  NSString *missing = [NSFileManager.defaultManager.currentDirectoryPath
    stringByAppendingPathComponent:@"missing-test.rom"];
  NSString *badOutput = [missing stringByAppendingPathComponent:@"printer.txt"];
  assert( ![NSFileManager.defaultManager fileExistsAtPath:missing] );
  method_setImplementation( class_getInstanceMethod( NSAlert.class, @selector(runModal) ),
                            (IMP)answer_failure_alert );
  for( int stage = 0; stage <= 3; stage++ ) {
    failureStage = stage;
    NSTimer *close = [NSTimer timerWithTimeInterval:0.2 repeats:NO block:^(NSTimer *timer) {
      NSUserDefaults *store = [prefs valueForKeyPath:@"draft.store"];
      NSArray *rows = [prefs valueForKey:@"machineRoms"];
      NSMutableDictionary *row = nil;
      for( NSMutableDictionary *entry in rows ) {
        if( [entry[@"default_rom0"] isEqual:@"128-0.rom"] ) row = entry;
      }
      assert( row );
      if( !stage ) {
        row[@"rom0"] = missing;
      } else {
        assert( [row[@"rom0"] isEqual:missing] );
        if( stage == 1 ) {
          [store setObject:badOutput forKey:@"textfile"];
          [store setInteger:113 forKey:@"speed"];
        } else if( stage == 2 ) {
          assert( [[store stringForKey:@"textfile"] isEqual:badOutput] );
          assert( [store integerForKey:@"speed"] == 113 );
          [store setObject:@"" forKey:@"textfile"];
        } else {
          assert( ![store stringForKey:@"textfile"].length );
          [store setObject:@"128" forKey:@"machine"];
          [store setInteger:147 forKey:@"speed"];
        }
      }
      [prefs.window performClose:nil];
    }];
    [[NSRunLoop currentRunLoop] addTimer:close forMode:NSModalPanelRunLoopMode];
    [prefs showWindow:nil];
    assert( [[shared stringForKey:@"machine"] isEqual:machine] );
    assert( [[shared stringForKey:@"rom1280"] isEqual:missing] );
    if( stage ) assert( [shared integerForKey:@"speed"] == 113 );
    if( stage == 1 ) assert( [[shared stringForKey:@"textfile"] isEqual:badOutput] );
    if( stage == 2 ) fprintf( stderr, "execution: ROM-only and printer readback passed\n" );
  }
}

static BOOL approveChange;
static int questions;

static NSModalResponse
answer_settings_alert( NSAlert *alert, SEL selector )
{
  fprintf( stderr, "execution: Settings alert: %s %s\n", alert.messageText.UTF8String,
           alert.informativeText.UTF8String );
  assert( [NSThread isMainThread] && !NSApp.modalWindow );
  assert( [alert.messageText isEqual:@"Reset the Spectrum?"] );
  assert( [alert.buttons.firstObject.title isEqual:@"Cancel"] );
  questions++;
  return approveChange ? NSAlertSecondButtonReturn : NSAlertFirstButtonReturn;
}

static void
check_settings_choosers( PreferencesController *prefs )
{
  [NSApp activateIgnoringOtherApps:YES];
  for( int rom = 1; rom >= 0; rom-- ) {
    __block int stage = 0;
    __block NSString *original;
    __block NSDictionary *row;
    NSTimer *test = [NSTimer timerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *timer) {
      NSWindow *window = prefs.window;
      NSUserDefaults *store = [prefs valueForKeyPath:@"draft.store"];
      if( !stage ) {
        [prefs selectPrefPanel:window.toolbar.items[rom ? 5 : 2]];
        NSArrayController *rows = [prefs valueForKey:@"machineRomsController"];
        [rows setSelectionIndex:0];
        row = rows.selectedObjects.firstObject;
        assert( row );
        original = rom ? row[@"rom0"] : [store stringForKey:@"graphicsfile"];
        NSButton *sender = [[NSButton alloc] init];
        sender.tag = 0;
        stage = 1;
        if( rom ) [prefs chooseROMFile:sender];
        else [prefs chooseFile:sender];
      } else if( stage == 1 ) {
        NSSavePanel *sheet = (NSSavePanel *)window.attachedSheet;
        if( !sheet.visible || !sheet.keyWindow ) return;
        assert( sheet.sheetParent == window && [sheet isKindOfClass:NSSavePanel.class] );
        assert( [sheet isKindOfClass:NSOpenPanel.class] == rom );
        stage = 2;
        [sheet cancel:nil];
      } else if( !window.attachedSheet && window.keyWindow ) {
        NSString *value = rom ? row[@"rom0"] : [store stringForKey:@"graphicsfile"];
        assert( value == original || [value isEqual:original] );
        [timer invalidate];
        [window performClose:nil];
      }
    }];
    [[NSRunLoop currentRunLoop] addTimer:test forMode:NSModalPanelRunLoopMode];
    [prefs showWindow:nil];
    assert( stage == 2 && !test.valid );
  }
  fprintf( stderr, "execution: Settings ROM and printer sheets cancelled without edits\n" );
}

static void
select_machine( NSString *name )
{
  static PreferencesController *prefs;
  if( !prefs ) prefs = [[PreferencesController alloc] init];
  NSUserDefaults *shared = NSUserDefaults.standardUserDefaults;
  Method alert = class_getInstanceMethod( NSAlert.class, @selector(runModal) );
  IMP originalAlert = method_setImplementation( alert, (IMP)answer_settings_alert );
  questions = 0;
  if( phase == 1 ) {
    if( !audio ) check_settings_choosers( prefs );
    approveChange = NO;
    NSString *original = [shared stringForKey:@"machine"];
    NSInteger speed = [shared integerForKey:@"speed"];
    BOOL bilinear = [shared boolForKey:@"bilinear"];
    NSTimer *cancel = [NSTimer timerWithTimeInterval:0.2 repeats:NO block:^(NSTimer *timer) {
      NSUserDefaults *store = [prefs valueForKeyPath:@"draft.store"];
      assert( ![store boolForKey:@"confirmactions"] );
      [store setBool:YES forKey:@"confirmactions"];
      [store setBool:YES forKey:@"divmmc"];
      [store setInteger:137 forKey:@"speed"];
      [store setBool:!bilinear forKey:@"bilinear"];
      [prefs.window performClose:nil];
    }];
    [[NSRunLoop currentRunLoop] addTimer:cancel forMode:NSModalPanelRunLoopMode];
    [prefs showWindow:nil];
    assert( questions == 1 && [[shared stringForKey:@"machine"] isEqual:original] );
    assert( [shared integerForKey:@"speed"] == speed && [shared boolForKey:@"bilinear"] == bilinear );
    fprintf( stderr, "execution: cancelled peripheral and mixed settings passed\n" );

    /* Enable with confirmation, disable with confirmation, then repeat
       without it. Change the policy in the same draft as the device. */
    approveChange = YES;
    for( int pass = 1; pass <= 4; pass++ ) {
      NSTimer *reset = [NSTimer timerWithTimeInterval:0.15 repeats:NO block:^(NSTimer *timer) {
        NSUserDefaults *store = [prefs valueForKeyPath:@"draft.store"];
        assert( [store boolForKey:@"divmmc"] == (pass % 2 == 0) );
        assert( [store boolForKey:@"confirmactions"] == (pass == 2 || pass == 3) );
        assert( [[store stringForKey:@"machine"] isEqual:original] );
        assert( [store integerForKey:@"speed"] == speed && [store boolForKey:@"bilinear"] == bilinear );
        [store setBool:pass <= 2 forKey:@"confirmactions"];
        [store setBool:pass % 2 != 0 forKey:@"divmmc"];
        [prefs.window performClose:nil];
      }];
      [[NSRunLoop currentRunLoop] addTimer:reset forMode:NSModalPanelRunLoopMode];
      [prefs showWindow:nil];
      assert( questions == (pass == 1 ? 2 : 3) );
      assert( [shared boolForKey:@"divmmc"] == (pass % 2 != 0) );
      assert( [shared boolForKey:@"confirmactions"] == (pass <= 2) );
    }
    questions = 0;
    fprintf( stderr, "execution: peripheral reset cancel, approval and automatic reset passed\n" );
  }
  NSTimer *video = [NSTimer timerWithTimeInterval:0.1 repeats:NO block:^(NSTimer *timer) {
    NSUserDefaults *store = [prefs valueForKeyPath:@"draft.store"];
    [store setObject:@"paltv" forKey:@"graphicsfilter"];
    /* The Video pane repairs this obsolete filter on appearance. */
    [prefs selectPrefPanel:prefs.window.toolbar.items[7]];
  }];
  [[NSRunLoop currentRunLoop] addTimer:video forMode:NSModalPanelRunLoopMode];
  NSTimer *close = [NSTimer timerWithTimeInterval:0.3 repeats:NO block:^(NSTimer *timer) {
    NSString *original = [shared stringForKey:@"machine"];
    NSUserDefaults *store = [prefs valueForKeyPath:@"draft.store"];
    assert( store && store != shared );
    assert( [[store stringForKey:@"graphicsfilter"] isEqual:@"normal"] );
    [prefs selectPrefPanel:nil];
    if( phase == 1 ) check_joystick_draft( store );
    for( NSString *key in @[ @"bilinear", @"statusbar", @"fullscreenpanorama" ] )
      [store setBool:![store boolForKey:key] forKey:key];
    [store setObject:name forKey:@"machine"];
    assert( [[shared stringForKey:@"machine"] isEqual:original] );
    [prefs.window performClose:nil];
  }];
  [[NSRunLoop currentRunLoop] addTimer:close forMode:NSModalPanelRunLoopMode];
  [prefs showWindow:nil];
  method_setImplementation( alert, originalAlert );
  assert( questions == 0 );
  assert( ![prefs valueForKey:@"draft"] );
  assert( [[[NSUserDefaults standardUserDefaults] stringForKey:@"machine"] isEqual:name] );
}

static NSDictionary *heldMachine;
static NSArray<Machine *> *heldCatalogue;
static NSUInteger originalPolicy;

static void
check_catalogue( NSDictionary *model, double hz )
{
  NSArray *ids = @[ @"16", @"48", @"48_ntsc", @"128", @"plus2", @"plus2a", @"plus3", @"plus3e",
                    @"2048", @"2068", @"ts2068", @"pentagon", @"pentagon512", @"pentagon1024",
                    @"scorpion", @"se" ];
  NSArray *names = cocoa_machine_names();
  assert( [ids isEqual:cocoa_machine_ids()] && ids.count == names.count );
  for( NSUInteger i = 0; i < ids.count; i++ ) {
    Machine *entry = [Machine machineForIdentifier:ids[i]];
    assert( entry && entry.catalogueIndex == i && [entry.machineName isEqual:names[i]] );
    assert( [Machine machineForType:entry.machineType] == entry );
    BOOL timex = ( i >= 8 && i <= 10 ) || i == 15;
    assert( cocoa_video_machine_is_timex_enabled( entry.identifier.UTF8String ) == timex );
  }
  assert( ![Machine machineForIdentifier:@"unknown"] && !cocoa_video_machine_is_timex_enabled( NULL ) );
  Machine *active = [Machine machineForIdentifier:model[@"id"]];
  assert( active.machineType == [model[@"type"] intValue] );
  assert( active.capabilities == [model[@"capabilities"] intValue] );
  double nominal = [model[@"processorSpeed"] doubleValue] / [model[@"tstatesPerFrame"] doubleValue];
  assert( fabs( nominal - hz ) < 0.001 );
}

static void
check_video_policy( void )
{
  EmulationSessionController *session = [EmulationSessionController instance];
  NSNumber *policy = [session valueForKey:@"videoPolicy"];
  assert( [policy isEqual:[session valueForKeyPath:@"display_presenter.display_presenter.video_policy"]] );
  if( phase == 1 ) originalPolicy = policy.unsignedIntegerValue;
  /* All three independent settings toggle on the first Apply, then back. */
  NSUInteger changed = originalPolicy ^ policy.unsignedIntegerValue;
  assert( __builtin_popcountl( changed ) == ( phase == 2 ? 3 : 0 ) );
  if( phase == 3 ) fprintf( stderr, "execution: video policy, machine catalogue and timing passed\n" );
}

/* Exercise the actual menu targets and distributed-object bridge. Only the
   save panel's result is substituted, including Cancel and a missing parent. */
static NSMenuItem *
logging_item( NSMenu *menu, SEL action )
{
  for( NSMenuItem *item in menu.itemArray ) {
    if( item.action == action ) return item;
    if( item.submenu ) {
      NSMenuItem *found = logging_item( item.submenu, action );
      if( found ) return found;
    }
  }
  return nil;
}

static void
check_machine_controls( unsigned phase )
{
  EmulationSessionController *session = [EmulationSessionController instance];
  NSDictionary *keys = @{ @"joystick_keyboard:": @"keyboard",
                          @"keyboard_recreated:": @"recreatedspectrum",
                          @"keyboard_arrows_shifted:": @"keyboardarrowsshifted" };
  [session pause];
  NSDictionary *before = [session settingsSnapshot];
  assert( before );
  for( NSString *name in @[ @"multiface_red_button:", @"didaktik80_snap:" ] ) {
    NSMenuItem *item = logging_item( NSApp.mainMenu, NSSelectorFromString( name ) );
    assert( item.target && ![(id<NSMenuItemValidation>)item.target validateMenuItem:item] );
  }
  for( NSString *name in keys ) {
    NSString *key = keys[name];
    NSMenuItem *item = logging_item( NSApp.mainMenu, NSSelectorFromString( name ) );
    assert( item.target && [(id<NSMenuItemValidation>)item.target validateMenuItem:item] );
    assert( before[key] && item.state == [before[key] boolValue] );
    if( phase > 1 ) assert( [NSUserDefaults.standardUserDefaults boolForKey:key] == item.state );
    if( phase == 3 ) continue;
    assert( [NSApp sendAction:item.action to:item.target from:item] );
    NSNumber *actual = [session settingsSnapshot][key];
    assert( actual && actual.boolValue != [before[key] boolValue] );
    assert( [NSUserDefaults.standardUserDefaults boolForKey:key] == actual.boolValue );
  }
  [session unpause];
  if( phase == 3 ) fprintf( stderr, "execution: machine menus and keyboard readback passed\n" );
}

static NSString *loggingPath;
static unsigned loggingPanels, loggingErrors;

static void
logging_action( NSString *name, NSString *leaf, BOOL expectedActive )
{
  BOOL psg = [name hasPrefix:@"psg_"];
  NSMenuItem *start = logging_item( NSApp.mainMenu, NSSelectorFromString( psg ? @"psg_start:" : @"profiler_start:" ) );
  NSMenuItem *stop = logging_item( NSApp.mainMenu, NSSelectorFromString( psg ? @"psg_stop:" : @"profiler_stop:" ) );
  assert( start && stop && start.target && start.target == stop.target );
  NSMenuItem *item = [name hasSuffix:@"start"] ? start : stop;
  id<NSMenuItemValidation> target = item.target;
  assert( [target validateMenuItem:item] );
  loggingPath = leaf ? [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:leaf] : nil;
  unsigned before = loggingPanels;
  assert( [NSApp sendAction:item.action to:item.target from:item] );
  assert( loggingPanels == before + ( psg ? item == start : item == stop ) );
  assert( [target validateMenuItem:start] == !expectedActive );
  assert( [target validateMenuItem:stop] == expectedActive );
}

static void
install_logging_panel( void )
{
  Method method = class_getInstanceMethod( NSClassFromString( @"FuseController" ),
                                            NSSelectorFromString( @"chooseMediaSavePath:types:" ) );
  assert( method );
  method_setImplementation( method, imp_implementationWithBlock(
    ^NSString *(id target, NSString *title, NSArray *types) {
      assert( [NSThread isMainThread] );
      assert( [types isEqual:@[ [title containsString:@"Profile"] ? @"profile" : @"psg" ]] );
      loggingPanels++;
      return loggingPath;
    } ) );
}

static NSModalResponse
logging_error( NSAlert *alert, SEL selector )
{
  assert( [NSThread isMainThread] && alert.alertStyle == NSAlertStyleCritical );
  NSString *text = alert.informativeText;
  if( [text containsString:@"unable to open PSG file"] ) loggingErrors |= 1;
  if( [text containsString:@"unable to open profile map"] ) loggingErrors |= 2;
  assert( loggingErrors );
  return NSAlertFirstButtonReturn;
}

static void
check_browser_and_exports( void )
{
  static NSWindowController *browser;
  EmulationSessionController *session = [EmulationSessionController instance];
  [session pause];
  if( phase == 1 ) {
    const unsigned char tzx[] = {
      'Z','X','T','a','p','e','!',0x1a,1,20,
      0x32,23,0,4, 0,4,'T','e','s','t', 2,3,'A','\n','B',
      6,6,'&','e','u','r','o',';', 255,1,0x80,
      0x10,0xe8,3,3,0,0xff,0x42,0xbd, 0x10,0xe8,3,3,0,0xff,0x43,0xbc
    };
    assert( [[NSData dataWithBytes:tzx length:sizeof(tzx)] writeToFile:@"browser.tzx" atomically:YES] );
    assert( ![session tapeOpen:"browser.tzx"] );
    browser = [[NSClassFromString( @"TapeBrowserController" ) alloc] init];
    [browser showWindow:nil];
    assert( ![session tapeWrite:"browser-copy.tzx"] );
    assert( ![session snapshotWrite:"browser.szx"] );
    assert( ![session screenshotScrWrite:"capture.scr"] );
    assert( ![session screenshotScrRead:"capture.scr"] );
    /* MLT import on a 48K raises a real modal. Verify its diagnostic in
       host_rom_engine before AppKit delivery instead. */
    assert( ![session screenshotScrWrite:"capture.mlt"] );
    NSBitmapImageRep *png = nil;
    for( NSString *ext in @[ @"png", @"tiff", @"bmp", @"jpg", @"gif" ] ) {
      NSString *path = [@"export" stringByAppendingPathExtension:ext];
      [session screenshotWrite:path.fileSystemRepresentation];
      NSBitmapImageRep *image = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:path]];
      assert( image.pixelsWide == 320 && image.pixelsHigh == 240 );
      if( [ext isEqual:@"png"] ) png = image;
      if( [ext isEqual:@"tiff"] ) {
        for( NSInteger y = 0; y < 240; y++ ) {
          for( NSInteger x = 0; x < 320; x++ ) {
            NSUInteger a[4], b[4];
            [png getPixel:a atX:x y:y];
            [image getPixel:b atX:x y:y];
            assert( !memcmp( a, b, 3 * sizeof(*a) ) );
          }
        }
      }
    }
  } else {
    NSTableView *table = [browser valueForKey:@"tapeBrowser"];
    NSArray *archive = [browser valueForKeyPath:@"infoController.arrangedObjects"];
    assert( table.numberOfRows == 3 && archive.count == 4 );
    assert( [archive[0][@"data"] isEqual:@"Test"] && [archive[1][@"data"] isEqual:@"A, B"] );
    assert( [archive[2][@"data"] isEqual:@"€"] && [archive[3][@"data"] isEqual:@"€"] );
    if( phase == 2 ) {
      [table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    } else {
      assert( [[browser valueForKey:@"currentBlock"] integerValue] == 2 );
      [session tapeRewind];
      [browser close];
      [session tapeClear];
      fprintf( stderr, "execution: browser selection, archive, tape, snapshot and screen exports passed\n" );
    }
  }
  [session unpause];
}

/* The caller owns a pause so the ROM cannot change RAM between opening
   a document and checking it. Each route gets a different bitmap. */
static void
check_running_screen_open( EmulationSessionController *session )
{
  id<ScreenDocumentController> controller = (id)NSApp.delegate;
  NSString *path = [[NSUserDefaults.standardUserDefaults arrayForKey:@"recentsnapshots"] firstObject];
  assert( [path.lastPathComponent isEqual:@"Launch Screen.scr"] );
  NSMenuItem *recent = [NSMenuItem new];
  recent.representedObject = path;
  for( int i = 0; i < 2; i++ ) {
    NSMutableData *image = [NSMutableData dataWithLength:6912];
    memset( image.mutableBytes, 0x31 + i, image.length );
    assert( [image writeToFile:path atomically:YES] );
    if( !i ) assert( [controller application:NSApp openFile:path] );
    else [controller openRecent:recent];
    NSData *memory = [session mappedMemorySnapshot];
    assert( [[memory subdataWithRange:NSMakeRange( 0x4000, image.length )] isEqual:image] );
  }
  fprintf( stderr, "execution: running Finder and Open Recent screen bytes passed\n" );
}

static BOOL
observe_turn( id worker, SEL selector, BOOL frame, unsigned long budget )
{
  static unsigned int count, advanced;
  static double previous;
  unsigned int before = spectrum_get_frame_count();
  if( finderScreen && !previous ) {
    /* Check the import before the boot ROM starts writing to the display. */
    unsigned char bytes[6912];
    assert( !fuse_host_copy_memory( 0x4000, sizeof( bytes ), bytes ) );
    for( int i = 0; i < 6144; i++ ) assert( bytes[i] == 0x5a );
    if( !finderMLT ) for( int i = 6144; i < 6912; i++ ) assert( bytes[i] == 0x47 );
    fprintf( stderr, "execution: Finder screen verified before first turn\n" );
  }
  BOOL completed = runTurn( worker, selector, frame, budget );
  if( !completed ) return NO;
  assert( ![NSThread isMainThread] );
  double hz = 0.5 / [[worker valueForKey:@"timerInterval"] doubleValue];
  if( hz != previous ) {
    NSTimer *timer = [worker valueForKey:@"timer"];
    assert( timer.valid && fabs( 0.5 / timer.timeInterval - hz ) < 0.001 );
    fprintf( stderr, "execution: first %.2f Hz turn budget=%lu frames=%u\n",
             hz, budget, spectrum_get_frame_count() - before );
    previous = hz;
    advanced = count = 0;
  }
  if( finderProbe ) assert( !!tape_present() == !( finderInvalid || finderScreen ) && !frame );
  if( frame != audio ) return YES;
  assert( frame ? !budget : budget > 0 );
  advanced += spectrum_get_frame_count() - before;
  if( ++count < 20 || advanced < 8 ) return YES;
  unsigned int frames = advanced, turns = count;
  advanced = count = 0;
  dispatch_async( dispatch_get_main_queue(), ^{
    if( phase >= 3 || fabs( hz - ( phase == 1 ? 60 : 50 ) ) > 1 ) return;
    assert( emulator_window().visible );
    fprintf( stderr, "execution: %.2f Hz, %u %s turns, %u frames\n", hz,
             turns, frame ? "frame" : "budget", frames );
    if( frame ) assert( turns == frames );
    else assert( turns > frames );
    if( finderProbe ) {
      phase = 4;
      quitting = YES;
      EmulationSessionController *session = [EmulationSessionController instance];
      [session pause];
      NSDictionary *active = [session settingsSnapshot];
      assert( [active[@"machine"] isEqual:@"48"] && ![active[@"interface1"] boolValue] );
      if( finderScreen && !finderMLT ) check_running_screen_open( session );
      [session unpause];
      fprintf( stderr, "execution: Finder running before normal quit\n" );
      /* Terminate from an AppKit turn, not inside the main dispatch queue:
         NSTerminateLater needs that queue to deliver emulatorDidFinish. */
      [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0];
      return;
    }
    if( failureProbe ) {
      phase = 4;
      check_settings_failures();
      return;
    }
    phase++;
    check_machine_controls( phase );
    NSDictionary *model = [[EmulationSessionController instance] machineSnapshot];
    assert( [model[@"id"] isEqual:( phase == 2 ? @"48_ntsc" : @"48" )] );
    check_catalogue( model, hz );
    check_video_policy();
    check_browser_and_exports();
    if( phase == 1 ) {
      heldMachine = model;
      heldCatalogue = [Machine allMachines];
      NSWindowController *keys = [[NSClassFromString( @"KeyboardController" ) alloc] init];
      [keys showWindow:nil];
      NSImageView *image = [keys valueForKey:@"keyboardView"];
      assert( image.image && image.image == [NSImage imageNamed:@"48k"] );
      [keys close];
      install_logging_panel();
      logging_action( @"psg_start", nil, NO );
      logging_action( @"psg_start", @"AY é.psg", YES );
      logging_action( @"profiler_start", nil, YES );
    } else if( phase == 2 ) {
      logging_action( @"profiler_stop", nil, YES );
      logging_action( @"profiler_stop", @"CPU é.profile", NO );
      logging_action( @"psg_stop", nil, NO );
      fprintf( stderr, "execution: logging menus and cancellation passed\n" );
    }
    if( phase == 3 ) [[EmulationSessionController instance] cocoaBreak];
    else select_machine( phase == 1 ? @"48_ntsc" : @"48" );
  });
  return YES;
}

static void
dispatch_quit_menu( NSWindow *debugger )
{
  NSMenu *menu = [NSApp.mainMenu itemAtIndex:0].submenu;
  NSInteger index = -1;
  for( NSMenuItem *item in menu.itemArray ) {
    if( [item.keyEquivalent isEqual:@"q"] && item.keyEquivalentModifierMask == NSEventModifierFlagCommand )
      index = [menu indexOfItem:item];
  }
  /* Direct dispatch skips the validation normally done when the menu
     opens. A previous modal panel may have left Quit disabled. */
  [menu update];
  assert( index >= 0 && [menu itemAtIndex:index].enabled );
  quitting = YES;
  fprintf( stderr, "execution: dispatching Quit Fuse with debugger key\n" );
  [menu performActionForItemAtIndex:index];
  assert( debugger.visible );
}

static void
quit_from_debugger( NSWindow *debugger )
{
  [NSApp activateIgnoringOtherApps:YES];
  [debugger makeKeyAndOrderFront:nil];
  [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
    if( NSApp.keyWindow != debugger ) return;
    [timer invalidate];
    dispatch_quit_menu( debugger );
  }];
}

/* Observe matrix bytes on the owner through a temporary synchronous probe.
   The actual key events still follow the native one-way session methods. */
static void
check_keyboard_bridge( EmulationSessionController *session )
{
  Method method = class_getInstanceMethod( NSClassFromString( @"Emulator" ), @selector(machineSnapshot) );
  IMP probe = imp_implementationWithBlock( ^NSDictionary *(id worker) {
    assert( !NSThread.isMainThread );
    return @{ @"matrix": [NSData dataWithBytes:keyboard_return_values length:8],
              @"buttons": @(readport_internal( 0xfadf ) & 3),
              @"x": @(readport_internal( 0xfbdf )), @"y": @(readport_internal( 0xffdf )),
              @"focused": [worker valueForKey:@"joystickFocused"] };
  } );
  IMP original = method_setImplementation( method, probe );
  NSWindow *display = emulator_window();
  [display.delegate windowDidBecomeKey:[NSNotification notificationWithName:NSWindowDidBecomeKeyNotification object:display]];
  assert( [[session machineSnapshot][@"focused"] boolValue] );
  [display.delegate windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:display]];
  NSDictionary *resigned = [session machineSnapshot];
  assert( ![resigned[@"focused"] boolValue] );
  NSData *clear = resigned[@"matrix"];
  [display.delegate windowDidBecomeKey:[NSNotification notificationWithName:NSWindowDidBecomeKeyNotification object:display]];
  for( int repeat = 1; repeat >= 0; repeat-- ) {
    NSEvent *key = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
      timestamp:0 windowNumber:0 context:nil characters:@"s" charactersIgnoringModifiers:@"s"
      isARepeat:repeat keyCode:1];
    [session keyDown:key];
    assert( [[session machineSnapshot][@"matrix"] isEqual:clear] == repeat );
  }
  [session keyUp:[NSEvent keyEventWithType:NSEventTypeKeyUp location:NSZeroPoint modifierFlags:0
    timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:1]];
  assert( [[session machineSnapshot][@"matrix"] isEqual:clear] );
  [session mouseDown:nil];
  assert( !display.acceptsMouseMovedEvents );
  [session mouseUp:nil];
  assert( display.acceptsMouseMovedEvents );
  NSDictionary *start = [session machineSnapshot];
  assert( [start[@"buttons"] intValue] == 3 );
  [session mouseDown:nil];
  assert( [[session machineSnapshot][@"buttons"] intValue] == 1 );
  [session rightMouseDown:nil];
  assert( ![[session machineSnapshot][@"buttons"] intValue] );
  CGEventRef move = CGEventCreateMouseEvent( NULL, kCGEventMouseMoved, CGPointZero, kCGMouseButtonLeft );
  CGEventSetIntegerValueField( move, kCGMouseEventDeltaX, 300 );
  CGEventSetIntegerValueField( move, kCGMouseEventDeltaY, 13 );
  NSEvent *motion = [NSEvent eventWithCGEvent:move];
  CFRelease( move );
  [session mouseMoved:motion];
  NSDictionary *moved = [session machineSnapshot];
  assert( [moved[@"x"] intValue] == (unsigned char)( [start[@"x"] intValue] + 128 ) );
  assert( [moved[@"y"] intValue] == (unsigned char)( [start[@"y"] intValue] - 13 ) );
  [session keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
    timestamp:0 windowNumber:0 context:nil characters:@"\033" charactersIgnoringModifiers:@"\033" isARepeat:NO keyCode:53]];
  NSDictionary *after = [session machineSnapshot];
  assert( !display.acceptsMouseMovedEvents && [after[@"matrix"] isEqual:clear] );
  assert( [after[@"buttons"] intValue] == 3 );
  [session mouseUp:nil];
  [session mouseMoved:motion];
  assert( !display.acceptsMouseMovedEvents && [[session machineSnapshot][@"x"] isEqual:moved[@"x"]] );
  [session keyUp:[NSEvent keyEventWithType:NSEventTypeKeyUp location:NSZeroPoint modifierFlags:0
    timestamp:0 windowNumber:0 context:nil characters:@"\033" charactersIgnoringModifiers:@"\033" isARepeat:NO keyCode:53]];
  assert( [[session machineSnapshot][@"matrix"] isEqual:clear] );
  [session enterFullscreenMouse];
  [session enterFullscreenMouse];
  assert( display.acceptsMouseMovedEvents );
  [session otherMouseDown:nil];
  [session otherMouseUp:nil];
  assert( !display.acceptsMouseMovedEvents );
  [session setMouseEnabled:NO];
  [session mouseDown:nil];
  [session mouseUp:nil];
  assert( !display.acceptsMouseMovedEvents );
  [session setMouseEnabled:YES];
  [session mouseDown:nil];
  [session mouseUp:nil];
  assert( display.acceptsMouseMovedEvents );
  [session rightMouseDown:nil];
  [display.delegate windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:display]];
  assert( !display.acceptsMouseMovedEvents && [[session machineSnapshot][@"buttons"] intValue] == 3 );
  [session releaseMouse];
  fprintf( stderr, "execution: native mouse capture and release passed\n" );
  method_setImplementation( method, original );
  imp_removeBlock( probe );
  fprintf( stderr, "execution: gamepad focus, keyboard repeat, paired release and captured Escape passed\n" );
}

static NSData *heldMemory;

static void
check_memory_browser( void )
{
  EmulationSessionController *session = [EmulationSessionController instance];
  assert( ![session mappedMemorySnapshot] );
  [session pause];
  check_keyboard_bridge( session );
  heldMemory = [session mappedMemorySnapshot];
  assert( heldMemory.length == 65536 );
  const unsigned char *bytes = heldMemory.bytes;
  assert( bytes[0x8000] == 0xf3 && bytes[0xffff] == 'Z' );

  NSString *path = [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:@"export.bin"];
  assert( [session transferBinary:path start:0xffff length:1 load:NO] );
  assert( [session transferBinary:path start:0xffff length:1 load:YES] );

  /* Seed one trainer on the owner, then use the real modal and session bridge. */
  Method method = class_getInstanceMethod( NSClassFromString( @"Emulator" ), @selector(trainerSnapshot) );
  NSArray *(*original)(id, SEL) = (void *)method_getImplementation( method );
  IMP seed = imp_implementationWithBlock( ^NSArray *(id worker) {
    assert( !NSThread.isMainThread && !fuse_host_add_custom_pok_trainer( 8, 0xffff, 'Y' ) );
    return original( worker, @selector(trainerSnapshot) );
  } );
  method_setImplementation( method, seed );
  assert( [session trainerSnapshot].count == 1 );
  method_setImplementation( method, (IMP)original );
  imp_removeBlock( seed );
  NSWindowController *panel = [[NSClassFromString( @"PokeMemoryController" ) alloc] init];
  for( int pass = 0; pass < 2; pass++ ) {
    NSTimer *close = [NSTimer timerWithTimeInterval:0.05 repeats:NO block:^(NSTimer *timer) {
      assert( NSApp.modalWindow == panel.window );
      NSArrayController *list = [panel valueForKey:@"trainersController"];
      NSMutableDictionary *row = [list.content firstObject];
      assert( row && [row[@"active"] boolValue] == pass );
      row[@"active"] = @(!pass);
      [panel.window performClose:nil];
    }];
    [[NSRunLoop currentRunLoop] addTimer:close forMode:NSModalPanelRunLoopMode];
    [panel showWindow:nil];
    NSData *memory = [session mappedMemorySnapshot];
    assert( [[session trainerSnapshot][0][@"active"] boolValue] == !pass );
    assert( ((const unsigned char *)memory.bytes)[0xffff] == ( pass ? 'Z' : 'Y' ) );
  }
  fprintf( stderr, "execution: binary transfer and trainer modal restore passed\n" );

  NSWindowController *browser = [[NSClassFromString( @"MemoryBrowserController" ) alloc] init];
  for( int pass = 0; pass < 2; pass++ ) {
    __block BOOL checked = NO;
    NSTimer *close = [NSTimer timerWithTimeInterval:0.05 repeats:NO block:^(NSTimer *timer) {
      assert( NSApp.modalWindow == browser.window );
      NSTableView *table = [browser valueForKey:@"memoryBrowser"];
      assert( table.numberOfRows == 4096 );
      id<NSTableViewDataSource> source = table.dataSource;
      NSTableColumn *address = [table tableColumnWithIdentifier:@"address"];
      NSTableColumn *hex = [table tableColumnWithIdentifier:@"hex"];
      NSTableColumn *data = [table tableColumnWithIdentifier:@"data"];
      assert( [[source tableView:table objectValueForTableColumn:address row:0] isEqual:@"0000"] );
      assert( [[source tableView:table objectValueForTableColumn:address row:4095] isEqual:@"FFF0"] );
      assert( [[source tableView:table objectValueForTableColumn:hex row:2048] hasPrefix:@"F3 32 00 90 "] );
      assert( [[source tableView:table objectValueForTableColumn:data row:2048] hasPrefix:@".2.."] );
      assert( [[source tableView:table objectValueForTableColumn:hex row:4095] hasSuffix:@"5A "] );
      assert( [[source tableView:table objectValueForTableColumn:data row:4095] hasSuffix:@"Z"] );
      checked = YES;
      [browser.window performClose:nil];
    }];
    [[NSRunLoop currentRunLoop] addTimer:close forMode:NSModalPanelRunLoopMode];
    [browser showWindow:nil];
    assert( checked && ![browser valueForKey:@"snapshot"] );
    assert( [[session mappedMemorySnapshot] isEqual:heldMemory] );
  }
  [session unpause];
  assert( ![session mappedMemorySnapshot] );
  fprintf( stderr, "execution: mapped memory, modal reopen and nested pause passed\n" );
}

static NSDictionary *heldMatch;

static void
check_poke_finder( NSUInteger pass )
{
  static NSWindowController *finder;
  if( !finder ) finder = [[NSClassFromString( @"PokeFinderController" ) alloc] init];
  EmulationSessionController *session = [EmulationSessionController instance];
  assert( ![session pokeFinder:PokeFinderOpen value:0] );
  __block BOOL checked = NO;
  NSTimer *interact = [NSTimer timerWithTimeInterval:0.05 repeats:NO block:^(NSTimer *timer) {
    assert( NSApp.modalWindow == finder.window );
    PokeFinderContainerView *view = (id)finder.window.contentView;
    NSDictionary *before = [session pokeFinder:PokeFinderOpen value:0];
    assert( before && ![session pokeFinder:PokeFinderExact value:256] );
    if( pass == 0 ) {
      assert( [before[@"count"] integerValue] > 20 && ![before[@"locations"] count] );
      assert( ![session watchPokeBank:2 offset:0x1000] );
      view.searchHandler( 0x41 );
      view.searchHandler( 0x42 );
      assert( [[session pokeFinder:PokeFinderOpen value:0][@"count"] isEqual:@0] );
      view.resetHandler();
      assert( [[session pokeFinder:PokeFinderOpen value:0] isEqual:before] );
      view.searchHandler( 0x41 );
    } else {
      if( pass == 1 ) view.incrementHandler();
      else {
        assert( [before isEqual:heldMatch] );
        view.decrementHandler();
      }
      NSDictionary *result = [session pokeFinder:PokeFinderOpen value:0];
      assert( [result[@"count"] isEqual:@1] && [result[@"locations"] count] == 1 );
      NSDictionary *row = result[@"locations"][0];
      assert( [row[@"offset"] isEqual:@0x1000] );
      if( pass == 1 ) heldMatch = result;
      else {
        assert( [result isEqual:heldMatch] );
        NSInteger bank = [row[@"bank"] integerValue];
        assert( ![session watchPokeBank:bank offset:0x1001] );
        view.breakpointHandler( bank, 0x1000 );
        fprintf( stderr, "execution: Poke Finder matched bank %ld offset 0x1000\n", (long)bank );
      }
    }
    checked = YES;
    view.closeHandler();
  }];
  [[NSRunLoop currentRunLoop] addTimer:interact forMode:NSModalPanelRunLoopMode];
  [finder showWindow:nil];
  assert( checked && ![session pokeFinder:PokeFinderOpen value:0] );
}

static void
check_panel( NSTimer *timer )
{
  static unsigned long long generation;
  static NSUInteger index;
  if( !earlyBreak && phase != 3 ) return;
  DebuggerController *panel = [DebuggerController singleton];
  if( earlyBreak ) {
    /* No frame can be published at a PC-zero stop. The window should be
       hidden initially, then appear without taking the debugger's focus. */
    if( !panel.window.visible ) return;
    NSWindow *window = emulator_window();
    assert( window );
    if( !phase ) {
      assert( !window.visible );
      phase = 1;
    }
    if( !window.visible ) return;
    assert( !window.keyWindow );
    if( phase == 1 ) {
      phase = 2;
      install_logging_panel();
      method_setImplementation( class_getInstanceMethod( NSAlert.class, @selector(runModal) ),
                                (IMP)logging_error );
      EmulationSessionController *session = [EmulationSessionController instance];
      [session pause];
      assert( [session recordingState] == RecordingReady );
      [session movieStartRecording:"stopped.fmf"];
      [session movieTogglePause];
      assert( [session recordingState] == ( RecordingReady | RecordingMovieActive | RecordingMoviePaused ) );
      [session movieStop];
      assert( ![session rzxStartRecording:"stopped.rzx" embedSnapshot:1] );
      assert( [session recordingState] == ( RecordingReady | RecordingRZXWriting ) );
      [session rzxInsertSnap];
      [session rzxStop];
      assert( [session recordingState] == RecordingReady );
      fprintf( stderr, "execution: movie and RZX while stopped passed\n" );
      logging_action( @"psg_start", @"missing/file.psg", NO );
      logging_action( @"profiler_start", nil, YES );
      logging_action( @"profiler_stop", @"missing/file.profile", YES );
      [session unpause];
      return;
    }
    if( loggingErrors != 3 ) return;
    logging_action( @"profiler_stop", @"retry.profile", NO );
    fprintf( stderr, "execution: logging errors and retry while stopped passed\n" );
    fprintf( stderr, "execution: startup debugger fallback passed\n" );
    [timer invalidate];
    quit_from_debugger( panel.window );
    return;
  }
  NSDictionary *display = [panel valueForKey:@"workerDisplay"];
  unsigned long long next = [display[@"generation"] unsignedLongLongValue];
  if( next <= generation ) return;
  generation = next;
  assert( panel.window.visible && !NSApp.modalWindow );
  assert( [[panel valueForKey:@"stack"] numberOfRows] == 20 );
  assert( [[panel valueForKey:@"dissasembly"] numberOfRows] == 20 );
  NSDictionary *tables = @{ @"stack": @"stack", @"dissasembly": @"instructions", @"events": @"events",
                             @"memoryMap": @"pages", @"breakpoints": @"breakpoints" };
  for( NSString *key in tables ) {
    NSTableView *table = [panel valueForKey:key];
    NSArray *rows = display[tables[key]];
    id<NSTableViewDataSource> source = table.dataSource;
    assert( (id)source == panel && table.numberOfRows == (NSInteger)rows.count );
    for( NSTableColumn *column in table.tableColumns ) {
      assert( ![source tableView:table objectValueForTableColumn:column row:-1] );
      assert( ![source tableView:table objectValueForTableColumn:column row:rows.count] );
      if( rows.count ) assert( [[source tableView:table objectValueForTableColumn:column row:0]
                                isEqual:rows[0][column.identifier]] );
    }
  }

  /* DI; LD (0x9000),A; NOP; LD A,(0x9000); JR -2. Only the two memory
     operations touch the watched location. */
  NSArray *setup = @[@"set 0xffff 0x5a", @"set 0x8000 0xf3", @"set 0x8001 0x32", @"set 0x8002 0",
    @"set 0x8003 0x90", @"set 0x8004 0", @"set 0x8005 0x3a", @"set 0x8006 0",
    @"set 0x8007 0x90", @"set 0x8008 0x18", @"set 0x8009 0xfe", @"set z80:pc 0x8000",
    @"tbreak read 0x9000", @"set 0x9000 0x41", @"set 0x9000 0x42", @"set 0x9000 0x41"];
  /* Reopen between changes. The final pass adds a permanent physical
     write breakpoint and publishes a fresh debugger generation. */
  if( index >= setup.count - 2 && index <= setup.count ) {
    check_poke_finder( index - ( setup.count - 2 ) );
    if( index == setup.count ) { index++; return; }
  }
  if( index < setup.count ) {
    [[panel valueForKey:@"entry"] setStringValue:setup[index++]];
    [panel debugger_cmd_evaluate:nil];
    return;
  }
  NSString *pc = [[panel valueForKey:@"PCText"] stringValue];
  NSUInteger stage = index++ - setup.count - 1;
  if( stage >= 4 ) {
    EmulationSessionController *session = [EmulationSessionController instance];
    assert( [[panel valueForKey:@"entry"] isEnabled] );
    if( stage == 4 ) {
      assert( [[[panel valueForKey:@"BCText"] stringValue] isEqual:@"0xCAFE"] );
      assert( [pc isEqual:@"0x8008"] );
      [session resetMachineHard:NO];
    } else if( stage == 5 ) {
      assert( [pc isEqual:@"0x0000"] && ![display[@"top"] unsignedIntValue] );
      [[panel valueForKey:@"entry"] setStringValue:@"set 0x8123 0"];
      [panel debugger_cmd_evaluate:nil];
    } else if( stage == 6 ) {
      [[panel valueForKey:@"entry"] setStringValue:@"set z80:pc 0x8123"];
      [panel debugger_cmd_evaluate:nil];
    } else if( stage == 7 || stage == 8 ) {
      /* The first Step stops at the edited PC, the second executes NOP. */
      assert( [pc isEqual:@"0x8123"] );
      [panel debugger_done_step:nil];
    } else if( stage == 9 ) {
      assert( [pc isEqual:@"0x8124"] );
      [session resetMachineHard:YES];
    } else if( stage == 10 ) {
      assert( [pc isEqual:@"0x0000"] && ![display[@"top"] unsignedIntValue] );
      fprintf( stderr, "execution: stopped register edits and soft/hard reset passed\n" );
      [[panel valueForKey:@"entry"] setStringValue:@"tbreak 0x0001"];
      [panel debugger_cmd_evaluate:nil];
    } else if( stage == 11 ) {
      assert( [pc isEqual:@"0x0000"] );
      [panel.window performClose:nil];
      assert( !panel.window.visible );
    } else {
      assert( stage == 12 && [pc isEqual:@"0x0001"] );
      fprintf( stderr, "execution: debugger tables, close and breakpoint reopen passed\n" );
      [timer invalidate];
      quit_from_debugger( panel.window );
    }
    return;
  }
  NSArray *labels = @[@"setup", @"write", @"step", @"read"];
  NSArray *expected = @[@"0x8000", @"0x8004", @"0x8005", @"0x8008"];
  NSUInteger remaining[] = { 2, 2, 2, 1 };
  fprintf( stderr, "execution: %s PC=%s remaining=%lu\n",
           [labels[stage] UTF8String], pc.UTF8String, (unsigned long)[display[@"breakpoints"] count] );
  assert( [display[@"breakpoints"] count] == remaining[stage] );
  assert( [pc isEqual:expected[stage]] );
  if( !stage ) check_memory_browser();
  if( stage == 1 ) {
    [panel debugger_done_step:nil];
  } else if( stage < 3 ) {
    [panel debugger_done_continue:nil];
  } else {
    [[panel valueForKey:@"entry"] setStringValue:@"set z80:bc 0xcafe"];
    [panel debugger_cmd_evaluate:nil];
  }
}

@interface WorkerExecutionProbe : NSObject
@end
@implementation WorkerExecutionProbe
+ (void)load
{
  /* One-shot hook checks exercise the executable without desktop drivers. */
  if( getenv( "FUSE_TEST_ONESHOT" ) ) return;
  const char *finder = getenv( "FUSE_TEST_FINDER" );
  finderProbe = finder != NULL;
  if( finderProbe ) {
    finderFallback = !strcmp( finder, "fallback" );
    finderInvalid = !strcmp( finder, "invalid" );
    finderFatal = !strcmp( finder, "fatal" );
    finderMLT = !strcmp( finder, "mlt" );
    finderScreen = finderMLT || !strcmp( finder, "scr" );
    method_setImplementation( class_getInstanceMethod( NSAlert.class, @selector(runModal) ),
                              (IMP)answer_finder_alert );
  }
  audio = getenv( "FUSE_TEST_AUDIO" ) != NULL;
  earlyBreak = getenv( "FUSE_TEST_EARLY_BREAK" ) != NULL;
  failureProbe = getenv( "FUSE_TEST_SETTINGS_FAILURE" ) != NULL;
  Method method = class_getInstanceMethod( objc_getClass( "Emulator" ),
                                          @selector(runWorkerFrame:budget:) );
  assert( method );
  runTurn = (void *)method_setImplementation( method, (IMP)observe_turn );
  dispatch_async( dispatch_get_main_queue(), ^{
    [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationWillTerminateNotification
      object:nil queue:nil usingBlock:^(NSNotification *note) {
        if( finderFatal ) {
          NSDictionary *saved = [NSUserDefaults.standardUserDefaults persistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
          assert( !quitting && finderAlerts == 1 && !saved[@"rom480"] && !saved[@"speed"] );
          fprintf( stderr, "execution: failed launch without autosave passed\n" );
          return;
        }
        assert( quitting );
        if( !finderProbe && !failureProbe && !earlyBreak ) {
          assert( heldMemory.length == 65536 && ((const unsigned char *)heldMemory.bytes)[0xffff] == 'Z' );
          assert( [heldMachine[@"id"] isEqual:@"48"] );
          assert( heldCatalogue.count == 16 && [heldCatalogue[1].identifier isEqual:@"48"] );
          assert( heldCatalogue[8].timex && heldCatalogue[8].machineName.length );
          assert( [heldMatch[@"locations"][0][@"offset"] isEqual:@0x1000] );
          fprintf( stderr, "execution: memory and machine copies survived shutdown\n" );
        }
        if( finderProbe ) {
          NSDictionary *saved = [NSUserDefaults.standardUserDefaults persistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
          assert( finderAlerts == ( finderFallback || finderInvalid || finderMLT ) );
          if( finderScreen ) {
            NSString *name = finderMLT ? @"Launch Screen.mlt" : @"Launch Screen.scr";
            assert( [[saved[@"recentsnapshots"] firstObject] hasSuffix:name] );
          }
          assert( [saved[@"machine"] isEqual:( finderFallback ? @"128" : @"48" )] );
          assert( [saved[@"interface1"] boolValue] == finderFallback );
          assert( [saved[@"rom480"] isEqual:@"48.rom"] && ![saved[@"sound"] boolValue] );
          fprintf( stderr, "execution: Finder quit and autosave passed\n" );
        } else {
          fprintf( stderr, "execution: stopped quit passed\n" );
        }
      }];
    [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
      check_panel( timer );
    }];
  });
}
@end
