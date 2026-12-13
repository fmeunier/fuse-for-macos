/* Link the Deployment settings, options and string objects, not a separately
   generated settings_info. No app launch, real preferences or UI required. */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#include <assert.h>
#include "settings_cocoa.h"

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

static void
probe_worker( void )
{
  settings_info source = { 0 }, copy = { 0 }, replaced = { 0 };
  assert( ![NSThread isMainThread] );
  settings_init_defaults();
  assert( settings_equal( &settings_current, &settings_default ) );
  report( "settings_init_defaults" );
  assert( settings_current_is_owned() );
  settings_dispose_current();
  assert( !settings_current_is_owned() );
  report( "settings_dispose_current" );
  settings_defaults( &source );
  report( "settings_defaults" );
  assert( !strcmp( source.rom_48_0, "48.rom" ) && source.autosave_settings );
  /* The upstream header's SETTINGS_ROM_COUNT is not the slot table size.
     Exercise the Cocoa field spellings and both ends of each table. */
  assert( settings_get_rom_setting( &source, 0, 0 ) == &source.rom_16_0 );
  assert( settings_get_rom_setting( &source, 1, 0 ) == &source.rom_48_0 );
  assert( settings_get_rom_setting( &source, 18, 0 ) == &source.rom_2048_0 );
  assert( settings_get_rom_setting( &source, 19, 0 ) == &source.rom_2068_0 );
  assert( settings_get_rom_setting( &source, 20, 0 ) == &source.rom_2068_1 );
  assert( settings_get_rom_setting( &source, 38, 0 ) == &source.rom_se_0 );
  assert( settings_get_rom_setting( &source, 39, 0 ) == &source.rom_se_1 );
  assert( !settings_get_rom_setting( &source, 40, 0 ) );
  assert( settings_get_rom_setting( &source, 0, 1 ) == &source.rom_interface1 );
  assert( settings_get_rom_setting( &source, 13, 1 ) == &source.rom_uspeech );
  assert( !settings_get_rom_setting( &source, 14, 1 ) );
  settings_set_string( &source.rom_48_0, "/custom.rom" );
  settings_copy( &copy, &source );
  settings_copy( &copy, &copy );
  report( "settings_copy" );
  assert( settings_equal( &copy, &source ) && copy.rom_48_0 != source.rom_48_0 );
  settings_set_string( &source.rom_48_0, "/new.rom" );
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
  assert( !strcmp( replaced.rom_48_0, "/custom.rom" ) );
  settings_free( &replaced );
  assert( !replaced.rom_48_0 );
  settings_free( &replaced );
  report( "settings_free" );
}

int main( void )
{
  @autoreleasepool {
    values = [NSMutableDictionary dictionary];
    observe( [NSUserDefaults class], @selector(standardUserDefaults), @selector(defaults) );
    observe( [NSUserDefaultsController class], @selector(sharedUserDefaultsController), @selector(controller) );
    settings_info prefs = { 0 };
    settings_defaults( &prefs );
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
    assert( !strcmp( prefs.rom_48_0, "48.rom" ) );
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
