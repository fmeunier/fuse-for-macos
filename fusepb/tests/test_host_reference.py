#!/usr/bin/env python3
"""Check the released Fuse host contract in an isolated null-UI build.

Requires the staged dependencies from `make fuse`, Autotools, pkg-config,
GLib, and libtool. This exports the selected tag, not the live submodule tree;
it does not build or validate Cocoa. Negative-path diagnostics are expected.
"""
import argparse
import os
import pathlib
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


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('--tag', default='fuse-1.10.2')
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
    source.mkdir(); build.mkdir()
    sha = subprocess.check_output(['git', '-C', str(ROOT / 'fuse'), 'rev-parse',
                                   args.tag + '^{commit}'], text=True).strip()
    print('Released input:', args.tag, sha, flush=True)
    print('Isolated workspace:', root, flush=True)
    archive = subprocess.Popen(['git', '-C', str(ROOT / 'fuse'), 'archive', sha],
                               stdout=subprocess.PIPE)
    try:
      subprocess.run(['tar', '-xf', '-', '-C', str(source)], stdin=archive.stdout, check=True)
    finally:
      archive.stdout.close()
    if archive.wait():
      raise subprocess.CalledProcessError(archive.returncode, archive.args)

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
