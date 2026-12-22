#!/usr/bin/perl -w

# Generate settings_cocoa.h or the ROM editor bindings from settings.dat.
# Copyright (c) 2002-2003 Philip Kendall, Fredrick Meunier

# $Id$

# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.

# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.

# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software
# Foundation, Inc., 49 Temple Place, Suite 330, Boston, MA 02111-1307 USA

# Author contact information:

# E-mail: pak21-fuse@srcf.ucam.org

use strict;

use lib 'perl';

use Fuse;
use FindBin qw($Bin);
use lib $Bin;
use CocoaSettings;

my $bindings = @ARGV && $ARGV[0] eq '--bindings';
shift if $bindings;
my ( %options, %machine_roms );
my @fields = CocoaSettings::fields( $ARGV[0] );
for my $row ( @fields ) {
  my ( $field, $type, $default ) = @$row;
  next unless $field =~ /^rom_/;
  my $name = CocoaSettings::slot( $field );
  die "Invalid ROM field: $name\n" if $type ne 'string' || exists $options{$name};
  $options{$name} = { default => $default, field => $field };
  if( $name =~ /^rom_(.*)_(\d+)$/ ) {
    $machine_roms{$1}[$2] = $name;
  }
}
for my $machine ( keys %machine_roms ) {
  my $slots = $machine_roms{$machine};
  die "Unsupported ROM layout: $machine\n" if @$slots > 4 || grep { !defined } @$slots;
}
if( $bindings ) {
  emit_bindings();
  exit 0;
}

print Fuse::GPL( 'settings_cocoa.h: Handling configuration settings',
		 'Copyright (c) 2001-2003 Philip Kendall, Fredrick Meunier' );

print << 'CODE';

#ifndef FUSE_SETTINGS_COCOA_H
#define FUSE_SETTINGS_COCOA_H

CODE
print "#define COCOA_PINNED_SETTINGS " . CocoaSettings::pinned( $ARGV[0] ) . "\n";
print "typedef struct cocoa_native_settings {\n";
for my $row ( @fields ) {
  my ( $name, $type ) = @$row;
  next unless CocoaSettings::native( $name );
  print $type eq 'string' ? "  char *$name;\n" : "  int $name;\n";
}
print <<'CODE';
  int typist_disabled, requested_auto_load;
} cocoa_native_settings;

/* Initialized before the worker starts; owned by that worker thereafter. */
extern cocoa_native_settings cocoa_adapter;
void cocoa_clear_native_settings( cocoa_native_settings *native );

#ifdef __OBJC__
#include <strings.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSUserDefaults.h>
#import <Foundation/NSString.h>

#include "settings.h"
#include "fuse-host-settings.h"

/* Disabled is a native mode, not a valid released phantom typist string.
   Only translate detached candidates. Do not change the active preference
   until the worker accepts the transaction. */
static inline void
cocoa_prepare_typist( settings_info *settings, cocoa_native_settings *native )
{
  native->requested_auto_load = settings->auto_load;
  native->typist_disabled = settings->phantom_typist_mode &&
    !strcasecmp( settings->phantom_typist_mode, "Disabled" );
  if( native->typist_disabled ) {
    settings->auto_load = 0;
    settings_set_string( &settings->phantom_typist_mode, "Auto" );
  }
}

/* Worker only, after releasing any held keyboard translations. */
static inline void
cocoa_set_keyboard_joystick( int enabled )
{
  cocoa_adapter.joy_keyboard = enabled;
#if COCOA_PINNED_SETTINGS
  settings_current.joy_keyboard = enabled;
#endif
}

/* Worker only. Inputs are borrowed snapshots, not live settings. On success
   the caller owns *candidate and must use fuse_host_free_settings(). Machine
   selection is separate; this function does not authorize or apply edits. */
fuse_host_operation_result cocoa_build_runtime_candidate(
  const settings_info *baseline, const settings_info *edited,
  settings_info **candidate );

