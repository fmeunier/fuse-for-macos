#!/usr/bin/env python3
"""Build and exercise an isolated Cocoa app on a logged-in Apple Silicon Mac.

Requires an audio output device. Opens Settings and Debugger windows, then
quits automatically. The probe is linked only into the temporary Fuse target.
"""
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[2]


def build(folder):
  app = folder / 'Deployment/Fuse.app'
  probe = folder / 'probe.o'
  subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-c',
                  '-mmacosx-version-min=14.4', str(Path(__file__).with_name('worker_execution.m')),
                  '-o', str(probe)], check=True)
  config = folder / 'probe.xcconfig'
  # cfprefsd can use the signed app's real domain despite CFFIXED_USER_HOME.
  # Opening Settings writes preferences even with autosave disabled.
  domain = f'org.fuse-emulator.worker-test-{uuid.uuid4().hex}'
  config.write_text(f'PROBE_Fuse = "{probe}"\n'
                    'OTHER_LDFLAGS = $(inherited) $(PROBE_$(TARGET_NAME))\n'
                    f'PROBE_ID_Fuse = {domain}\n'
                    f'PROBE_ID_FuseThumbnailExtension = {domain}.ThumbnailExtension\n'
                    f'PROBE_ID_FusePreviewExtension = {domain}.PreviewExtension\n'
                    'PRODUCT_BUNDLE_IDENTIFIER = $(PROBE_ID_$(TARGET_NAME):default=$(inherited))\n')
  subprocess.run(['make', 'fuse', f'XCODE_BUILD_ROOT={folder}', f'FUSE_APP={app}'],
                 cwd=ROOT, check=True,
                 env=dict(os.environ, XCODE_XCCONFIG_FILE=str(config)))
  info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
  if info.get('CFBundleIdentifier') != domain:
    raise RuntimeError('Refusing to launch without an isolated preference domain')
  return app / 'Contents/MacOS/Fuse'


def exercise(executable, sound, home, early_break=False, settings_failure=False):
  home.mkdir()
  env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))
  env.pop('FUSE_TEST_SETTINGS_FAILURE', None)
  if settings_failure:
    env['FUSE_TEST_SETTINGS_FAILURE'] = '1'
  if sound:
    env['FUSE_TEST_AUDIO'] = '1'
  else:
    env.pop('FUSE_TEST_AUDIO', None)
  command = [str(executable), '--sound' if sound else '--no-sound',
             '--no-autosave-settings', '--no-confirm-actions', '--machine=48']
  if early_break:
    command.append('--debugger-command=break 0')
    env['FUSE_TEST_EARLY_BREAK'] = '1'
  else:
    env.pop('FUSE_TEST_EARLY_BREAK', None)
  with (home / 'output').open('w+') as log:
    try:
      subprocess.run(command, cwd=home, env=env, stdout=log, stderr=log,
                     check=True, timeout=30)
    finally:
      log.seek(0)
      output = log.read()
      print(output, flush=True)
  if settings_failure and 'execution: terminal Settings failure passed' not in output:
    raise RuntimeError('Missing terminal Settings failure report')
  if 'execution: stopped quit passed' not in output:
    raise RuntimeError('Worker execution probe did not complete')


def main():
  with tempfile.TemporaryDirectory(prefix='fuse-worker-execution-') as directory:
    folder = Path(directory)
    subprocess.run(['python3', str(Path(__file__).with_name('test_initial_draw.py'))], check=True)
    executable = build(folder)
    domain = plistlib.loads((executable.parents[1] / 'Info.plist').read_bytes())['CFBundleIdentifier']
    try:
      for sound in (False, True):
        exercise(executable, sound, folder / ('audio' if sound else 'silent'))
      exercise(executable, False, folder / 'early-break', early_break=True)
      # The legacy ROM loader can fall back to the bundled default. Remove
      # that fallback only in the verified temporary probe, on its last run.
      rom = executable.parents[1] / 'Resources' / '128-0.rom'
      if not rom.resolve().is_relative_to(folder.resolve()):
        raise RuntimeError('Refusing to remove a ROM outside the test build')
      rom.unlink()
      exercise(executable, False, folder / 'settings-failure', settings_failure=True)
    finally:
      if domain.startswith('org.fuse-emulator.worker-test-'):
        subprocess.run(['defaults', 'delete', domain], check=False, stderr=subprocess.DEVNULL)


if __name__ == '__main__':
  main()
