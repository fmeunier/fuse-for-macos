#!/usr/bin/env python3
"""Check the released Fuse host contract in an isolated null-UI build.

Requires the staged dependencies from `make fuse`, Autotools, pkg-config,
GLib, and libtool. This verifies an isolated Fuse 1.10.2 source copy;
it checks generated sources but does not run Cocoa. Negative-path diagnostics are expected.
"""
import argparse
import hashlib
import json
import os
import pathlib
import plistlib
import shutil
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
TARGETS = ('check-legacy-lifecycle', 'check-host-prepare',
           'check-host-operations', 'check-null-host',
           'check-sound-scheduler', 'check-sound-engine-equivalence')


def run(command, *, cwd, env=None, output=None):
  print('+', ' '.join(map(str, command)), flush=True)
  subprocess.run(command, cwd=cwd, env=env, stdout=output,
                 stderr=subprocess.STDOUT if output else None, check=True)


# fuse-1.10.2, commit babca4bd541aba6015783ea5c0bda5c0e2345d9b.
RELEASE_TREE = 'aba7179e9e39e7757dff1a8379bec92380be7b14'
RELEASE_DIGEST = '4fe37e5baeb1fd74e194a28dee95c02ac87c18f4b0fe857d93f122f82ca5eddb'


def copy_release(source, export):
  upstream = ROOT / 'fuse'
  if export is None and (upstream / '.git').exists():
    # Transitional fork checkout only. The release tree is reachable from
    # the merge even without tags. A shallow fork can supply --release-source.
    source.mkdir()
    with subprocess.Popen(['git', 'archive', RELEASE_TREE], cwd=upstream,
                          stdout=subprocess.PIPE) as archive:
      subprocess.run(['tar', '-xf', '-', '-C', source], stdin=archive.stdout, check=True)
      if archive.wait():
        raise subprocess.CalledProcessError(archive.returncode, archive.args)
  else:
    shutil.copytree(export or upstream, source, symlinks=True)

  # Pin paths, executable bits and bytes independently of Git metadata.
  digest = hashlib.sha256()
  # Autotools will need a writable copy even for a read-only export.
  source.chmod(source.stat().st_mode | 0o200)
  for path in sorted(source.rglob('*')):
    if path.is_symlink() or not (path.is_dir() or path.is_file()):
      raise RuntimeError(f'Unexpected release entry: {path}')
    path.chmod(path.stat().st_mode | 0o200)
    if path.is_file():
      executable = int(bool(path.stat().st_mode & 0o111))
      digest.update(f'{path.relative_to(source)}\0{executable}\0'.encode())
      digest.update(hashlib.sha256(path.read_bytes()).digest())
  if digest.hexdigest() != RELEASE_DIGEST:
    raise RuntimeError('Source paths, modes or bytes differ from fuse-1.10.2')
  print('Verified fuse-1.10.2 tree:', RELEASE_TREE, flush=True)


def check_projection(report):
  # Frozen from settings_projection.m on the last downstream core f280626b.
  # Store unchanged values once, including their boolean vs integer types.
  fixture = pathlib.Path(__file__).with_name('fixtures') / 'settings-f280626b.json'
  baseline = json.loads(fixture.read_text())
  registered = baseline['registered']
  reset = {k: v for k, v in registered.items() if k not in baseline['registration_only']}
  expected = {'registered': registered, 'reset': reset, 'readback': {**reset, **baseline['edits']}}
  for name, values in expected.items():
    actual = report[name]
    for key in sorted(values.keys() | actual.keys()):
      if type(actual.get(key)) != type(values.get(key)) or actual.get(key) != values.get(key):
        raise RuntimeError(f'{name}.{key}: expected {values.get(key)!r}, got {actual.get(key)!r}')


def projection(source, generated, deps, includes):
  # Compile each projection in its own process: no records or object files
  # can be exchanged across the two distinct settings_info layouts.
  pb = ROOT / 'fusepb'
  binary = generated / 'projection'
  report = generated / 'projection.plist'
  libs = [deps / f'{name}-prefix/lib/{name}.a' for name in
          ('libspectrum', 'libgcrypt', 'libgpg-error')]
  compile_flags = ['xcrun', 'clang', '-Wall', '-Werror', '-std=gnu11', '-Wl,-dead_strip',
                   '-I', generated, '-I', source, '-I', pb, '-I', pb / 'content_arrays',
                   '-I', pb / 'models', *includes, generated / 'settings.m',
                   generated / 'options.m', pb / 'SettingsCore.c', source / 'utils_string.c']
  link = [*libs, '-liconv', '-lbz2', '-lz', '-framework', 'Cocoa']
  run([*compile_flags, pb / 'tests/settings_projection.m', *link, '-o', binary], cwd=generated)
  run([binary, report], cwd=generated)
  if source != ROOT / 'fuse':
    boundary = generated / 'settings-boundary'
    run([*compile_flags, source / 'fuse-config.c', pb / 'models/SettingsDraft.m',
         pb / 'tests/settings_boundary.m', pb / 'tests/worker_settings.m',
         pb / 'tests/worker_rom.m', *link, '-o', boundary], cwd=generated)
    run([boundary], cwd=generated)
  check_projection(plistlib.loads(report.read_bytes()))


