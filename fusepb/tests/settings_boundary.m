/* Link the Deployment settings, options and string objects, not a separately
   generated settings_info. No app launch, real preferences or UI required. */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#include <assert.h>
#include "settings_cocoa.h"

static unsigned defaults_calls, controller_calls, worker_accesses;
static NSMutableDictionary *values;
static NSDictionary *initial_values;

/* Class-method replacements in this disposable executable keep the legacy
   worker path observable without actually calling AppKit on the worker. */
@interface PreferencesProbe : NSObject
@end
@implementation PreferencesProbe
+ (id)defaults { defaults_calls++; return [PreferencesProbe class]; }
+ (id)controller { controller_calls++; return [PreferencesProbe class]; }
+ (void)registerDefaults:(NSDictionary *)defaults { [values addEntriesFromDictionary:defaults]; }
+ (void)setInitialValues:(NSDictionary *)defaults {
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
  report( "settings_init_defaults" );
  assert( settings_current_is_owned() );
  settings_dispose_current();
  assert( !settings_current_is_owned() );
  report( "settings_dispose_current" );
  settings_defaults( &source );
  report( "settings_defaults" );
  assert( !strcmp( source.rom_48_0, "48.rom" ) && source.autosave_settings );
  settings_set_string( &source.rom_48_0, "/custom.rom" );
  settings_copy( &copy, &source );
  report( "settings_copy" );
  assert( settings_equal( &copy, &source ) && copy.rom_48_0 != source.rom_48_0 );
  settings_set_string( &source.rom_48_0, "/new.rom" );
  assert( !settings_equal( &source, &copy ) );
  settings_replace( &replaced, &copy );
  report( "settings_replace" );
  settings_free( &source );
  settings_free( &copy );
  assert( !strcmp( replaced.rom_48_0, "/custom.rom" ) );
  settings_free( &replaced );
  assert( !replaced.rom_48_0 );
  report( "settings_free" );
}

int main( int argc, char **argv )
{
  @autoreleasepool {
    values = [NSMutableDictionary dictionary];
    observe( [NSUserDefaults class], @selector(standardUserDefaults), @selector(defaults) );
    observe( [NSUserDefaultsController class], @selector(sharedUserDefaultsController), @selector(controller) );
    settings_info prefs = { 0 };
    settings_defaults( &prefs );
    assert( [initial_values[@"machine"] isEqual:@"48"] );
    assert( [initial_values[@"speed"] intValue] == 100 );
    assert( [initial_values[@"rom480"] isEqual:@"48.rom"] );
    assert( !initial_values[@"recentsnapshots"] );
    values[@"rom480"] = @"";
    values[@"rom1280"] = @"/custom.rom";
    values[@"phantomtypistmode"] = @"Disabled";
    values[@"recentsnapshots"] = @[@"/new.szx", @"/old.z80"];
    assert( !read_config_file( &prefs ) );
    assert( !strcmp( prefs.rom_48_0, "48.rom" ) );
    assert( !strcmp( prefs.rom_128_0, "/custom.rom" ) );
    assert( !strcmp( prefs.phantom_typist_mode, "Disabled" ) );
    /* A newer menu history must survive writing an older core record. */
    NSArray *new_history = @[@"/saved.szx"];
    values[@"recentsnapshots"] = new_history;
    assert( !settings_write_config( &prefs ) );
    assert( values[@"recentsnapshots"] == new_history );
    assert( [values[@"rom1280"] isEqual:@"/custom.rom"] );
    assert( [values[@"phantomtypistmode"] isEqual:@"Disabled"] );
    settings_free( &prefs );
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
      if( argc == 2 && !strcmp( argv[1], "--require-isolation" ) ) return 1;
    } else {
      puts( "settings-boundary: worker isolation passed" );
    }
  }
  return 0;
}
