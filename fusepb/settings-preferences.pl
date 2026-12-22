#!/usr/bin/perl
# Generate Cocoa preference registration and persistence from settings.dat.
# Derived from Fuse settings.pl, copyright 2002 Philip Kendall, Fredrick Meunier.
# SPDX-License-Identifier: GPL-2.0-or-later
use strict;
use warnings;
use FindBin qw($Bin);
use lib $Bin;
use CocoaSettings;

# Preserve the legacy distinction: register initial values for bindings, but
# do not restore or save these launch-time file associations as preferences.
my %launch_file = map { $_ => 1 } qw(
  snapshot tape_file record_file playback_file dck_file if2_file
  simpleide_master_file simpleide_slave_file zxatasp_master_file
  zxatasp_slave_file zxcf_pri_file plus3disk_file betadisk_file
);

my $runtime_path = pop @ARGV;
my %preferences;
my %defaults = CocoaSettings::defaults();
for my $row ( CocoaSettings::fields( $ARGV[0] ) ) {
  my ( $name, $type, $default, $convert, $short, $option, $key ) = @$row;
  # History belongs to Open Recent. Autosave is policy, not a user setting.
  next if $name eq 'recent_snapshots' || $name eq 'autosave_settings' || $type eq 'null';
  die "Unknown preference type for $name: $type\n" unless $type =~ /^(boolean|numeric|string)$/;
  $preferences{$name} = [ $type, $key, $convert, $default ];
}

sub emit_values {
  my ( $target, $register ) = @_;
  foreach my $name ( sort keys %preferences ) {
    next if !$register && $launch_file{$name};
    my ( $type, $key ) = @{$preferences{$name}};
    my $source = CocoaSettings::native( $name ) ? "native->$name" : "settings->$name";
    if( exists $defaults{$name} ) {
      $source = "(settings == &settings_default ? $defaults{$name} : $source)";
    }
    if( $type eq 'boolean' ) {
      print <<"CODE";
  value = $source ? YES : NO;
  [$target setObject:\@(value) forKey:\@"$key"];
CODE
    } elsif( $type eq 'numeric' ) {
      print <<"CODE";
  [$target setObject:\@($source) forKey:\@"$key"];
CODE
    } else {
      print <<"CODE";
  if( $source )
    [$target setObject:\@($source) forKey:\@"$key"];
  else
    [$target setObject:\@"" forKey:\@"$key"];
CODE
    }
  }
}

print "cocoa_native_settings cocoa_adapter;\n";
print "static const cocoa_native_settings native_defaults = {\n";
for my $name ( sort keys %preferences ) {
  print "  .$name = $preferences{$name}[3],\n" if CocoaSettings::native( $name );
}
print <<'CODE';
};

void
cocoa_clear_native_settings( cocoa_native_settings *native )
{
  settings_set_string( &native->joystick_1, NULL );
  settings_set_string( &native->joystick_2, NULL );
  *native = native_defaults;
}

NSDictionary *
cocoa_registered_defaults( void )
{
  const settings_info *settings = &settings_default;
  const cocoa_native_settings *native = &native_defaults;
  BOOL value;
  NSMutableDictionary *defaultValues = [NSMutableDictionary dictionary];

CODE
emit_values( 'defaultValues', 1 );
print <<'CODE';

  return [NSDictionary dictionaryWithDictionary:defaultValues];
}

void
cocoa_register_defaults( void )
{
  NSCAssert( [NSThread isMainThread], @"Register preferences on the main thread" );
  NSDictionary *defaultValues = cocoa_registered_defaults();
  [[NSUserDefaults standardUserDefaults] registerDefaults:defaultValues];
  [[NSUserDefaultsController sharedUserDefaultsController] setInitialValues:defaultValues];
}

/* An empty custom ROM path selects the built-in ROM. */
static const char *
settings_rom_path_value( NSString *path, const char *default_path )
{
  return [path length] ? [path UTF8String] : default_path;
}

int
read_config_file( settings_info *settings )
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  cocoa_read_native_settings( &cocoa_adapter, defaults );
  return cocoa_read_preferences( settings, defaults );
}

void
cocoa_read_native_settings( cocoa_native_settings *native, NSUserDefaults *defaults )
{
CODE
for my $name ( sort keys %preferences ) {
  next unless CocoaSettings::native( $name );
  my ( $type, $key ) = @{$preferences{$name}};
  if( $type eq 'string' ) {
    print "  settings_set_string( &native->$name, [[defaults stringForKey:\@\"$key\"] UTF8String] );\n";
  } else {
    my $getter = $type eq 'boolean' ? 'boolForKey' : 'integerForKey';
    print "  native->$name = (int)[defaults $getter:\@\"$key\"];\n";
  }
}
print <<'CODE';
}

