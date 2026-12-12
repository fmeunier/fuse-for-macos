#!/usr/bin/env python3
"""Smoke-test Cocoa worker shutdown in isolated app processes.

Requires `make fuse` and a logged-in macOS session. These are native process
checks; they do not automate interactive alert or debugger-window controls.
"""
import argparse
import os
import pathlib
import subprocess
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('--app', type=pathlib.Path,
                      default=ROOT / 'fusepb/build/Deployment/Fuse.app')
  args = parser.parse_args()
  executable = args.app.resolve() / 'Contents/MacOS/Fuse'
  if not executable.is_file():
    parser.error('Fuse.app not found; run make fuse first')

  with tempfile.TemporaryDirectory(prefix='fuse-worker-lifecycle-') as directory:
    root = pathlib.Path(directory)
    for name in ('normal', 'missing-joysticks', 'debugger-exit'):
      folder = root / name
      folder.mkdir()
      home = folder / 'home'
      home.mkdir()
      env = os.environ.copy()
      env.update(HOME=str(home), CFFIXED_USER_HOME=str(home))
      command = [str(executable), '--no-sound', '--no-confirm-actions',
                 '--no-autosave-settings', '--machine=48']
      if name == 'missing-joysticks':
        # Exercise both saved device slots even on hosts with a gamepad.
        command.extend(['--joy1num=999', '--joy2num=998'])
      if name == 'debugger-exit':
        # A final newline starts another command in the debugger grammar.
        command.append('--debugger-command=break 0\ncommands 1\nexit 0\ncontinue\nend')
      with (folder / 'stdout').open('w') as stdout, (folder / 'stderr').open('w') as stderr:
        process = subprocess.Popen(command, cwd=folder, env=env,
                                   stdout=stdout, stderr=stderr)
        try:
          if name != 'debugger-exit':
            time.sleep(2)
            if process.poll() is not None:
              raise RuntimeError('normal launch exited early')
            script = ('import AppKit; guard let app = NSRunningApplication(processIdentifier: '
                      + str(process.pid) + ') else { exit(2) }; exit(app.terminate() ? 0 : 3)')
            subprocess.run(['xcrun', 'swift', '-e', script], check=True, timeout=15)
          status = process.wait(timeout=20)
          if 'joysticks available' in (folder / 'stderr').read_text(errors='replace'):
            raise RuntimeError('unexpected joystick availability alert')
          if status:
            raise RuntimeError('{} exited {}'.format(name, status))
        except Exception:
          if process.poll() is None:
            process.terminate()
            try:
              process.wait(timeout=5)
            except subprocess.TimeoutExpired:
              process.kill()
              process.wait()
          stderr.flush()
          print((folder / 'stderr').read_text(errors='replace'))
          raise
      print('worker-lifecycle:', name, 'passed')


if __name__ == '__main__':
  main()
