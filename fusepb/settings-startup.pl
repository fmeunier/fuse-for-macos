#!/usr/bin/perl
# Cocoa legacy startup policy, derived from Fuse settings.pl.
# Copyright 2002 Philip Kendall, Fredrick Meunier
# SPDX-License-Identifier: GPL-2.0-or-later
use strict;
use warnings;
use FindBin qw($Bin);
use lib $Bin;
use CocoaSettings;

# Keep the existing macOS launch overrides for native tests and legacy startup.
# Use the schema for both the getopt table and the destination of each value.
# Do not pull in the legacy filesystem codec or its configuration search path.
my %fields;
for my $row ( CocoaSettings::fields( $ARGV[0] ) ) {
  my ( $name, $type, $default, $convert, $short, $option ) = @$row;
  $fields{$name} = [ $type, $short, $option ];
}

print <<'CODE';
#include "config.h"
#include <getopt.h>
#include <stdlib.h>
#include <string.h>

#import <Cocoa/Cocoa.h>
#import "CAMachines.h"

#include "machine.h"
#include <options.h>
#include "settings_cocoa.h"

/* One invocation per launch. Apply arguments to a caller-owned record after
   preference loading, without acquiring or disposing global core settings.
   getopt may permute argv; the unconsumed tail belongs to media handling. */
int
cocoa_parse_launch_options( settings_info *settings, int argc, char **argv,
                            int *explicit_machine )
{
  int option;
  struct option long_options[] = {
CODE
my $next = 256;
my @cases;
for my $name ( sort keys %fields ) {
  my ( $type, $short, $option ) = @{$fields{$name}};
  my $field = CocoaSettings::native( $name ) ? "cocoa_adapter.$name" : "settings->$name";
  if( $type eq 'boolean' ) {
    print <<"CODE";
    {    "$option", 0, &($field), 1 },
    { "no-$option", 0, &($field), 0 },
CODE
    next;
  }
  $short ||= $next++;
  next if $type eq 'null';
  die "Unsupported launch field: $name\n" unless $type eq 'string' || $type eq 'numeric';
  print "    { \"$option\", 1, NULL, $short },\n";
  my $assign = $type eq 'string' ? "settings_set_string( &$field, optarg )"
                                 : "$field = atoi( optarg )";
  push @cases, "    case $short: $assign; break;\n";
}
print <<'CODE';
    { "help", 0, NULL, 'h' },
    { "version", 0, NULL, 'V' },
    { 0, 0, 0, 0 }
  };

  *explicit_machine = 0;
  while( ( option = getopt_long( argc, argv, "d:hm:o:p:f:r:s:t:v:g:j:V",
                                 long_options, NULL ) ) != -1 ) {
    if( option == 'm' ) *explicit_machine = 1;
    switch( option ) {
    case 0: break;
CODE
print @cases;
print <<'CODE';
    case 'h': settings->show_help = 1; break;
    case 'V': settings->show_version = 1; break;
    case ':':
    case '?': break;
    }
  }
  return optind;
}

int
settings_init( int *first_arg, int argc, char **argv )
{
  int error, explicit_machine;
  settings_init_defaults();
  settings_current.autosave_settings = 1;
  error = read_config_file( &settings_current );
  if( error ) return error;
  *first_arg = cocoa_parse_launch_options( &settings_current, argc, argv, &explicit_machine );
  return 0;
}

void
settings_end( int save )
{
  if( save && settings_current_is_owned() && settings_current.autosave_settings )
    settings_write_config( &settings_current );
  settings_dispose_current();
  cocoa_clear_native_settings( &cocoa_adapter );
}

CODE
