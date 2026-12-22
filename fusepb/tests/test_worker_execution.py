#!/usr/bin/env python3
"""Build and exercise an isolated Cocoa app on a logged-in Apple Silicon Mac.

Requires an audio output device. Opens Settings and Debugger windows, then
quits automatically. The probe is linked only into the temporary Fuse target.
"""
import argparse
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[2]


def build(folder, source='worker_execution.m', compile_flags=(), target_config=''):
  app = folder / 'Deployment/Fuse.app'
  probe = folder / 'probe.o'
  subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-c',
                  '-mmacosx-version-min=14.4', *compile_flags, str(Path(__file__).with_name(source)),
                  '-o', str(probe)], check=True)
  config = folder / 'probe.xcconfig'
  # cfprefsd can use the signed app's real domain despite CFFIXED_USER_HOME.
  # Opening Settings writes preferences even with autosave disabled.
  domain = f'org.fuse-emulator.worker-test-{uuid.uuid4().hex}'
  config.write_text(target_config + f'PROBE_Fuse = "{probe}"\n'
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
  if not early_break and not settings_failure:
    command.append('--kempston-mouse')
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
  if early_break:
    if ('execution: movie and RZX while stopped passed' not in output or
        not (home / 'stopped.fmf').read_bytes().startswith(b'FMF_V1') or
        not (home / 'stopped.rzx').read_bytes().startswith(b'RZX!')):
      raise RuntimeError('Invalid debugger-stop recording output')
    if 'execution: logging errors and retry while stopped passed' not in output or not (home / 'retry.profile').is_file():
      raise RuntimeError('Missing logging failure/retry coverage')
  elif not settings_failure:
    if 'execution: stopped register edits and soft/hard reset passed' not in output:
      raise RuntimeError('Missing stopped debugger edit, Step and reset coverage')
    if 'execution: debugger tables, close and breakpoint reopen passed' not in output:
      raise RuntimeError('Missing debugger table and window-close coverage')
    if not sound and 'execution: Settings ROM and printer sheets cancelled without edits' not in output:
      raise RuntimeError('Missing Settings chooser sheet coverage')
    if 'execution: browser selection, archive, tape, snapshot and screen exports passed' not in output:
      raise RuntimeError('Missing native tape browser and file export coverage')
    if 'execution: video policy, machine catalogue and timing passed' not in output:
      raise RuntimeError('Missing video policy and machine catalogue coverage')
    if 'execution: machine menus and keyboard readback passed' not in output:
      raise RuntimeError('Missing native machine controls coverage')
    if 'execution: native mouse capture and release passed' not in output:
      raise RuntimeError('Missing native mouse input coverage')
    if not (home / 'AY é.psg').read_bytes().startswith(b'PSG\x1a'):
      raise RuntimeError('Invalid AY recording')
    if not (home / 'CPU é.profile').read_text().startswith('0x'):
      raise RuntimeError('Missing profiler counters')
  if settings_failure and 'execution: terminal Settings failure passed' not in output:
    raise RuntimeError('Missing terminal Settings failure report')
  if not settings_failure and output.count('execution: dispatching Quit Fuse with debugger key') != 1:
    raise RuntimeError('Missing Quit Fuse menu action with debugger focused')
  if 'execution: stopped quit passed' not in output:
    raise RuntimeError('Worker execution probe did not complete')


def exercise_hooks(executable, folder):
  env = dict(os.environ, FUSE_TEST_ONESHOT='1')
  subprocess.run(['python3', str(Path(__file__).with_name('test_core.py')),
                  '--app', executable.parents[2]], check=True, env=env)
  for option in ('--help', '--version'):
    result = subprocess.run([executable, option], cwd=folder, env=env, capture_output=True,
                            text=True, timeout=20, check=True)
    if ('The Free Unix Spectrum Emulator (Fuse) version' not in result.stdout or
        ('--snapshot <filename>' in result.stdout) != (option == '--help') or
        'host-execution:' in result.stderr):
      raise RuntimeError(f'{option}: unexpected one-shot output: {result}')
    print(f'host-hooks: {option} passed', flush=True)
  # Startup breakpoint commands must still use host execution, not the adapter.
  for status in (0, 23):
    command = f'--debugger-command=break 0\ncommands 1\nexit {status}\ncontinue\nend'
    result = subprocess.run([executable, '--no-sound', '--no-autosave-settings', '--machine=48',
                             command], cwd=folder, env=env, capture_output=True,
                            text=True, timeout=20)
    if result.returncode != status or result.stderr.count('host-execution: launch complete') != 1:
      raise RuntimeError(f'Unexpected debugger startup or exit status: {result}')
  print('host-hooks: breakpoint exit passed', flush=True)


def exercise_finder(app, domain, folder, case='normal'):
  # No emulator arguments: deliver a document to the verified temporary app.
  fallback = case == 'fallback'
  for key, value in [('machine', '128' if fallback else '48'), ('sound', '0'), ('autoload', '0'),
                     ('interface1', '1' if fallback else '0')]:
    subprocess.run(['defaults', 'write', domain, key, '-string', value], check=True)
  if case in ('scr', 'mlt'):
    document = folder / ('Launch Screen.' + case)
    document.write_bytes(b'\x5a' * 6144 + b'\x47' * (768 if case == 'scr' else 6144))
  else:
    document = folder / ('Launch Tape.tap' if case != 'invalid' else 'Unsupported.bin')
    document.write_bytes(b'\x03\x00\xff\x42\xbd' if case != 'invalid' else b'unrecognized media')
  log = folder / ('finder-output-' + case)
  log.touch()
  try:
    subprocess.run(['open', '-n', '-W', '-a', app, '--stderr', log,
                    '--env', 'FUSE_TEST_FINDER=' + case, document], check=True, timeout=30)
    output = log.read_text()
    print(output, flush=True)
    if case == 'fatal':
      if 'host-execution: launch complete' in output or 'execution: first ' in output:
        raise RuntimeError('Execution started after failed ROM preflight')
      markers = ('host-execution: preparation failed', 'execution: failed launch without autosave passed')
    else:
      markers = ('host-execution: launch complete', 'execution: Finder running before normal quit',
                 'execution: Finder quit and autosave passed')
    if case in ('scr', 'mlt'):
      markers += ('host-execution: loaded startup screen ',
                  'execution: Finder screen verified before first turn')
    if case == 'scr':
      markers += ('execution: running Finder and Open Recent screen bytes passed',)
    for marker in markers:
      if output.count(marker) != 1:
        raise RuntimeError(f'Finder startup: missing or repeated {marker}')
    if fallback:
      for key, expected in [('machine', '128'), ('interface1', '1'), ('rom480', '48.rom')]:
        value = subprocess.check_output(['defaults', 'read', domain, key], text=True).strip()
        if value != expected:
          raise RuntimeError(f'Fallback autosave: {key}={value!r}, expected {expected!r}')
  finally:
    register = Path('/System/Library/Frameworks/CoreServices.framework/Frameworks/'
                    'LaunchServices.framework/Support/lsregister')
    if register.exists():
      subprocess.run([register, '-u', app], check=False)
    subprocess.run(['defaults', 'delete', domain], check=False, stderr=subprocess.DEVNULL)


def exercise_fullscreen(folder):
  executable = build(folder, source='fullscreen_execution.m')
  app = executable.parents[2]
  domain = plistlib.loads((app / 'Contents/Info.plist').read_bytes())['CFBundleIdentifier']
  register = Path('/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister')
  try:
    for extension in (app / 'Contents/PlugIns').glob('*.appex'):
      identifier = plistlib.loads((extension / 'Contents/Info.plist').read_bytes())['CFBundleIdentifier']
      if not identifier.startswith(domain + '.'):
        raise RuntimeError('Refusing to launch with a non-isolated extension')
    command = [executable, '--no-sound', '--no-autosave-settings', '--no-confirm-actions', '--machine=48']
    with (folder / 'fullscreen.log').open('w+') as log:
      try:
        subprocess.run(command, cwd=folder, timeout=30, check=True, stderr=log)
      finally:
        log.seek(0)
        output = log.read()
        print(output, flush=True)
    for mode in ('full', 'window'):
      if output.count(f'fullscreen: presented {mode} ') != 1:
        raise RuntimeError(f'Missing paused {mode} presentation')
  finally:
    if register.exists():
      subprocess.run([register, '-u', app], check=False)
    subprocess.run(['defaults', 'delete', domain], check=False, stderr=subprocess.DEVNULL)


def main():
  parser = argparse.ArgumentParser()
  mode = parser.add_mutually_exclusive_group()
  mode.add_argument('--host', action='store_true', help='also exercise Finder, ROM fallback and internal hooks')
  mode.add_argument('--fullscreen', action='store_true', help='exercise paused full-screen transitions only')
  args = parser.parse_args()
  with tempfile.TemporaryDirectory(prefix='fuse-worker-execution-') as directory:
    folder = Path(directory)
    subprocess.run(['python3', str(Path(__file__).with_name('test_initial_draw.py'))], check=True)
    if args.fullscreen:
      return exercise_fullscreen(folder)
    config = ('STARTUP_FLAGS_Fuse = FUSE_COCOA_TRACE_STARTUP=1\n'
              'GCC_PREPROCESSOR_DEFINITIONS = $(inherited) $(STARTUP_FLAGS_$(TARGET_NAME))\n')
    executable = build(folder, target_config=config)
    domain = plistlib.loads((executable.parents[1] / 'Info.plist').read_bytes())['CFBundleIdentifier']
    try:
      if args.host:
        exercise_hooks(executable, folder)
        exercise_finder(executable.parents[2], domain, folder)
        exercise_finder(executable.parents[2], domain, folder, 'invalid')
        exercise_finder(executable.parents[2], domain, folder, 'scr')
        exercise_finder(executable.parents[2], domain, folder, 'mlt')
      for sound in (False, True):
        exercise(executable, sound, folder / ('audio' if sound else 'silent'))
      exercise(executable, False, folder / 'early-break', early_break=True)
      # Remove bundled fallback banks only inside the verified temporary app.
      rom = executable.parents[1] / 'Resources' / '128-0.rom'
      if not rom.resolve().is_relative_to(folder.resolve()):
        raise RuntimeError('Refusing to remove a ROM outside the test build')
      rom.unlink()
      if args.host:
        exercise_finder(executable.parents[2], domain, folder, 'fallback')
      exercise(executable, False, folder / 'settings-failure', settings_failure=True)
      if args.host:
        subprocess.run(['defaults', 'delete', domain], check=False, stderr=subprocess.DEVNULL)
        bank = rom.with_name('48.rom')
        if not bank.resolve().is_relative_to(folder.resolve()):
          raise RuntimeError('Refusing to remove a ROM outside the test build')
        bank.unlink()
        exercise_finder(executable.parents[2], domain, folder, 'fatal')
      for case in ('silent', 'audio', 'early-break', 'settings-failure'):
        output = (folder / case / 'output').read_text()
        if output.count('host-execution: launch complete') != 1:
          raise RuntimeError(f'{case}: wrong startup path or repeated launch')
    finally:
      if domain.startswith('org.fuse-emulator.worker-test-'):
        subprocess.run(['defaults', 'delete', domain], check=False, stderr=subprocess.DEVNULL)


if __name__ == '__main__':
  main()
