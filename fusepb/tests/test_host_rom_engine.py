#!/usr/bin/env python3
"""Run bulk ROM preparation on the actual Cocoa owner thread after make fuse."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

from test_worker_execution import ROOT, build


def main():
  pb = ROOT / 'fusepb'
  deps = pb / 'build/Fuse.build/DerivedSources/deps'
  core = pb / 'deps/fuse'
  includes = [pb, pb / 'models', pb / 'views', core, core / 'ui', core / 'machines',
              deps / 'libgcrypt-prefix/include', deps / 'libgpg-error-prefix/include']
  with tempfile.TemporaryDirectory(prefix='fuse-host-rom-engine-') as directory:
    folder = Path(directory)
    # The injected driver is compiled before Xcode builds the isolated app.
    generated = folder / 'Fuse.build/Deployment/Fuse.build/DerivedSources/generated'
    subprocess.run(['make', '-C', pb, f'CORE_GEN_DIR={generated}', 'settings-generated'], check=True)
    includes.insert(0, generated)
    # Redirect only the Objective-C caller, not the core's C definition.
    header = folder / 'probe.h'
    header.write_text('#ifdef __OBJC__\n#define fuse_shutdown probe_host_shutdown\n#endif\n')
    config = f'ROM_FLAGS_Fuse = -include "{header}"\nOTHER_CFLAGS = $(inherited) $(ROM_FLAGS_$(TARGET_NAME))\n'
    exe = build(folder, 'host_rom_engine.m', [f'-I{path}' for path in includes], config)
    contents = exe.parents[1]
    domain = plistlib.loads((contents / 'Info.plist').read_bytes())['CFBundleIdentifier']
    try:
      subprocess.run(['defaults', 'write', domain, 'machine', '-string', '128'], check=True)
      subprocess.run(['defaults', 'write', domain, 'speed', '-int', '109'], check=True)
      for mode in ('bundled', 'custom', 'bad-size', 'missing', 'optional', 'guarded', 'saved',
                   'snapshot-fixture', 'external-fixture', 'replay-embedded', 'replay-external',
                   'replay-cancel', 'replay-missing', 'replay-panel', 'replay-panel-cancel',
                   'replay-panel-quiet', 'replay-panel-quit', 'startup-actions', 'launch-path',
                   'document-empty', 'document-open',
                   'quit-clean', 'quit-tape-save', 'quit-tape-panel', 'quit-tape-failure',
                   'quit-tape-quiet', 'quit-disk-cancel', 'quit-mdr-save', 'quit-mdr-named-save',
                   'quit-divmmc-save', 'quit-zxmmc-save',
                   'interactive-open', 'interactive-cancel', 'interactive-quiet',
                   'interactive-movie', 'interactive-movie-cancel', 'interactive-movie-failure',
                   'interactive-movie-early-cancel', 'interactive-record', 'interactive-continue',
                   'interactive-recent', 'interactive-finder', 'interactive-bookmark',
                   'tape-alone', 'tape-failure', 'if2', 'mdr', 'mdr-full', 'mdr-inactive',
                   'dock', 'dock-ts', 'dock-missing', 'plus3', 'plus3-missing',
                   'sides-merge', 'sides-only', 'sides-quiet', 'sides-save', 'sides-cancel', 'sides-discard', 'sides-failure',
                   'disk-plus3', 'disk-plusd', 'disk-disciple', 'disk-opus',
                   'disk-didaktik80', 'disk-beta128', 'disk-inactive', 'trdos', 'plus3-snapshot',
                   'storage-simpleide', 'storage-zxatasp', 'storage-divide', 'storage-zxcf',
                   'storage-divmmc', 'storage-zxmmc', 'storage-auto', 'storage-inactive',
                   'storage-unavailable', 'endpoints', 'endpoints-missing',
                   'dirty-tape-save', 'dirty-tape-discard', 'dirty-tape-cancel', 'dirty-tape-failure',
                   'swap-tape-save', 'swap-tape-cancel', 'swap-tape-failure',
                   'swap-disk-save', 'swap-disk-only', 'swap-disk-panel', 'swap-disk-failure',
                   'swap-disk-new', 'swap-disk-eject', 'swap-mdr-save', 'swap-mdr-cancel',
                   'swap-mdr-failure', 'swap-mdr-new', 'swap-mdr-eject', 'swap-mdr-named-save',
                   'swap-mdr-named-new', 'swap-mdr-named-eject-save',
                   'close-tape-clean', 'close-tape-quiet', 'close-tape-save', 'close-tape-discard',
                   'close-tape-cancel', 'close-tape-panel', 'close-tape-failure', 'close-tape-quit',
                   'dirty-zxcf-save', 'dirty-zxcf-discard', 'dirty-zxcf-cancel',
                   'swap-zxcf-save', 'swap-zxcf-discard', 'swap-zxcf-cancel', 'swap-zxcf-failure',
                   'swap-zxcf-eject-save', 'swap-zxcf-eject-cancel', 'swap-zxcf-quiet',
                   'swap-divmmc-save', 'swap-divmmc-eject-discard',
                   'swap-zxmmc-eject-save', 'swap-zxmmc-cancel',
                   'invalid-machine', 'diagnostics', 'runtime-failure', 'reset-failure', 'multiface', 'no-save-breakpoint',
                   'autosave', 'autosave-debugger', 'autosave-breakpoint'):
        if mode.startswith('autosave-'):
          subprocess.run(['defaults', 'write', domain, 'speed', '-int', '109'], check=True)
        work = folder / mode
        work.mkdir()
        override = work / 'custom.rom'
        if mode in ('bundled', 'custom'):
          shutil.copyfile(contents / 'Resources/48.rom', override)
          if mode == 'bundled':
            data = bytearray(override.read_bytes())
            data[-1] ^= 1
            override.write_bytes(data)
        elif mode in ('optional', 'guarded', 'saved', 'runtime-failure', 'reset-failure'):
          shutil.copyfile(contents / 'Resources/48.rom', work / '48.rom')
          if mode == 'saved':
            shutil.copyfile(contents / 'Resources/128-0.rom', work / '128-0.rom')
            (work / '128-1.rom').write_bytes(b'wrong size')
        elif mode == 'bad-size':
          override.write_bytes(b'wrong size')
        env = dict(os.environ, FUSE_ROM_PROBE=mode, FUSE_ROM_OVERRIDE=str(override),
                   FUSE_TEST_SNAPSHOT=str(folder / 'joystick.szx'),
                   FUSE_TEST_RECORDING=str(work / 'after-snapshot.rzx'),
                   HOME=str(work), CFFIXED_USER_HOME=str(work))
        command = [exe, '--no-sound', '--no-confirm-actions', '--speed=117']
        if mode == 'multiface':
          override.write_bytes(bytes(8192))
          command.extend(['--multiface1', '--rom-multiface1=' + str(override)])
        if not mode.startswith(('autosave', 'quit-')) and mode not in ('runtime-failure', 'reset-failure'):
          command.append('--no-autosave-settings')
        if mode == 'launch-path':
          command.extend(['-m', '48', '--snapshot=overridden.szx',
                          '--record=' + env['FUSE_TEST_RECORDING'], '--', env['FUSE_TEST_SNAPSHOT']])
        elif mode != 'saved':
          command.append('--machine=48')
        if mode in ('snapshot-fixture', 'external-fixture'):
          env['FUSE_TEST_REPLAY'] = str(folder / (mode + '.rzx'))
        if mode == 'interactive-bookmark':
          command.append('--joyprompt')
        elif mode.startswith('interactive-'):
          source = 'snapshot-fixture' if mode == 'interactive-continue' else 'external-fixture'
          recording = work / 'input.rzx'
          shutil.copyfile(folder / (source + '.rzx'), recording)
          env['FUSE_TEST_REPLAY'] = str(recording)
          command.extend(['--no-auto-load', '--no-joyprompt' if mode.endswith('-quiet') else '--joyprompt'])
        if mode.startswith('replay-'):
          source = 'snapshot-fixture' if mode == 'replay-embedded' else 'external-fixture'
          recording = work / 'input.rzx'
          shutil.copyfile(folder / (source + '.rzx'), recording)
          command.extend(['--playback=' + str(recording), '--record=' + env['FUSE_TEST_RECORDING']])
          if mode.startswith('replay-panel'):
            command.append('--no-joyprompt' if mode.endswith('-quiet') else '--joyprompt')
        runtime_storage = mode.startswith(('swap-zxcf-', 'swap-divmmc-', 'swap-zxmmc-',
                                           'quit-divmmc-', 'quit-zxmmc-'))
        if mode.startswith('quit-mdr-'):
          override.write_bytes(bytes(8192))
          command.append('--rominterfacei=' + str(override))
          env['FUSE_TEST_SAVE'] = str(work / 'saved.mdr')
        if (mode.startswith(('dirty-', 'swap-tape-', 'swap-mdr-')) or
            ((runtime_storage or mode.startswith(('close-tape-', 'quit-'))) and not mode.endswith('-quiet'))):
          command.remove('--no-confirm-actions')
          command.append('--confirm-actions')
        if mode.startswith(('dirty-tape-', 'close-tape-', 'swap-tape-', 'quit-tape-', 'quit-disk-')):
          outgoing = work / 'previous.tap'
          outgoing.write_bytes(b'\x03\x00\xff\x23\xdc' * 2)
          target = work / 'saved.tap'
          if mode.endswith('-failure'):
            target = work / 'missing' / 'saved.tap'
          env.update(FUSE_TEST_OUTGOING=str(outgoing), FUSE_TEST_SAVE=str(target))
        if mode in ('startup-actions', 'tape-alone', 'tape-failure') or mode.startswith(('dirty-tape-', 'swap-tape-')):
          tape = work / 'block.tap'
          if mode != 'tape-failure':
            tape.write_bytes(b'\x03\x00\xff\x42\xbd')
          if mode.startswith('swap-'):
            env['FUSE_TEST_INCOMING'] = str(tape)
          else:
            command.append('--tape=' + str(tape))
          if mode == 'tape-failure':
            command.append('--record=' + env['FUSE_TEST_RECORDING'])
        if mode.startswith('endpoints'):
          override.write_bytes(bytes(8192))
          command.append('--rominterfacei=' + str(override))
          for name in ('rs232-rx', 'rs232-tx', 'snet'):
            path = work / name
            if mode != 'endpoints-missing' or name != 'rs232-tx':
              path.touch()
            command.append(f'--{name}={path}')
        if runtime_storage or mode.startswith(('storage-', 'dirty-zxcf-')):
          device = mode.split('-')[1] if runtime_storage or mode.startswith('dirty-') else mode[8:]
          # RS-IDE v1.1, 32 cylinders, one head, 32 sectors per track.
          image = bytearray(128 + 512 * 1024)
          image[:11] = b'RS-IDE\x1a\x11\x00\x80\x00'
          image[24], image[28], image[34] = 32, 1, 32
          master = work / 'master.hdf'
          master.write_bytes(image)
          env['FUSE_TEST_MASTER'] = str(master)
          if runtime_storage:
            env['FUSE_TEST_INCOMING'] = str(master)
          if runtime_storage or mode.startswith('dirty-zxcf-'):
            outgoing = work / 'previous.hdf'
            outgoing.write_bytes(image)
            env['FUSE_TEST_OUTGOING'] = str(outgoing)
          if device == 'unavailable':
            command.append('--zxmmc')
          elif device not in ('auto', 'inactive'):
            command.append('--' + device)
          if runtime_storage:
            pass  # The worker attaches and dirties the outgoing backing after READY.
          elif device in ('simpleide', 'zxatasp', 'divide'):
            slave = work / 'slave.hdf'
            slave.write_bytes(image)
            env['FUSE_TEST_SLAVE'] = str(slave)
            command.extend([f'--{device}-masterfile={master}', f'--{device}-slavefile={slave}'])
          elif device in ('divmmc', 'zxmmc'):
            command.append(f'--{device}-file={master}')
          elif device not in ('auto', 'unavailable'):
            command.append('--zxcf-cffile=' + str(master))
        if mode.startswith('disk-'):
          device = mode[5:]
          disk = work / 'one.sad'
          disk.write_bytes(b"Aley's disk backup" + bytes([1, 1, 1, 8]) + bytes(512))
          env['FUSE_TEST_DISK'] = str(disk)
          if device == 'inactive':
            command.append('--plusddisk=' + str(disk))
          elif device != 'plus3':
            command.append('--' + device)
            sizes = {'opus': 8192, 'didaktik80': 14336, 'beta128': 16384}
            if device in sizes:
              override.write_bytes(bytes(sizes[device]))
              command.append('--rom-' + device + '=' + str(override))
        if mode == 'trdos':
          override.write_bytes(bytes(16384))
          command.extend(f'--rom-scorpion-{i}={override}' for i in range(4))
          disk = work / 'test.trd'
          data = bytearray(80 * 2 * 16 * 256)
          # TR-DOS system sector: free track, geometry, file count, free sectors, ID.
          data[0x8e2:0x8e8] = bytes([1, 0x16, 0, 0xf0, 9, 0x10])
          disk.write_bytes(data)
          command.append('--betadisk=' + str(disk))
        if mode.startswith(('plus3', 'sides-', 'swap-disk-')):
          sides = mode.startswith(('sides-', 'swap-disk-'))
          disk = work / ('test Side A.dsk' if sides else 'one.dsk')
          if sides:
            command.extend(['--disk-try-merge=Always', '--disk-ask-merge'])
            if mode != 'sides-quiet':
              command.remove('--no-confirm-actions')
              command.append('--confirm-actions')
            env['FUSE_TEST_SAVE'] = str(work / 'outgoing.dsk')
          if mode != 'plus3-missing':
            # Single-track, single-sector CPC DSK, as in host-operations-disk.c.
            data = bytearray(1024)
            header = b'MV - CPCEMU Disk-File\r\nDisk-Info\r\n'
            data[:len(header)] = header
            data[0x30:0x34] = bytes([1, 1, 0, 3])
            data[256:268] = b'Track-Info\r\n'
            data[0x114:0x116] = bytes([2, 1])
            data[0x11a:0x11c] = bytes([1, 2])
            disk.write_bytes(data)
            if sides:
              (work / 'test Side B.dsk').write_bytes(data)
              if mode in ('sides-save', 'swap-disk-save'):
                (work / 'outgoing.dsk').write_bytes(data)
          if mode.startswith('swap-'):
            env['FUSE_TEST_INCOMING'] = str(disk)
          else:
            command.append('--plus3disk=' + str(disk))
        if mode.startswith('dock'):
          dock = work / 'test.dck'
          if mode != 'dock-missing':
            dock.write_bytes(bytes([255, 2]) + bytes(7) + bytes([0x3c]) * 8192)
          command.append('--dock=' + str(dock))
        if mode == 'if2':
          cartridge = work / 'test.rom'
          cartridge.write_bytes(b'\x00' * 16383 + b'\x52')
          command.extend(['--interface2', '--if2cart=' + str(cartridge)])
        if mode.startswith('swap-mdr-'):
          override.write_bytes(bytes(8192))
          command.append('--rominterfacei=' + str(override))
          incoming = work / 'test.mdr'
          incoming.write_bytes(bytes(254 * 543 + 1))
          target = work / ('missing/saved.mdr' if mode.endswith('-failure') else 'saved.mdr')
          env.update(FUSE_TEST_INCOMING=str(incoming), FUSE_TEST_SAVE=str(target))
        if mode.startswith('mdr'):
          # Synthetic Interface 1 bank for media tests; no firmware execution required.
          override.write_bytes(bytes(8192))
          (work / 'test.mdr').write_bytes(bytes(254 * 543 + 1))
          command.extend(['--rominterfacei=' + str(override),
                          '--microdrive-8-file=' + str(work / 'test.mdr')])
        if mode.endswith('-breakpoint'):
          command.append('--debugger-command=break 0\ncommands 1\nexit 0\ncontinue\nend')
        if mode in ('startup-actions', 'plus3-snapshot'):
          command.extend(['--record=' + env['FUSE_TEST_RECORDING'],
                          '--snapshot=' + env['FUSE_TEST_SNAPSHOT']])
        if mode == 'document-open':
          # Send an actual open-documents event to the verified temporary
          # bundle, not the default SZX handler. The path is not in argv.
          late = work / 'late.tap'
          late.write_bytes(b'\x03\x00\xff\x42\xbd')
          env['FUSE_TEST_LATE'] = str(late)
          log = work / 'stderr'
          log.touch()
          launch = ['open', '-n', '-W', '-a', contents.parent, '--stderr', log]
          for key in ('FUSE_ROM_PROBE', 'FUSE_TEST_RECORDING', 'FUSE_TEST_SNAPSHOT', 'FUSE_TEST_LATE',
                      'HOME', 'CFFIXED_USER_HOME'):
            launch.extend(['--env', f'{key}={env[key]}'])
          launch.extend([env['FUSE_TEST_SNAPSHOT'], '--args', *command[1:], '--no-auto-load', '--joyprompt',
                         '--record=' + env['FUSE_TEST_RECORDING']])
          subprocess.run(launch, cwd=work, check=True, timeout=20)
          output = log.read_text()
        else:
          result = subprocess.run(command, cwd=work, env=env, timeout=20,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
          output = result.stdout
          if result.returncode:
            print(output, flush=True)
            result.check_returncode()
        print(output, flush=True)
        if f'host-rom-engine: {mode} passed' not in output:
          raise RuntimeError(f'{mode}: native host probe did not finish')
        if output.count(f'host-lifecycle: {mode} terminated after delivery') != 1:
          raise RuntimeError(f'{mode}: missing or repeated shutdown delivery')
        if mode == 'close-tape-failure' and 'saved.tap' not in output:
          raise RuntimeError('Missing failed tape save diagnostic')
        if mode.startswith(('swap-mdr-', 'swap-disk-')):
          saved = Path(env['FUSE_TEST_SAVE'])
          # The disk writer may create a partial target before rejecting
          # invalid geometry. The native probe checks the dirty disk survived.
          if mode == 'swap-disk-failure':
            if 'Invalid disk geometry' not in output:
              raise RuntimeError('Expected a disk geometry diagnostic')
          elif saved.exists() != mode.endswith('-save') or (saved.exists() and not saved.stat().st_size):
            raise RuntimeError(f'{mode}: wrong outgoing save result')
        if mode.startswith('quit-mdr-') and not Path(env['FUSE_TEST_SAVE']).stat().st_size:
          raise RuntimeError('Empty Microdrive save')
        if mode.startswith(('dirty-tape-', 'close-tape-', 'swap-tape-', 'quit-tape-', 'quit-disk-')):
          if mode.endswith('-save') or mode == 'quit-disk-cancel':
            if target.read_bytes() != outgoing.read_bytes():
              raise RuntimeError('Saved tape does not match the outgoing blocks')
          elif target.exists():
            raise RuntimeError(f'{mode}: unexpected tape write')
        if runtime_storage or mode.startswith('dirty-zxcf-'):
          if mode == 'swap-zxcf-failure':
            if master.exists() or 'master.hdf' not in output:
              raise RuntimeError('Missing failed replacement diagnostic')
          elif master.read_bytes() != image:
            raise RuntimeError('Replacement HDF was modified')
          if mode.endswith('-save'):
            image[128:640] = (b'\xa5' if 'mmc-' in mode else b'\x5a') * 512
          if outgoing.read_bytes() != image:
            raise RuntimeError(f'{mode}: unexpected outgoing HDF contents')
        speed = subprocess.check_output(['defaults', 'read', domain, 'speed'], text=True)
        expected = '117' if mode.startswith(('autosave', 'quit-')) else '109'
        if mode in ('autosave-breakpoint', 'quit-tape-panel', 'quit-tape-failure', 'quit-disk-cancel'):
          expected = '129'
        if speed.strip() != expected:
          raise RuntimeError(f'{mode}: unexpected saved speed')
        if mode.startswith('quit-'):
          # Each committed quit writes an entire preference projection.
          subprocess.run(['defaults', 'delete', domain], check=True)
          subprocess.run(['defaults', 'write', domain, 'machine', '-string', '128'], check=True)
          subprocess.run(['defaults', 'write', domain, 'speed', '-int', '109'], check=True)
      rom = subprocess.check_output(['defaults', 'read', domain, 'rom480'], text=True)
      if rom.strip() != '48.rom':
        raise RuntimeError('Host slot name escaped into native preferences')
    finally:
      if domain.startswith('org.fuse-emulator.worker-test-'):
        subprocess.run(['defaults', 'delete', domain], check=False, stderr=subprocess.DEVNULL)
        register = Path('/System/Library/Frameworks/CoreServices.framework/Frameworks/'
                        'LaunchServices.framework/Support/lsregister')
        if register.exists():
          subprocess.run([register, '-u', contents.parent], check=False)


if __name__ == '__main__':
  main()
