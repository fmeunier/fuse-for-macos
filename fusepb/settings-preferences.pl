#!/usr/bin/perl
# Generate Cocoa preference registration and persistence from settings.dat.
# Derived from Fuse settings.pl, copyright 2002 Philip Kendall, Fredrick Meunier.
# SPDX-License-Identifier: GPL-2.0-or-later
use strict;
use warnings;

# Preserve the legacy distinction: register initial values for bindings, but
# do not restore or save these launch-time file associations as preferences.
my %launch_file = map { $_ => 1 } qw(
  snapshot tape_file record_file playback_file dck_file if2_file
  simpleide_master_file simpleide_slave_file zxatasp_master_file
  zxatasp_slave_file zxcf_pri_file plus3disk_file betadisk_file
);

my %preferences;
while( <> ) {
  next if /^\s*(?:#|$)/;
  chomp;
  my ( $name, $type, $default, $convert, $short, $option, $key ) = split /\s*,\s*/;
  # History belongs to Open Recent. Autosave is policy, not a user setting.
  next if $name eq 'recent_snapshots' || $name eq 'autosave_settings' || $type eq 'null';
  die "Unknown preference type for $name: $type\n" unless $type =~ /^(boolean|numeric|string)$/;
  unless( defined $key && length $key ) {
    $option ||= $name =~ s/_/-/gr;
    $key = $option =~ s/-//gr;
  }
  $preferences{$name} = [ $type, $key, $convert ];
}

sub emit_values {
  my ( $target, $register ) = @_;
  foreach my $name ( sort keys %preferences ) {
    next if !$register && $launch_file{$name};
    my ( $type, $key ) = @{$preferences{$name}};
    if( $type eq 'boolean' ) {
      print <<"CODE";
  value = settings->$name ? YES : NO;
  [$target setObject:\@(value) forKey:\@"$key"];
CODE
    } elsif( $type eq 'numeric' ) {
      print <<"CODE";
  [$target setObject:\@(settings->$name) forKey:\@"$key"];
CODE
    } else {
      print <<"CODE";
  if( settings->$name )
    [$target setObject:\@(settings->$name) forKey:\@"$key"];
  else
    [$target setObject:\@"" forKey:\@"$key"];
CODE
    }
  }
}

print <<'CODE';
void
cocoa_register_defaults( void )
{
  NSCAssert( [NSThread isMainThread], @"Register preferences on the main thread" );
  const settings_info *settings = &settings_default;
  BOOL value;
  NSMutableDictionary *defaultValues = [NSMutableDictionary dictionary];

CODE
emit_values( 'defaultValues', 1 );
print <<'CODE';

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

CODE
foreach my $name ( sort keys %preferences ) {
  next if $launch_file{$name};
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

int
settings_write_config( settings_info *settings )
{
  NSUserDefaults *currentValues = [NSUserDefaults standardUserDefaults];
  BOOL value;

CODE
emit_values( 'currentValues', 0 );
print <<'CODE';

  [currentValues synchronize];
  return 0;
}

CODE
