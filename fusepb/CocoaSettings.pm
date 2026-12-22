# CocoaSettings.pm: Native preference policy for Fuse settings
# Copyright (c) 2003-2026 Fredrick Meunier
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software Foundation,
# Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.

package CocoaSettings;
use strict;
use warnings;

# Slot identities are machine identifiers and bank numbers in the Cocoa
# catalogue, not the spelling of a member in a particular settings_info.
my %slots = (
  rom_16 => 'rom_16_0', rom_48 => 'rom_48_0', rom_tc2048 => 'rom_2048_0',
  rom_tc2068_0 => 'rom_2068_0', rom_tc2068_1 => 'rom_2068_1',
  rom_spec_se_0 => 'rom_se_0', rom_spec_se_1 => 'rom_se_1',
  rom_interface_1 => 'rom_interface1',
);

# These belong to the frontend, never to the release generator input.
my %native = (
  bilinear_filter => [ 'boolean', 0, '', 'bilinear' ],
  full_screen_panorama => [ 'boolean', 1 ],
  preferences_tab => [ 'numeric', 0, '', 'preferencestab' ],
  joy_keyboard => [ 'boolean', 0, '', 'keyboard' ],
  joystick_1 => [ 'string', 'NULL', "'j'" ], joystick_2 => [ 'string', 'NULL' ],
);
for my $n ( 1, 2 ) {
  $native{"joy${n}_number"} = [ 'numeric', 0, '', "joy${n}num" ];
  $native{"joy${n}_xaxis"} = [ 'numeric', 0, '', "joy${n}x" ];
  $native{"joy${n}_yaxis"} = [ 'numeric', 1, '', "joy${n}y" ];
}

my %defaults = (
  joy_prompt => 1, statusbar => 0, mdr_random_len => 0,
  start_scaler_mode => '"normal"', stereo_ay => '"None"',
  speaker_type => '"TV speaker"', disk_try_merge => '"With single-sided drives"',
);
for my $drive ( qw(plus3a plus3b beta128a beta128b beta128c beta128d plusd1 plusd2
                   didaktik80a didaktik80b disciple1 disciple2 opus1 opus2) ) {
  $defaults{"drive_${drive}_type"} = $drive =~ /^(plus3a|opus[12])$/ ?
    '"Single-sided 40 track"' : '"Double-sided 80 track"';
}

sub slot { return $slots{$_[0]} // $_[0]; }
sub native { return exists $native{$_[0]}; }
sub defaults { return %defaults; }

# Only the existing pinned fork has an extra conversion column. Never
# transform a release row before handing it to either upstream generator.
sub pinned {
  my ( $path ) = @_;
  open my $data, '<', $path or die "$path: $!\n";
  while( <$data> ) {
    return 1 if /^rom_48_0,/;
    return 0 if /^rom_48,/;
  }
  die "Unknown settings layout: $path\n";
}

sub fields {
  my ( $path ) = @_;
  my $pinned = pinned( $path );
  open my $data, '<', $path or die "$path: $!\n";
  my %rows;
  while( <$data> ) {
    next if /^\s*(?:#|$)/;
    chomp;
    my ( $name, $type, $default, @rest ) = split /\s*,\s*/;
    next if $name eq 'recent_snapshots' || native( $name );
    shift @rest if $pinned;
    die "Duplicate setting $name\n" if exists $rows{$name};
    $rows{$name} = [ $type, $default, @rest ];
  }
  for my $field ( keys %slots ) {
    my $expected = $pinned ? $slots{$field} : $field;
    die "Missing ROM member: $expected\n" unless exists $rows{$expected};
  }
  # Preserve the Mac keys and launch overrides independently of CLI aliases.
  $rows{joy_prompt}[3] = 'joyprompt';
  $rows{sound_load}[3] = 'sound-load';
  $rows{sound_load}[4] = 'loading-sound';
  $rows{z80_is_cmos}[3] = 'z80-is-cmos';
  for my $name ( keys %native ) { $rows{$name} = $native{$name}; }
  my @fields;
  for my $name ( sort keys %rows ) {
    my ( $type, $default, $short, $option, $key ) = @{$rows{$name}};
    my $slot = slot( $name );
    $option = $slot =~ s/_/-/gr if !$option || $name ne $slot;
    $option = 'rominterfacei' if $slot eq 'rom_interface1';
    $key ||= $option =~ s/-//gr;
    my $convert;
    if( $name =~ /^(stereo_ay|speaker_type)$/ ) {
      $convert = "option_enumerate_string_sound_$name";
    } elsif( $name =~ /^(drive_.*_type|disk_try_merge)$/ ) {
      $convert = "option_enumerate_string_diskoptions_$name";
    }
    push @fields, [ $name, $type, $default, $convert, $short, $option, $key ];
  }
  return @fields;
}

1;