def check_core_generation(source, deps, jobs):
  """Check core, Options and native preference generation before Autotools runs."""
  wrapper = source.parent / 'wrapper'
  wrapper.mkdir()
  for name in ('Makefile', 'config.h', 'options-header.pl', 'options-cocoa-header.pl', 'options.pl',
               'CocoaSettings.pm', 'settings-cocoa.pl', 'settings-cocoa-header.pl',
               'settings-startup.pl', 'settings-preferences.pl'):
    shutil.copyfile(ROOT / 'fusepb' / name, wrapper / name)
  make = ['make', '-j' + str(jobs), 'UPSTREAM_ROOT=../src']
  generated = source.parent / 'Derived Sources/generated'
  parser = generated / 'debugger'
  missing = subprocess.run([*make, 'CORE_GEN_DIR=', 'core-generated'], cwd=wrapper,
                           capture_output=True, text=True)
  assert missing.returncode and 'CORE_GEN_DIR is required' in missing.stderr
  make.append('CORE_GEN_DIR=' + str(generated))
  # Disallow even temporary outputs alongside the release inputs.
  paths = [source, *source.rglob('*')]
  modes = {path: path.stat().st_mode for path in paths if not path.is_symlink()}
  try:
    for path, mode in modes.items():
      path.chmod(mode & ~0o222)
    targets = ['core-generated', 'options-generated', 'settings-generated']
    run([*make, *targets], cwd=wrapper)
    run([*make, '-q', *targets], cwd=wrapper)
    # A missing secondary Bison output must rebuild the pair, not leave a
    # dangling header for the scanner. Keep the original lexer untouched.
    (parser / 'commandy.h').unlink()
    run([*make, 'core-generated'], cwd=wrapper)
    assert (parser / 'commandy.tab.h').read_bytes() == (parser / 'commandy.h').read_bytes()
    for script, output, args in [('settings-header.pl', 'settings.h', []),
                                 ('settings.pl', 'settings_core.inc', ['ui/options.dat'])]:
      expected = subprocess.check_output(['perl', '-Iperl', script, 'settings.dat', *args], cwd=source)
      if expected != (generated / output).read_bytes():
        raise RuntimeError(f'{output} differs from direct upstream generation')
    includes = ['-I' + str(deps / (name + '-prefix/include'))
                for name in ('libspectrum', 'libgcrypt', 'libgpg-error')]
    run(['xcrun', 'clang', '-std=gnu11', '-fsyntax-only', '-I' + str(generated), '-I../src', '-I.',
         *includes, parser / 'commandl.c', parser / 'commandy.c', '../src/z80/z80_ops.c',
         generated / 'options.m'], cwd=wrapper)
    run([*make, '-q', *targets], cwd=wrapper)
    assert not any((wrapper / name).exists() for name in ('generated', 'options.h', 'settings.h'))
    if (ROOT / 'fuse/.git').exists():
      pinned = source.parent / 'pinned-generated'
      run(['make', '-j' + str(jobs), 'CORE_GEN_DIR=' + str(pinned), 'options-generated',
           'settings-generated'], cwd=ROOT / 'fusepb')
      projection(ROOT / 'fuse', pinned, deps, includes)
    projection(source, generated, deps, includes)
    print('settings: 267 registered keys and 254 reset/readback values match', flush=True)
  finally:
    for path, mode in modes.items():
      path.chmod(mode)
  print('read-only core, Options and Settings generation: passed', flush=True)


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('--release-source', type=pathlib.Path, help='pristine fuse-1.10.2 export')
  parser.add_argument('--jobs', type=int, default=4)
  parser.add_argument('--keep', action='store_true', help='retain source, build and logs')
  args = parser.parse_args()
  if args.jobs < 1:
    parser.error('--jobs must be positive')
  deps = ROOT / 'fusepb/build/Fuse.build/DerivedSources/deps'
  spectrum = deps / 'libspectrum-prefix'
  if not (spectrum / 'lib/libspectrum.a').is_file():
    parser.error('staged libspectrum not found; run make fuse first')

  root = pathlib.Path(tempfile.mkdtemp(prefix='fuse-host-reference-'))
  try:
    source, build = root / 'src', root / 'build'
    build.mkdir()
    print('Isolated workspace:', root, flush=True)
    copy_release(source, args.release_source)

    check_core_generation(source, deps, args.jobs)
    env = os.environ.copy()
    env['LIBSPECTRUM_CFLAGS'] = '-I' + str(spectrum / 'include')
    env['LIBSPECTRUM_LIBS'] = ' '.join([
      '-L' + str(spectrum / 'lib'),
      '-L' + str(deps / 'libgcrypt-prefix/lib'),
      '-L' + str(deps / 'libgpg-error-prefix/lib'),
      '-lspectrum', '-lgcrypt', '-lgpg-error', '-liconv', '-lbz2', '-lz',
    ])
    for label, command, cwd in [
      ('autoreconf', ['autoreconf', '-fi'], source),
      ('configure', [str(source / 'configure'), '--with-null-ui',
                     '--with-audio-driver=null', '--enable-automation'], build),
      ('checks', ['make', '-j' + str(args.jobs), *TARGETS], build),
      ('worker-debugger', ['make', '-f', 'Makefile', '-f',
                           str(ROOT / 'fusepb/tests/worker_debugger.mk'),
                           'wrapper=' + str(ROOT / 'fusepb'),
                           'check-worker-debugger'], build),
    ]:
      log = root / (label + '.log')
      try:
        with log.open('w') as output:
          run(command, cwd=cwd, env=env, output=output)
      except subprocess.CalledProcessError:
        print(log.read_text(errors='replace')[-12000:], flush=True)
        if not args.keep:
          print('Use --keep to preserve all logs on retry.', flush=True)
        raise
      print(label + ': passed', flush=True)
    print('host-reference: passed; null UI/audio only, not Cocoa acceptance', flush=True)
  finally:
    if not args.keep:
      shutil.rmtree(root)


if __name__ == '__main__':
  main()
