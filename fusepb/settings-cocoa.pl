#!/usr/bin/perl
# Temporary adapter for the Cocoa settings.pl used with Fuse 1.10.2.
# Run from the Fuse source directory. Keep the generated native key/value
# mappings, but separate registration from the core's ownership operations.
# Remove this adapter when the core uses the unmodified upstream generator.
use strict;
use warnings;
use File::Temp qw(tempfile);

my ( $data, $options ) = @ARGV;
open my $source, '<', $data or die "$data: $!\n";
my ( $filtered, $path ) = tempfile( TMPDIR => 1, UNLINK => 1 );
while( <$source> ) {
  # Open Recent is owned and persisted by FuseController.
  next if /^recent_snapshots,/;
  print $filtered $_ or die "$path: $!\n";
}
close $filtered or die "$path: $!\n";

open my $generator, '-|', $^X, '-Iperl', 'settings.pl', $path, $options
  or die "Cannot run settings.pl: $!\n";
my $code = do { local $/; <$generator> };
close $generator or die "settings.pl failed\n";

# Match only the legacy prologue. Fail the build rather than silently putting
# NSUserDefaultsController back on the worker after a generator change.
my $legacy = <<'LEGACY';
void settings_defaults( settings_info *settings )
{
  BOOL value;

  NSMutableDictionary *defaultValues = [NSMutableDictionary dictionary];

  settings_copy_internal( settings, &settings_default );
LEGACY
my $separate = <<'SEPARATE';
void settings_defaults( settings_info *settings )
{
  settings_replace( settings, &settings_default );
}

void
cocoa_register_defaults( void )
{
  NSCAssert( [NSThread isMainThread], @"Register preferences on the main thread" );
  const settings_info *settings = &settings_default;
  BOOL value;
  NSMutableDictionary *defaultValues = [NSMutableDictionary dictionary];
SEPARATE
$code =~ s/\Q$legacy\E/$separate/ or die "Unexpected settings_defaults implementation\n";

# Autosave is a launch policy, not a native preference. Keep the enabled
# core default and the test runner's --no-autosave-settings override. Never
# restore a stale value over either one, including when closing Settings.
for my $dictionary ( qw(defaultValues currentValues) ) {
  my $write = <<"WRITE";
  value = settings->autosave_settings ? YES : NO;
  [$dictionary setObject:\@(value) forKey:\@"autosavesettings"];
WRITE
  $code =~ s/\Q$write\E// or die "Unexpected $dictionary autosave mapping\n";
}
my $read = <<'READ';
  settings->autosave_settings = [defaults boolForKey:@"autosavesettings"] ? 1 : 0;
READ
$code =~ s/\Q$read\E// or die "Unexpected autosave read mapping\n";

# The internal copier already replaces owned values and handles self-copy.
$code =~ s/^  settings_defaults\( dest \);\n(?=  settings_copy_internal\( dest, src \);)//m
  or die "Unexpected settings_copy implementation\n";
print $code;
