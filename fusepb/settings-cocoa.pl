#!/usr/bin/perl
# Run from the Fuse source directory. The two core generators must always
# consume the same schema, independently of the frontend's preference policy.
use strict;
use warnings;
use File::Temp qw(tempfile);
use FindBin qw($Bin);
use lib $Bin;
use CocoaSettings;

sub generate {
  my ( $script, @args ) = @_;
  system( $^X, '-Iperl', $script, @args ) == 0 or die "$script failed\n";
}

my ( $mode, $data, $options ) = @ARGV;
if( $mode eq '--native' ) {
  generate( "$Bin/settings-startup.pl", $data );
  generate( "$Bin/settings-preferences.pl", $data, $options || 'ui/options.dat' );
  generate( "$Bin/settings-cocoa-header.pl", '--bindings', $data );
  exit 0;
}

die "Unknown settings mode: $mode\n" unless $mode =~ /^--(header|core|schema)$/;
unless( CocoaSettings::pinned( $data ) ) {
  if( $mode eq '--schema' ) {
    open my $source, '<', $data or die "$data: $!\n";
    print while <$source>;
  } elsif( $mode eq '--header' ) {
    generate( 'settings-header.pl', $data );
  } else {
    generate( 'settings.pl', $data, $options );
  }
  exit 0;
}

# Only the pinned fork carries the obsolete conversion column and NSArray.
open my $source, '<', $data or die "$data: $!\n";
my ( $filtered, $path ) = tempfile( TMPDIR => 1, UNLINK => 1 );
while( <$source> ) {
  next if /^\s*(?:#|$)/;
  chomp;
  my @fields = split /\s*,\s*/, $_, -1;
  next if $fields[0] eq 'recent_snapshots';
  splice @fields, 3, 1 if @fields > 3;
  my $line = join( ', ', @fields ) . "\n";
  if( $mode eq '--schema' ) {
    print $line;
  } else {
    print $filtered $line or die "$path: $!\n";
  }
}
close $filtered or die "$path: $!\n";
generate( 'settings-header.pl', $path ) if $mode eq '--header';
generate( 'settings.pl', $path, $options ) if $mode eq '--core';
