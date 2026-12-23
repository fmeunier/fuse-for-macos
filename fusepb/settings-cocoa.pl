#!/usr/bin/perl
# Generate only the Cocoa bindings. The upstream scripts generate the core
# implementation and header directly from the same settings.dat.
use strict;
use warnings;
use FindBin qw($Bin);

sub generate {
  my ( $script, @args ) = @_;
  system( $^X, '-Iperl', "$Bin/$script", @args ) == 0 or die "$script failed\n";
}

my ( $data, $options ) = @ARGV;
generate( 'settings-startup.pl', $data );
generate( 'settings-preferences.pl', $data, $options || 'ui/options.dat' );
generate( 'settings-cocoa-header.pl', '--bindings', $data );
