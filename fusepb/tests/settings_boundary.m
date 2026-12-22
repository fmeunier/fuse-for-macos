/* Link the Deployment settings, options and string objects, not a separately
   generated settings_info. No app launch, real preferences or UI required. */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "SettingsDraft.h"

#include <assert.h>
#include "settings_cocoa.h"
#include "HostStartupActions.h"

const char *fuse_progname = "settings-boundary";
static unsigned defaults_calls, controller_calls, worker_accesses;
static NSMutableDictionary *values;
static NSDictionary *initial_values;

/* Record access to shared preferences without touching the user's domain
   or creating an AppKit controller on a worker if isolation regresses. */
@interface PreferencesProbe : NSObject
@end
@implementation PreferencesProbe
+ (id)defaults { defaults_calls++; return [PreferencesProbe class]; }
+ (id)controller { controller_calls++; return [PreferencesProbe class]; }
+ (void)registerDefaults:(NSDictionary *)defaults {
  assert( [NSThread isMainThread] );
  [values addEntriesFromDictionary:defaults];
}
+ (void)setInitialValues:(NSDictionary *)defaults {
  assert( [NSThread isMainThread] );
  [initial_values release];
  initial_values = [defaults copy];
}
+ (BOOL)boolForKey:(NSString *)key { return [values[key] boolValue]; }
+ (NSInteger)integerForKey:(NSString *)key { return [values[key] integerValue]; }
+ (id)stringForKey:(NSString *)key { return values[key]; }
+ (id)stringArrayForKey:(NSString *)key { return values[key]; }
+ (void)setObject:(id)value forKey:(NSString *)key { values[key] = value; }
+ (BOOL)synchronize { return YES; }
@end

static void
observe( Class cls, SEL original, SEL replacement )
{
  Method method = class_getClassMethod( cls, original );
  Method probe = class_getClassMethod( [PreferencesProbe class], replacement );
  assert( method && probe );
  method_setImplementation( method, method_getImplementation( probe ) );
}

static void
report( const char *operation )
{
  printf( "worker %-22s defaults=%u controller=%u\n", operation, defaults_calls, controller_calls );
  worker_accesses += defaults_calls + controller_calls;
  defaults_calls = controller_calls = 0;
}

/* Admission and device effects are simulated. Copy, apply, validation and
   ownership use the linked application's implementations. */
void probe_worker_settings( void );
void probe_worker_rom( void );
static fuse_host_operation_result admission = FUSE_HOST_OPERATION_OK;

fuse_host_operation_result
fuse_engine_check_operation( void )
{
  assert( ![NSThread isMainThread] );
  return admission;
}