int
cocoa_read_preferences( settings_info *settings, NSUserDefaults *defaults )
{
CODE
foreach my $name ( sort keys %preferences ) {
  next if $launch_file{$name} || CocoaSettings::native( $name );
  my ( $type, $key, $convert ) = @{$preferences{$name}};
  if( $type eq 'boolean' ) {
    print <<"CODE";
  settings->$name = [defaults boolForKey:\@"$key"] ? 1 : 0;
CODE
  } elsif( $type eq 'numeric' ) {
    print <<"CODE";
  settings->$name = (int)[defaults integerForKey:\@"$key"];
CODE
  } elsif( $name =~ /^rom_/ ) {
    print <<"CODE";
  settings_set_string( &settings->$name,
    settings_rom_path_value( [defaults stringForKey:\@"$key"],
                             settings_default.$name ) );
CODE
  } else {
    my $value = qq{[[defaults stringForKey:\@"$key"] UTF8String]};
    $value = "$convert( $value )" if $convert;
    print <<"CODE";
  if( [[defaults stringForKey:\@"$key"] isEqualToString:\@""] ) {
    settings_set_string( &settings->$name, NULL );
  } else {
    settings_set_string( &settings->$name, $value );
  }
CODE
  }
}
print <<'CODE';

  return 0;
}

NSDictionary *
cocoa_preference_values( const settings_info *settings )
{
  return cocoa_project_preferences( settings, &native_defaults );
}

NSDictionary *
cocoa_project_preferences( const settings_info *settings, const cocoa_native_settings *native )
{
  NSMutableDictionary *currentValues = [NSMutableDictionary dictionary];
  BOOL value;

CODE
emit_values( 'currentValues', 0 );
print <<'CODE';

  return [NSDictionary dictionaryWithDictionary:currentValues];
}

int
settings_write_config( settings_info *settings )
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSDictionary *values = cocoa_project_preferences( settings, &cocoa_adapter );
  for( NSString *key in values ) [defaults setObject:values[key] forKey:key];
  [defaults synchronize];
  return 0;
}

/* Compare values, not the addresses of independently owned strings. */
static int
cocoa_string_changed( const char *before, const char *after )
{
  return before != after && ( !before || !after || strcmp( before, after ) );
}

fuse_host_operation_result
cocoa_build_runtime_candidate( const settings_info *baseline,
                               const settings_info *edited,
                               settings_info **candidate )
{
  settings_info *copy;
  int peripherals, rom_only;
  fuse_host_operation_result result;

  if( !candidate ) return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  *candidate = NULL;
  if( !baseline || !edited ) return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  result = fuse_host_copy_settings( &copy );
  if( result != FUSE_HOST_OPERATION_OK ) return result;

CODE

# Match the runtime surface of the tagged generator, not every preference
# registered with Cocoa. Validation of values remains the core's job.
my %runtime = map { $_ => 1 } qw(printer_graphics_filename printer_text_filename);
open my $dialogs, '<', $runtime_path or die "$runtime_path: $!\n";
while( <$dialogs> ) {
  $runtime{$1} = 1 if /^(?:Checkbox|Entry|Combo),[^,]*,\s*(\w+)\s*,/;
}
close $dialogs;
$runtime{$_} = 1 for grep { /^rom_/ } keys %preferences;
delete @runtime{qw(autosave_settings full_screen statusbar start_machine)};
for my $name ( sort keys %runtime ) {
  die "Unexpected runtime field: $name\n" unless exists $preferences{$name} && !$launch_file{$name};
  if( $preferences{$name}[0] eq 'string' ) {
    print <<"CODE";
  if( cocoa_string_changed( baseline->$name, edited->$name ) )
    settings_set_string( &copy->$name, edited->$name );
CODE
  } else {
    print <<"CODE";
  if( baseline->$name != edited->$name ) copy->$name = edited->$name;
CODE
  }
}
print <<'CODE';

  if( !settings_check_runtime( copy, 0, &peripherals, &rom_only ) ) {
    fuse_host_free_settings( copy );
    return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  }
  *candidate = copy;
  return FUSE_HOST_OPERATION_OK;
}

CODE

# Decode only the keys owned by the editor, never startup files or commands.
# Adapter edits must wait for a successful host transaction.
my @adapter = qw(preferences_tab statusbar bilinear_filter full_screen_panorama
                 start_scaler_mode joystick_keyboard_output);
for my $slot ( 1, 2 ) {
  push @adapter, "joy${slot}_number", "joy${slot}_xaxis", "joy${slot}_yaxis",
                 "joystick_${slot}_output";
  push @adapter, map { "joystick_${slot}_fire_$_" } 1 .. 15;
}
for my $group ( 'runtime', 'adapter', 'native' ) {
  my @fields = $group eq 'runtime' ? ( sort keys %runtime, 'start_machine' ) :
    grep { CocoaSettings::native( $_ ) == ( $group eq 'native' ) } @adapter;
  my $record = $group eq 'native' ? 'cocoa_native_settings' : 'settings_info';
  print "void\ncocoa_merge_${group}_values( $record *target, NSDictionary *values )\n{\n";
  for my $name ( @fields ) {
    die "Unsupported $group edit: $name\n" unless exists $preferences{$name};
    my ( $type, $key ) = @{$preferences{$name}};
    if( $type eq 'string' ) {
      print <<"CODE";
  if( values[\@"$key"] ) {
    NSString *value = values[\@"$key"];
    settings_set_string( &target->$name, value.length ? value.UTF8String : NULL );
  }
CODE
    } else {
      print <<"CODE";
  if( values[\@"$key"] ) target->$name = [values[\@"$key"] intValue];
CODE
    }
  }
  print "}\n\n";
}
