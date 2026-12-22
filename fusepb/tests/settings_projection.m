/* settings_projection.m: Compare Cocoa preferences across Fuse releases
   Copyright (c) 2026 Fredrick Meunier

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License
   along with this program; if not, write to the Free Software Foundation,
   Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
*/

#import <Cocoa/Cocoa.h>

#include <assert.h>
#include "settings_cocoa.h"

/* Exercise the same read methods as a Settings draft without opening any
   preference domain or consulting the invoking user's defaults. */
@interface ProjectionStore : NSObject
@property(nonatomic, copy) NSDictionary *values;
@end
@implementation ProjectionStore
- (BOOL)boolForKey:(NSString *)key { return [self.values[key] boolValue]; }
- (NSInteger)integerForKey:(NSString *)key { return [self.values[key] integerValue]; }
- (NSString *)stringForKey:(NSString *)key { return self.values[key]; }
@end

int
main( int argc, char **argv )
{
  @autoreleasepool {
    assert( argc == 2 );
    NSDictionary *registered = cocoa_registered_defaults();
    NSDictionary *reset = cocoa_preference_values( &settings_default );
    assert( registered.count == 267 && reset.count == 254 );
    for( NSString *key in reset ) assert( [registered[key] isEqual:reset[key]] );
    assert( !registered[@"autosavesettings"] && !registered[@"recentsnapshots"] );
    assert( [registered[@"joyprompt"] boolValue] && ![registered[@"statusbar"] boolValue] );
    assert( [registered[@"graphicsfilter"] isEqual:@"normal"] );
    assert( ![registered[@"mdrrandomlen"] boolValue] );
    assert( [registered[@"fullscreenpanorama"] boolValue] && ![registered[@"bilinear"] boolValue] );
    ProjectionStore *store = [ProjectionStore new];
    NSMutableDictionary *edited = [NSMutableDictionary dictionaryWithDictionary:registered];
    for( NSString *key in registered ) {
      if( [key hasPrefix:@"rom"] ) edited[key] = [@"/custom/" stringByAppendingString:key];
    }
    [edited addEntriesFromDictionary:@{ @"joy1num": @2, @"joy2y": @3, @"keyboard": @YES,
                                        @"joystick1": @"Pad", @"bilinear": @YES,
                                        @"preferencestab": @4, @"speed": @137 }];
    store.values = edited;
    settings_info core = { 0 };
    cocoa_native_settings local = { 0 };
    settings_defaults( &core );
    cocoa_read_native_settings( &local, (NSUserDefaults *)store );
    assert( !cocoa_read_preferences( &core, (NSUserDefaults *)store ) );
    assert( local.joy1_number == 2 && local.joy2_yaxis == 3 && local.joy_keyboard );
    assert( local.bilinear_filter && local.preferences_tab == 4 && !cocoa_adapter.joy1_number );
    assert( !strcmp( *settings_get_rom_setting( &core, 1, 0 ), "/custom/rom480" ) );
    assert( !strcmp( *settings_get_rom_setting( &core, 0, 1 ), "/custom/rominterfacei" ) );
    NSDictionary *result = cocoa_project_preferences( &core, &local );
    for( NSString *key in reset ) assert( [result[key] isEqual:edited[key]] );
    cocoa_merge_native_values( &local, @{ @"joy1num": @1, @"bilinear": @NO } );
    assert( local.joy1_number == 1 && !local.bilinear_filter && core.emulation_speed == 137 );
    cocoa_clear_native_settings( &local );
    settings_free( &core );
    assert( [result[@"joystick1"] isEqual:@"Pad"] );
    NSDictionary *report = @{ @"registered": registered, @"reset": reset, @"readback": result };
    assert( [report writeToURL:[NSURL fileURLWithPath:@(argv[1])] error:NULL] );
    [store release];
  }
  return 0;
}
