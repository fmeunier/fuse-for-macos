#!/usr/bin/env python3
"""Verify production generation against pinned release inputs after make fuse."""
import hashlib
from pathlib import Path
import re
import subprocess

PB = Path(__file__).resolve().parents[1]
FUSE = PB / 'deps/fuse'
GENERATED = PB / 'build/Fuse.build/Deployment/Fuse.build/DerivedSources/generated'
TAG = 'fuse-1.10.2'
# From babca4bd541aba6015783ea5c0bda5c0e2345d9b, not the current checkout.
GENERATORS = {
  'settings-header.pl': 'b8e83e79fc912a4804f401bd7ec06a7513e3a50b02847247c0be906405368c87',
  'settings.pl': 'e727c1b449613ea87528fda27210ba7ec8c3825ba83ba8fd6cb4f731f4fce288',
}
STARTUP_FIELDS = '''
  betadisk_file dck_file debugger_command didaktik80disk_file discipledisk_file
  divide_master_file divide_slave_file divmmc_file if2_file mdr_file mdr_file2
  mdr_file3 mdr_file4 mdr_file5 mdr_file6 mdr_file7 mdr_file8 opusdisk_file
  playback_file plus3disk_file plusddisk_file record_file rs232_rx rs232_tx
  simpleide_master_file simpleide_slave_file snapshot snet tape_file
  zxatasp_master_file zxatasp_slave_file zxcf_pri_file zxmmc_file
'''.split()


def check_launch(native):
  # f280626b's generated core is the macOS launch baseline. Release ROM
  # field names change sort order and hence getopt IDs. Resolve each ID
  # to its assignment before comparing the rest of the table verbatim.
  launch = native.replace('cocoa_adapter.', 'settings->')
  aliases = {'rom_16': 'rom_16_0', 'rom_48': 'rom_48_0', 'rom_tc2048': 'rom_2048_0',
             'rom_tc2068_0': 'rom_2068_0', 'rom_tc2068_1': 'rom_2068_1',
             'rom_spec_se_0': 'rom_se_0', 'rom_spec_se_1': 'rom_se_1',
             'rom_interface_1': 'rom_interface1'}
  lines = re.findall(r'^    \{ +"(?!automation-).*$|^    case .*: settings.*$', launch, re.MULTILINE)
  short = re.findall(r'getopt_long\( argc, argv, "(.*?)"', launch)
  options, assignments, other = {}, {}, []
  for line in lines:
    option = re.fullmatch(r'    \{ +"(rom[^"]+)", 1, NULL, (\d+) \},', line)
    case = re.fullmatch(r'    case (\d+): settings_set_string\( &settings->(rom_\w+), optarg \); break;', line)
    if option:
      options[option[2]] = option[1]
    elif case:
      assignments[case[1]] = aliases.get(case[2], case[2])
    else:
      other.append(line)
  if len(lines) != 346 + 194 or len(options) != 54 or options.keys() != assignments.keys():
    raise RuntimeError('Incomplete native launch table or ROM assignments')
  for number, name in options.items():
    expected = 'rom_interface1' if name == 'rominterfacei' else name.replace('-', '_')
    if assignments[number] != expected:
      raise RuntimeError(f'{name} incorrectly targets {assignments[number]}')
  baseline = '7c5cb1cc88bb54f2db7b50c19ca53b8c6e654876c008666bb64cd3d5eeb8a95a'
  if hashlib.sha256('\n'.join(other + sorted(options.values()) + short).encode()).hexdigest() != baseline:
    raise RuntimeError('Native launch options differ from f280626b')


def main():
  # Invoke scripts by basename so their #line paths match the app build.
  for script, target, args in [('settings-header.pl', 'settings.h', []),
                               ('settings.pl', 'settings_core.inc', ['ui/options.dat'])]:
    if hashlib.sha256((FUSE / script).read_bytes()).hexdigest() != GENERATORS[script]:
      raise RuntimeError(f'{script} differs from {TAG}')
    generated = subprocess.check_output(['perl', '-Iperl', script, 'settings.dat', *args], cwd=FUSE)
    if generated != (GENERATED / target).read_bytes():
      raise RuntimeError(f'{target} does not match the released generator output')

  # Bulk preparation rejects startup requests even for empty strings.
  source = (FUSE / 'fuse.c').read_text()
  actions = (PB / 'models/HostStartupActions.h').read_text()
  fields = re.findall(r'^  X\( \w+, (\w+) \)', actions, re.MULTILINE)
  validator = source.split('settings_request_startup_actions( const settings_info *s )', 1)[1].split('\n}', 1)[0]
  for rejected in (STARTUP_FIELDS, re.findall(r's->(\w+)', validator)):
    if not rejected or sorted(rejected) != sorted(fields):
      raise RuntimeError(f'Startup action inventory mismatch: {set(rejected) ^ set(fields)}')
  print(f'settings-startup: {len(fields)} action fields match release and local bulk validators')

  native = subprocess.check_output(['perl', PB / 'settings-cocoa.pl', 'settings.dat'], cwd=FUSE, text=True)
  if native != (GENERATED / 'settings.m').read_text():
    raise RuntimeError('Deployment native settings generation is stale')
  # Bindings in both hosting views and the nested joystick editor must have
  # draft values, without seeding launch files or unrelated app preferences.
  projected = set(re.findall(r'\[currentValues setObject:.*?forKey:@"([^"]+)"', native))
  bindings = set()
  for view in (PB / 'controllers').glob('*Preferences*.swift'):
    bindings.update(re.findall(r'@AppStorage\("([^"]+)"', view.read_text()))
  joystick = {f'joy{slot}{axis}' for slot in (1, 2) for axis in 'xy'}
  joystick.update(f'joystick{slot}fire{button}' for slot in (1, 2) for button in range(1, 16))
  missing = (bindings | joystick) - projected
  if not bindings or missing:
    raise RuntimeError(f'Missing Settings draft mappings: {sorted(missing)}')
  forbidden = projected & {'snapshot', 'tapefile', 'recentsnapshots', 'autosavesettings'}
  if forbidden:
    raise RuntimeError(f'Unexpected Settings draft mappings: {sorted(forbidden)}')
  print(f'settings-draft: {len(bindings)} AppStorage and {len(joystick)} joystick keys covered')
  core = (GENERATED / 'settings_core.inc').read_text()
  check_launch(native)
  # The released validator masks allowed fields before its final comparison.
  # Selection requires separate authorization; the other three are legacy-only.
  allowed = set(re.findall(r'comparison\.(\w+) = settings_current\.', core))
  allowed -= {'start_machine', 'autosave_settings', 'full_screen', 'statusbar'}
  staged = set(re.findall(r'copy->(\w+)', native))
  if not allowed or staged != allowed:
    raise RuntimeError(f'Runtime staging differs from host policy: {sorted(allowed ^ staged)}')
  print(f'settings-release: unmodified {TAG} generators, matching output, launch options '
        f'and {len(staged)} staged runtime fields')


if __name__ == '__main__':
  main()