static void
probe_candidate( void )
{
  settings_info baseline = { 0 }, edited = { 0 }, live = { 0 };
  settings_info *candidate = NULL;
  int peripherals, rom_only;
  NSDictionary *projected = cocoa_preference_values( &settings_current );
  assert( [projected[@"machine"] isEqual:@"48"] && [projected[@"speed"] intValue] == 100 );
  assert( !projected[@"snapshot"] && !projected[@"autosavesettings"] && !projected[@"recentsnapshots"] );
  report( "native projection" );
  settings_copy( &baseline, &settings_current );
  settings_copy( &edited, &baseline );

  /* Unedited fields may have advanced independently since the panel opened.
     Neither a stale value nor an eager presentation write may override them. */
  settings_current.emulation_speed = 123;
  settings_set_string( &settings_current.rom_128_0, "/new-live.rom" );
  settings_copy( &live, &settings_current );
  cocoa_native_settings native = { 0 };
  cocoa_merge_native_values( &native, @{ @"preferencestab": @4, @"bilinear": @YES } );
  assert( native.preferences_tab == 4 && native.bilinear_filter );
  edited.autosave_settings = !baseline.autosave_settings;
  edited.full_screen = !baseline.full_screen;
  edited.statusbar = !baseline.statusbar;
  settings_set_string( &edited.snapshot, "/not-a-preference.szx" );
  settings_set_string( &edited.start_machine, "128" );
  assert( cocoa_build_runtime_candidate( &baseline, &edited, &candidate ) == FUSE_HOST_OPERATION_OK );
  assert( settings_equal( candidate, &live ) );
  fuse_host_free_settings( candidate );

  settings_set_string( settings_get_rom_setting( &edited, 1, 0 ), "/custom.rom" );
  assert( cocoa_build_runtime_candidate( &baseline, &edited, &candidate ) == FUSE_HOST_OPERATION_OK );
  assert( settings_check_runtime( candidate, 0, &peripherals, &rom_only ) );
  assert( rom_only && !peripherals && !strcmp( *settings_get_rom_setting( candidate, 1, 0 ), "/custom.rom" ) );
  assert( *settings_get_rom_setting( candidate, 1, 0 ) != *settings_get_rom_setting( &edited, 1, 0 ) );
  fuse_host_free_settings( candidate );

  edited.interface1 = !baseline.interface1;
  settings_set_string( &edited.phantom_typist_mode, "Disabled" );
  cocoa_prepare_typist( &edited, &native );
  assert( native.typist_disabled && native.requested_auto_load && !cocoa_adapter.typist_disabled );
  settings_set_string( &edited.printer_text_filename, NULL );
  assert( cocoa_build_runtime_candidate( &baseline, &edited, &candidate ) == FUSE_HOST_OPERATION_OK );
  assert( settings_check_runtime( candidate, 0, &peripherals, &rom_only ) );
  assert( peripherals && !rom_only && !candidate->printer_text_filename );
  assert( !candidate->auto_load && !strcmp( candidate->phantom_typist_mode, "Auto" ) );
  assert( candidate->emulation_speed == 123 && !strcmp( candidate->start_machine, "48" ) );
  fuse_host_free_settings( candidate );

  edited.emulation_speed = 0;
  assert( cocoa_build_runtime_candidate( &baseline, &edited, &candidate ) ==
          FUSE_HOST_OPERATION_INVALID_ARGUMENT && !candidate );
  edited.emulation_speed = 145;
  admission = FUSE_HOST_OPERATION_BUSY;
  assert( cocoa_build_runtime_candidate( &baseline, &edited, &candidate ) == admission && !candidate );
  admission = FUSE_HOST_OPERATION_OK;
  assert( cocoa_build_runtime_candidate( &baseline, &edited, &candidate ) == FUSE_HOST_OPERATION_OK );
  settings_free( &baseline );
  settings_free( &edited );
  assert( candidate->emulation_speed == 145 &&
          !strcmp( *settings_get_rom_setting( candidate, 1, 0 ), "/custom.rom" ) );
  assert( settings_equal( &settings_current, &live ) );
  settings_free( &live );
  fuse_host_free_settings( candidate );
  report( "runtime candidate" );
}