/* Project a worker-owned record without accessing a preference store.
   The reverse conversion reads only the caller-supplied store. */
NSDictionary *cocoa_preference_values( const settings_info *settings );
NSDictionary *cocoa_project_preferences( const settings_info *settings,
                                        const cocoa_native_settings *native );
void cocoa_read_native_settings( cocoa_native_settings *native, NSUserDefaults *defaults );
void cocoa_merge_runtime_values( settings_info *target, NSDictionary *values );
void cocoa_merge_adapter_values( settings_info *target, NSDictionary *values );
void cocoa_merge_native_values( cocoa_native_settings *target, NSDictionary *values );
int cocoa_read_preferences( settings_info *settings, NSUserDefaults *defaults );
int read_config_file( settings_info *settings );
/* Returns the index of the first non-option argument. */
int cocoa_parse_launch_options( settings_info *settings, int argc, char **argv,
                                int *explicit_machine );

/* Main thread only, before loading the application bindings. */
NSDictionary *cocoa_registered_defaults( void );
void cocoa_register_defaults( void );

NSMutableArray*
settings_set_rom_array( settings_info *settings );
void
settings_get_rom_array( settings_info *settings, NSArray *machineroms );
NSInteger
machineroms_compare( id dict1, id dict2, void *context );

CODE

# The engine passes only a logical name to acquire_rom. Keep the slot's
# fallback and size policy alongside its field, not keyed by filename.
# SP0256 speech data is read directly by uspeech_load_sp0256_rom().
my %peripheral_size = (
  beta128 => 0x4000, didaktik80 => 0x3800, uspeech => 0x0800,
  map { $_ => 0x2000 } qw(interface1 plusd disciple multiface1 multiface128
                          multiface3 opus speccyboot ttx2000s usource)
);
print "#define COCOA_HOST_ROM_SLOTS(X)";
for my $field ( sort keys %options ) {
  next if $field eq 'rom_sp0256';
  my $id = $field =~ s/^rom_//r;
  my $length = $id =~ /_\d+$/ ? ( $id =~ /^(?:ts)?2068_1$/ ? 0x2000 : 0x4000 )
                              : $peripheral_size{$id};
  die "Missing ROM size for $field\n" unless $length;
  my $alternate = $id eq 'interface1' ? 0x4000 : 0;
  my $machine = $id =~ /^(.*)_\d+$/ ? qq("$1") : 'NULL';
  printf " \\\n  X( %s, %s, 0x%04x, 0x%04x, %s )", $options{$field}->{field}, $options{$field}->{default}, $length, $alternate, $machine;
}
print "\n\n";

print << 'CODE';
#endif /* __OBJC__ */
#endif                          /* #ifndef FUSE_SETTINGS_COCOA_H */
CODE

