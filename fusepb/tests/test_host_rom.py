#!/usr/bin/env python3
"""Exercise the native host ROM resolver without starting Fuse or touching defaults."""
from pathlib import Path
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
DEPS = ROOT / 'fusepb/build/Fuse.build/DerivedSources/deps'
RESOURCES = ROOT / 'fusepb/build/Deployment/Fuse.app/Contents/Resources'

PROBE = r'''
#include <config.h>
#include <assert.h>
#include "HostROM.h"

static void
check( const char *root, cocoa_rom_slot slot, const char *configured,
       int custom, size_t size, unsigned char value )
{
  fuse_host_rom rom;
  assert( !cocoa_resolve_rom( root, &slot, configured, &rom ) );
  assert( rom.custom == custom && rom.length == size );
  assert( rom.data && rom.context && rom.release );
  for( size_t i = 0; i < size; i++ ) assert( rom.data[i] == value );
  rom.release( rom.context );
}

int
main( int argc, char **argv )
{
  const cocoa_rom_slot machine = { "48.rom", 16384, 0 };
  const cocoa_rom_slot if1 = { "if1-2.rom", 8192, 16384 };
  const char *root = argv[1], *override = argv[2];
  fuse_host_rom a, b;
  assert( argc == 4 );
  assert( !cocoa_resolve_rom( argv[3], &machine, NULL, &a ) );
  assert( a.length == 16384 && !a.custom );
  a.release( a.context );
  check( root, machine, NULL, 0, 16384, 1 );
  check( root, machine, "", 0, 16384, 1 );
  check( root, machine, "48.rom", 0, 16384, 1 );
  check( root, machine, "alt.rom", 1, 16384, 2 );
  check( root, machine, override, 1, 16384, 3 );
  check( root, machine, "if1-2.rom", 0, 16384, 1 );
  check( root, machine, "empty.rom", 0, 16384, 1 );
  check( root, machine, "fifo", 0, 16384, 1 );
  check( root, machine, root, 0, 16384, 1 );
  check( root, machine, "cwd.rom", 0, 16384, 1 );
  check( root, machine, "../cwd.rom", 0, 16384, 1 );
  check( root, if1, "", 0, 8192, 4 );
  check( root, if1, override, 1, 16384, 3 );

  /* Independent acquisitions survive deletion and release in either order. */
  assert( !cocoa_resolve_rom( root, &machine, override, &a ) );
  assert( !cocoa_resolve_rom( root, &machine, override, &b ) );
  assert( !unlink( override ) );
  a.release( a.context );
  assert( b.data[0] == 3 && b.data[16383] == 3 );
  b.release( b.context );
  check( root, machine, override, 0, 16384, 1 );
  assert( !unlink( "bundle/48.rom" ) );
  assert( cocoa_resolve_rom( root, &machine, override, &b ) );
  assert( !b.data && !b.length && !b.release && !b.context );
  check( root, machine, "alt.rom", 1, 16384, 2 );
  return 0;
}
'''


def main():
  with tempfile.TemporaryDirectory(prefix='fuse-host-rom-') as directory:
    work = Path(directory)
    bundle = work / 'bundle'
    bundle.mkdir()
    (bundle / '48.rom').write_bytes(b'\x01' * 16384)
    (bundle / 'alt.rom').write_bytes(b'\x02' * 16384)
    (bundle / 'if1-2.rom').write_bytes(b'\x04' * 8192)
    (bundle / 'empty.rom').touch()
    os.mkfifo(bundle / 'fifo')
    (work / 'cwd.rom').write_bytes(b'\x05' * 16384)
    override = work / 'custom ROM.rom'
    override.write_bytes(b'\x03' * 16384)
    source = work / 'probe.c'
    source.write_text(PROBE)
    binary = work / 'probe'
    subprocess.run(['xcrun', 'clang', '-Wall', '-Werror', '-fsanitize=address',
                    '-Ifusepb/models', '-Ifusepb', '-Ifusepb/deps/fuse',
                    '-I', DEPS / 'libgcrypt-prefix/include',
                    '-I', DEPS / 'libgpg-error-prefix/include', source, '-o', binary],
                   cwd=ROOT, check=True)
    subprocess.run([binary, bundle, override, RESOURCES], cwd=work, timeout=10, check=True)
  print('host-rom: bundled, custom, fallback, size and independent ownership passed')


if __name__ == '__main__':
  main()