static void
probe_startup_actions( void )
{
  settings_info host = { 0 };
  cocoa_startup_actions actions;
  const char *argument;
  size_t executed = 0;
  settings_defaults( &host );
  host.autosave_settings = 1;
#define SET_ACTION( kind, field ) settings_set_string( &host.field, #field );
  COCOA_STARTUP_FIELDS( SET_ACTION )
#undef SET_ACTION
  actions = cocoa_extract_startup_actions( &host );
  assert( host.autosave_settings && host.start_machine );
#define CHECK_ACTION( kind, field ) \
  assert( !host.field && !strcmp( actions.argument[COCOA_START_##kind], #field ) );
  COCOA_STARTUP_FIELDS( CHECK_ACTION )
#undef CHECK_ACTION
  settings_free( &host );
  assert( !actions.argument[COCOA_START_SCREEN] );
  settings_set_string( &actions.argument[COCOA_START_SCREEN], "launch.scr" );
  assert( actions.ignored[COCOA_START_PLUS3] && actions.ignored[COCOA_START_DOCK] &&
          actions.ignored[COCOA_START_IF2] && actions.ignored[COCOA_START_RECORD] );
  while( ( argument = cocoa_begin_startup_action( &actions ) ) ) {
    assert( !cocoa_begin_startup_action( &actions ) );
    if( !executed ) assert( !strcmp( argument, "rs232_rx" ) );
    if( executed == COCOA_START_COUNT - 5 ) assert( !strcmp( argument, "debugger_command" ) );
    assert( !cocoa_finish_startup_action( &actions, 0, FUSE_HOST_OPERATION_OK, 0 ) );
    executed++;
  }
  assert( executed == COCOA_START_COUNT - 4 && actions.cursor == COCOA_START_COUNT );
  cocoa_discard_startup_actions( &actions );

  settings_set_string( &host.snapshot, "" );
  settings_set_string( &host.tape_file, "later.tap" );
  actions = cocoa_extract_startup_actions( &host );
  assert( !host.snapshot && !host.tape_file );
  argument = cocoa_begin_startup_action( &actions );
  assert( argument && !*argument && actions.cursor == COCOA_START_SNAPSHOT );
  assert( cocoa_finish_startup_action( &actions, 0, FUSE_HOST_OPERATION_NEEDS_DECISION, 0 ) );
  assert( !cocoa_finish_startup_action( &actions, 0, FUSE_HOST_OPERATION_NEEDS_DECISION, 7 ) );
  assert( cocoa_finish_startup_action( &actions, 6, FUSE_HOST_OPERATION_OK, 0 ) );
  assert( actions.pending == 7 && !cocoa_begin_startup_action( &actions ) );
  assert( !cocoa_finish_startup_action( &actions, 7, FUSE_HOST_OPERATION_MEDIA_ERROR, 0 ) );
  assert( !cocoa_begin_startup_action( &actions ) && actions.cursor == COCOA_START_SNAPSHOT );
  cocoa_discard_startup_actions( &actions );
  cocoa_discard_startup_actions( &actions );
}

static void
probe_worker( void )
{
  settings_info source = { 0 }, copy = { 0 }, replaced = { 0 };
  assert( ![NSThread isMainThread] );
  settings_init_defaults();
  assert( settings_equal( &settings_current, &settings_default ) );
  report( "settings_init_defaults" );
  assert( settings_current_is_owned() );
  probe_startup_actions();
  report( "startup actions" );
  probe_worker_rom();
  report( "ROM provider" );
  probe_candidate();
  probe_worker_settings();
  report( "runtime transaction" );
  settings_dispose_current();
  assert( !settings_current_is_owned() );
  report( "settings_dispose_current" );
  settings_defaults( &source );
  report( "settings_defaults" );
  assert( !strcmp( *settings_get_rom_setting( &source, 1, 0 ), "48.rom" ) );
  /* The upstream header's SETTINGS_ROM_COUNT is not the slot table size.
     Exercise the Cocoa field spellings and both ends of each table. */
#if COCOA_PINNED_SETTINGS
  assert( settings_get_rom_setting( &source, 0, 0 ) == &source.rom_16_0 );
  assert( settings_get_rom_setting( &source, 1, 0 ) == &source.rom_48_0 );
  assert( settings_get_rom_setting( &source, 18, 0 ) == &source.rom_2048_0 );
  assert( settings_get_rom_setting( &source, 19, 0 ) == &source.rom_2068_0 );
  assert( settings_get_rom_setting( &source, 20, 0 ) == &source.rom_2068_1 );
  assert( settings_get_rom_setting( &source, 38, 0 ) == &source.rom_se_0 );
  assert( settings_get_rom_setting( &source, 39, 0 ) == &source.rom_se_1 );
  assert( settings_get_rom_setting( &source, 0, 1 ) == &source.rom_interface1 );
#else
  assert( settings_get_rom_setting( &source, 0, 0 ) == &source.rom_16 );
  assert( settings_get_rom_setting( &source, 1, 0 ) == &source.rom_48 );
  assert( settings_get_rom_setting( &source, 18, 0 ) == &source.rom_tc2048 );
  assert( settings_get_rom_setting( &source, 19, 0 ) == &source.rom_tc2068_0 );
  assert( settings_get_rom_setting( &source, 20, 0 ) == &source.rom_tc2068_1 );
  assert( settings_get_rom_setting( &source, 38, 0 ) == &source.rom_spec_se_0 );
  assert( settings_get_rom_setting( &source, 39, 0 ) == &source.rom_spec_se_1 );
  assert( settings_get_rom_setting( &source, 0, 1 ) == &source.rom_interface_1 );
#endif
  assert( !settings_get_rom_setting( &source, 40, 0 ) );
  assert( settings_get_rom_setting( &source, 13, 1 ) == &source.rom_uspeech );
  assert( !settings_get_rom_setting( &source, 14, 1 ) );
  char **slot = settings_get_rom_setting( &source, 1, 0 );
  settings_set_string( slot, "/custom.rom" );
  settings_copy( &copy, &source );
  settings_copy( &copy, &copy );
  report( "settings_copy" );
  assert( settings_equal( &copy, &source ) && *settings_get_rom_setting( &copy, 1, 0 ) != *slot );
  settings_set_string( slot, "/new.rom" );
  assert( !settings_equal( &source, &copy ) );
  settings_replace( &replaced, &source );
  settings_replace( &replaced, &copy );
  settings_replace( &replaced, &replaced );
  assert( settings_equal( &replaced, &copy ) );
  report( "settings_replace" );
  settings_defaults( &source );
  assert( settings_equal( &source, &settings_default ) );
  settings_free( &source );
  settings_free( &copy );
  assert( !strcmp( *settings_get_rom_setting( &replaced, 1, 0 ), "/custom.rom" ) );
  settings_free( &replaced );
  assert( !*settings_get_rom_setting( &replaced, 1, 0 ) );
  settings_free( &replaced );
  report( "settings_free" );
}

/* Use the real Foundation store before intercepting shared defaults. No
   registration or edits in the application's preference domain. */
static void
probe_draft( void )
{
  NSUserDefaults *shared = [NSUserDefaults standardUserDefaults];
  NSDictionary *before = [shared dictionaryRepresentation];
  settings_info edited = { 0 };
  /* The draft opens on Cocoa defaults, not the released core defaults. */
  NSMutableDictionary *opening = [NSMutableDictionary dictionaryWithDictionary:
    cocoa_preference_values( &settings_default )];
  opening[@"speed"] = @143;
  opening[@"rom480"] = @"/before.rom";
  SettingsDraft *draft = [[SettingsDraft alloc] initWithValues:opening];
  SettingsDraft *other = [[SettingsDraft alloc] initWithValues:opening];
  assert( draft.store && other.store && !draft.changes.count );
  [draft.store setInteger:120 forKey:@"speed"];
  [draft.store setObject:@"128" forKey:@"machine"];
  [draft.store setObject:@"" forKey:@"rom480"];
  [draft.store setInteger:35 forKey:@"joystick1fire15"];
  [draft.store setObject:@"unrelated" forKey:@"NSWindow Frame PreferencesWindow"];
  [draft.store setObject:@[@"/ignored.szx"] forKey:@"recentsnapshots"];
  NSDictionary *changes = draft.changes;
  assert( changes.count == 4 && [changes[@"machine"] isEqual:@"128"] );
  assert( [other.store integerForKey:@"speed"] == 143 && !other.changes.count );
  settings_defaults( &edited );
  assert( !cocoa_read_preferences( &edited, draft.store ) );
  assert( edited.emulation_speed == 120 && edited.joystick_1_fire_15 == 35 );
  assert( !strcmp( *settings_get_rom_setting( &edited, 1, 0 ), "48.rom" ) &&
          !strcmp( edited.start_machine, "128" ) );
  settings_free( &edited );
  [draft resetToValues:cocoa_preference_values( &settings_default )];
  assert( [draft.store integerForKey:@"speed"] == 100 && draft.changes.count == 2 );
  [draft resetToValues:opening];
  assert( !draft.changes.count );
  NSString *suite = [[draft valueForKey:@"domain"] copy];
  assert( [shared persistentDomainForName:suite].count );
  [draft discard];
  assert( !draft.store && ![shared persistentDomainForName:suite].count );
  assert( [changes[@"speed"] intValue] == 120 );
  [suite release];
  [draft release];
  [other release];
  assert( [before isEqual:[shared dictionaryRepresentation]] );
  puts( "settings-draft: isolated edits, reset, owned diff and discard passed" );
}

int main( void )
{
  @autoreleasepool {
    probe_draft();
    values = [NSMutableDictionary dictionary];
    observe( [NSUserDefaults class], @selector(standardUserDefaults), @selector(defaults) );
    observe( [NSUserDefaultsController class], @selector(sharedUserDefaultsController), @selector(controller) );
    settings_info prefs = { 0 };
    settings_defaults( &prefs );
    prefs.autosave_settings = 1;
    assert( !defaults_calls && !controller_calls );
    settings_set_string( &prefs.start_machine, "128" );
    assert( !defaults_calls && !controller_calls );
    cocoa_register_defaults();
    assert( defaults_calls == 1 && controller_calls == 1 );
    assert( !strcmp( prefs.start_machine, "128" ) );
    assert( [initial_values isEqual:values] );
    assert( [initial_values[@"machine"] isEqual:@"48"] );
    assert( [initial_values[@"speed"] intValue] == 100 );
    assert( [initial_values[@"rom480"] isEqual:@"48.rom"] );
    assert( !initial_values[@"recentsnapshots"] );
    assert( !initial_values[@"autosavesettings"] );
    values[@"autosavesettings"] = @NO;
    /* Launch media have binding defaults, but must never be replayed or
       overwritten by reading and saving emulator preferences. */
    assert( [initial_values[@"snapshot"] isEqual:@""] );
    values[@"snapshot"] = @"/stale.szx";
    settings_set_string( &prefs.snapshot, "/launch.szx" );
    settings_set_string( &prefs.sound_device, "old device" );
    values[@"sounddevice"] = @"";
    values[@"rom480"] = @"";
    values[@"rom1280"] = @"/custom.rom";
    values[@"phantomtypistmode"] = @"Disabled";
    values[@"recentsnapshots"] = @[@"/new.szx", @"/old.z80"];
    assert( !read_config_file( &prefs ) );
    assert( prefs.autosave_settings == 1 );
    assert( !strcmp( prefs.snapshot, "/launch.szx" ) );
    assert( !prefs.sound_device );
    assert( !strcmp( *settings_get_rom_setting( &prefs, 1, 0 ), "48.rom" ) );
    assert( !strcmp( prefs.rom_128_0, "/custom.rom" ) );
    assert( !strcmp( prefs.phantom_typist_mode, "Disabled" ) );
    /* A newer menu history must survive writing an older core record. */
    NSArray *new_history = @[@"/saved.szx"];
    values[@"recentsnapshots"] = new_history;
    assert( !settings_write_config( &prefs ) );
    assert( values[@"recentsnapshots"] == new_history );
    assert( ![values[@"autosavesettings"] boolValue] );
    assert( [values[@"snapshot"] isEqual:@"/stale.szx"] );
    assert( [values[@"sounddevice"] isEqual:@""] );
    assert( [values[@"rom1280"] isEqual:@"/custom.rom"] );
    assert( [values[@"phantomtypistmode"] isEqual:@"Disabled"] );
    settings_free( &prefs );

    /* An explicit test override must survive reading Settings again. */
    int first_arg = 0;
    char *args[] = { "settings-boundary", "--no-autosave-settings", "--speed=137",
                     "-m", "128", "--no-sound", "--", "launch.szx", NULL };
    values[@"autosavesettings"] = @YES;
    values[@"machine"] = @"48";
    values[@"speed"] = @95;
    values[@"sound"] = @YES;
    assert( !settings_init( &first_arg, 8, args ) );
    assert( first_arg == 7 && !strcmp( args[first_arg], "launch.szx" ) );
    assert( settings_current_is_owned() && !settings_current.sound );
    assert( settings_current.emulation_speed == 137 );
    assert( !strcmp( settings_current.start_machine, "128" ) );
    assert( !settings_current.autosave_settings );
    assert( !settings_current.snapshot );
    assert( !read_config_file( &settings_current ) );
    assert( !settings_current.autosave_settings );
    assert( settings_current.emulation_speed == 95 );
    settings_current.emulation_speed = 140;
    settings_end( 1 );
    assert( !settings_current_is_owned() && [values[@"speed"] intValue] == 95 );
    settings_init_defaults();
    settings_current.autosave_settings = 1;
    settings_current.emulation_speed = 137;
    settings_end( 1 );
    assert( !settings_current_is_owned() && [values[@"speed"] intValue] == 137 );
    values[@"speed"] = @95;
    settings_end( 1 );
    assert( [values[@"speed"] intValue] == 95 );
    puts( "settings-boundary: launch overrides, media argument and autosave ownership passed" );
    defaults_calls = controller_calls = 0;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_async( group, dispatch_get_global_queue( QOS_CLASS_DEFAULT, 0 ), ^{
      @autoreleasepool { probe_worker(); }
    } );
    dispatch_group_wait( group, DISPATCH_TIME_FOREVER );
    dispatch_release( group );
    assert( values[@"recentsnapshots"] == new_history );
    [initial_values release];
    puts( "settings-boundary: native mappings and copy ownership passed" );
    if( worker_accesses ) {
      fprintf( stderr, "settings-boundary: NOT isolated (%u worker preference accesses)\n",
               worker_accesses );
      return 1;
    }
    puts( "settings-boundary: worker isolation passed" );
  }
  return 0;
}