# Keep the peripheral editor order independent of the core ROM table. Each
# row supplies the same ordered fields for display and for export.
sub emit_bindings {
  my @peripherals = (
    [ 'beta128', 'Beta 128' ],
    [ 'didaktik80', 'Didaktik 80' ],
    [ 'disciple', 'DISCiPLE' ],
    [ 'interface1', 'Sinclair Interface 1' ],
    [ 'multiface1', 'Multiface One' ],
    [ 'multiface128', 'Multiface 128' ],
    [ 'multiface3', 'Multiface 3' ],
    [ 'opus', 'Opus Discovery' ],
    [ 'plusd', '+D' ],
    [ 'uspeech', 'Currah \u03bcSpeech', 'rom_sp0256' ],
    [ 'usource', 'Currah \u03bcSource' ],
  );
  print <<'CODE';
/* Comparison function to sort the machineroms array */
NSInteger
machineroms_compare( id dict1, id dict2, void *context )
{
  NSUInteger first = [[dict1 objectForKey:@"machine"] catalogueIndex];
  NSUInteger second = [[dict2 objectForKey:@"machine"] catalogueIndex];
  if( first < second ) return NSOrderedAscending;
  if( first > second ) return NSOrderedDescending;
  return NSOrderedSame;
}

static NSString *
settings_rom_path_string( const char *path )
{
  return path ? @(path) : @"";
}

NSMutableArray*
settings_set_rom_array( settings_info *settings )
{
  NSMutableArray *machineroms = [NSMutableArray array];
  NSMutableDictionary *roms;
  Machine *machine;

CODE
  for my $id ( sort keys %machine_roms ) {
    print <<"CODE";
  machine = [Machine machineForIdentifier:\@"$id"];
  roms = [NSMutableDictionary dictionaryWithObjectsAndKeys:
    machine, \@"machine",
    [machine machineName], \@"display_name",
CODE
    emit_slots( $machine_roms{$id} );
  }
  print "  [machineroms sortUsingFunction:machineroms_compare context:nil];\n\n";
  for my $row ( @peripherals ) {
    my ( $id, $label, @extra ) = @$row;
    print <<"CODE";
  roms = [NSMutableDictionary dictionaryWithObjectsAndKeys:
    \@"$label", \@"display_name",
    \@"$id", \@"special_type",
CODE
    emit_slots( [ "rom_$id", @extra ] );
  }
  print <<'CODE';
  return machineroms;
}

void
settings_get_rom_array( settings_info *settings, NSArray *machineroms )
{
  for( NSDictionary *row in machineroms ) {
    /* Normalise the exported copy, not the values displayed by the editor. */
    NSMutableDictionary *roms = [[row mutableCopy] autorelease];
    for( int i = 0; i < 4; i++ ) {
      NSString *key = [NSString stringWithFormat:@"rom%d", i];
      NSString *value = [roms objectForKey:key];
      NSString *fallback = [roms objectForKey:[@"default_" stringByAppendingString:key]];
      if( value && ![value length] && fallback ) [roms setObject:fallback forKey:key];
    }
    NSString *special_type = [roms objectForKey:@"special_type"];
    NSString *display_name = [roms objectForKey:@"display_name"];
CODE
  for my $row ( @peripherals ) {
    my ( $id, $label, @extra ) = @$row;
    if( $id eq 'uspeech' ) {
      # Older rows identified this device by name, using either mu character.
      print <<'CODE';
    if( [special_type isEqualToString:@"uspeech"] ||
        [display_name isEqualToString:@"Currah \u03bcSpeech"] ||
        [display_name isEqualToString:@"Currah \u00b5Speech"] ) {
CODE
    } else {
      print "    if( [special_type isEqualToString:\@\"$id\"] ) {\n";
    }
    export_slots( [ "rom_$id", @extra ] );
    print "      continue;\n    }\n";
  }
  print <<'CODE';
    Machine *machine = [roms objectForKey:@"machine"];
    if( !machine ) continue;
    NSString *identifier = machine.identifier;
CODE
  for my $id ( sort keys %machine_roms ) {
    print "    if( [identifier isEqualToString:\@\"$id\"] ) {\n";
    export_slots( $machine_roms{$id} );
    print "      continue;\n    }\n";
  }
  print "  }\n}\n\n";
}

sub emit_slots {
  my ( $slots ) = @_;
  for my $i ( 0 .. $#$slots ) {
    my $field = $slots->[$i];
    die "Missing ROM field: $field\n" unless exists $options{$field};
    $field = $options{$field}->{field};
    print <<"CODE";
    settings_rom_path_string( settings->$field ), \@"rom$i",
    \@(settings_default.$field), \@"default_rom$i",
CODE
  }
  print "    NULL];\n  [machineroms addObject:roms];\n\n";
}

sub export_slots {
  my ( $slots ) = @_;
  for my $i ( 0 .. $#$slots ) {
    my $field = $options{$slots->[$i]}->{field};
    print <<"CODE";
      settings_set_string( &settings->$field, [[roms objectForKey:\@"rom$i"] UTF8String] );
CODE
  }
}
