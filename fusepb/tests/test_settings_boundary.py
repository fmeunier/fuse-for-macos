#!/usr/bin/env python3
"""Measure Cocoa settings side effects. Run make fuse first.

Default mode audits the legacy implementation; --require-isolation additionally
fails on any worker access to the shared preferences or bindings controller.
"""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

PB = Path(__file__).resolve().parents[1]
BUILD = PB / 'build/Fuse.build'
OBJECTS = BUILD / 'Deployment/Fuse.build/Objects-normal/arm64'
DEPS = BUILD / 'DerivedSources/deps'


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('--require-isolation', action='store_true')
  args = parser.parse_args()
  objects = [OBJECTS / name for name in ('settings.o', 'options.o', 'utils_string.o')]
  inputs = [PB / name for name in ('Makefile', 'settings.h', 'settings_cocoa.h', 'settings.m',
                                   'settings-header.pl', 'settings-cocoa-header.pl')]
  inputs += [PB.parent / 'fuse' / name for name in ('settings.dat', 'settings.pl', 'ui/options.dat')]
  if (not all(p.exists() for p in objects + inputs) or
      any(p.stat().st_mtime_ns > objects[0].stat().st_mtime_ns for p in inputs)):
    raise SystemExit('Missing or stale Cocoa settings build. Run make fuse first.')
  libraries = [DEPS / f'{name}-prefix/lib/{name}.a' for name in
               ('libspectrum', 'libgcrypt', 'libgpg-error')]
  with tempfile.TemporaryDirectory(prefix='fuse-settings-') as directory:
    binary = Path(directory) / 'settings-boundary'
    subprocess.run(['xcrun', 'clang', '-Wall', '-Werror', '-Wl,-dead_strip',
                    '-I', PB, Path(__file__).with_name('settings_boundary.m'),
                    *objects, *libraries, '-liconv', '-lz', '-lbz2',
                    '-framework', 'Cocoa', '-o', binary], check=True)
    flags = ['--require-isolation'] if args.require_isolation else []
    result = subprocess.run([binary, *flags], cwd=directory, timeout=20,
                            env=dict(os.environ, HOME=directory, CFFIXED_USER_HOME=directory))
    return result.returncode


if __name__ == '__main__':
  raise SystemExit(main())
