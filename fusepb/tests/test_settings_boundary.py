#!/usr/bin/env python3
"""Verify Cocoa preference mappings and isolation of core settings. Run make fuse first."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

PB = Path(__file__).resolve().parents[1]
BUILD = PB / 'build/Fuse.build'
OBJECTS = BUILD / 'Deployment/Fuse.build/Objects-normal/arm64'
DEPS = BUILD / 'DerivedSources/deps'
GENERATED = BUILD / 'Deployment/Fuse.build/DerivedSources/generated'


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('--require-isolation', action='store_true',
                      help='Accepted for compatibility; isolation is always required.')
  parser.parse_args()
  objects = [OBJECTS / name for name in ('settings.o', 'SettingsCore.o', 'options.o',
                                         'utils_string.o', 'fuse-config.o', 'SettingsDraft.o')]
  inputs = [GENERATED / name for name in ('settings.h', 'settings_cocoa.h', 'settings.m')]
  inputs += [PB / name for name in ('Makefile',
                                   'settings-cocoa-header.pl', 'settings-cocoa.pl',
                                   'settings-preferences.pl', 'settings-startup.pl')]
  core_inputs = [PB / 'SettingsCore.c', GENERATED / 'settings_core.inc', GENERATED / 'settings.h']
  core_inputs += [PB.parent / 'fuse' / name for name in ('settings.pl', 'ui/options.dat')]
  inputs += [PB.parent / 'fuse' / name for name in ('settings.dat', 'settings-header.pl', 'ui/options.dat')]
  draft_inputs = [PB / 'models' / name for name in ('SettingsDraft.h', 'SettingsDraft.m')]
  if (not all(p.exists() for p in objects + inputs + core_inputs + draft_inputs) or
      any(p.stat().st_mtime_ns > objects[-1].stat().st_mtime_ns for p in draft_inputs) or
      any(p.stat().st_mtime_ns > objects[1].stat().st_mtime_ns for p in core_inputs) or
      any(p.stat().st_mtime_ns > objects[0].stat().st_mtime_ns for p in inputs)):
    raise SystemExit('Missing or stale Cocoa settings build. Run make fuse first.')
  with tempfile.TemporaryDirectory(prefix='fuse-settings-') as directory:
    return run_boundary(Path(directory), objects)


def run_boundary(directory, objects):
  libraries = [DEPS / f'{name}-prefix/lib/{name}.a' for name in
               ('libspectrum', 'libgcrypt', 'libgpg-error')]
  binary = directory / 'settings-boundary'
  subprocess.run(['xcrun', 'clang', '-Wall', '-Werror', '-Wl,-dead_strip',
                  '-I', GENERATED, '-I', PB, '-I', PB / 'models', '-I', PB.parent / 'fuse',
                  '-I', DEPS / 'libgcrypt-prefix/include', '-I', DEPS / 'libgpg-error-prefix/include',
                  Path(__file__).with_name('settings_boundary.m'),
                  Path(__file__).with_name('worker_settings.m'),
                  Path(__file__).with_name('worker_rom.m'),
                  *objects, *libraries, '-liconv', '-lz', '-lbz2',
                  '-framework', 'Cocoa', '-o', binary], check=True)
  result = subprocess.run([binary], cwd=directory, timeout=20,
                          env=dict(os.environ, HOME=directory, CFFIXED_USER_HOME=directory))
  return result.returncode


if __name__ == '__main__':
  raise SystemExit(main())
