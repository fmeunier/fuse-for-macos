#!/usr/bin/env python3
"""Generate synthetic EZX integration fixtures (or check them)."""

import argparse
from pathlib import Path
import struct


BANK_SIZE = 16384
LOCK_OFFSET = 4 + 10 * BANK_SIZE
FIXED_SIZE = LOCK_OFFSET + 1 + 43 + 17 + 4 + 30


def pack_literals(data):
  """Encode a literal-only UCL NRV2E stream, using EmuZWin's 8-bit variant."""
  output = bytearray()
  bit_byte = 0
  left = 0

  def bit(value):
    nonlocal bit_byte, left
    if not left:
      bit_byte = len(output)
      output.append(0)
      left = 8
    left -= 1
    output[bit_byte] |= value << left

  for value in data:
    bit(1)
    output.append(value)

  # No more literals; offset 0x1000002 and byte 0xff mark end of stream.
  bit(0)
  for value in "00010010010010010010010010010010010101":
    bit(int(value))
  output.append(0xff)
  return output


def fixtures():
  plain = bytearray(FIXED_SIZE)
  plain[:4] = b"Emuz"
  for offset in (4, 4 + BANK_SIZE):
    # Synthetic ROM: DI; JP 0. No third-party ROM or game data is included.
    plain[offset:offset + 4] = b"\xf3\xc3\x00\x00"
  plain[LOCK_OFFSET] = 1  # 48K mode.
  struct.pack_into("<H", plain, LOCK_OFFSET + 1 + 22, 0xfffe)  # SP.
  plain[LOCK_OFFSET + 1 + 24 + 6] = 1  # IM 1.
  banks_offset = LOCK_OFFSET + 1 + 24 + 7 + 4
  plain[banks_offset] = 1  # 48K ROM selected.
  screen_offset = 4 + 2 * BANK_SIZE + 5 * BANK_SIZE
  plain[screen_offset:screen_offset + 6144] = b"\xaa" * 6144
  plain[screen_offset + 6144:screen_offset + 6912] = b"\x47" * 768

  # Two independent compressed blocks, with the 48K selector in the second.
  # Literal-only encoding deliberately does not optimize the file's size.
  packed = bytearray(b"EZX")
  for data in (plain[:100000], plain[100000:]):
    block = pack_literals(data)
    packed.extend(struct.pack("<I", len(block)))
    packed.extend(block)

  return {
    "screen.ezx": plain,
    "screen-packed.ezx": packed,
    "truncated.ezx": plain[:32],
  }


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument("--check", action="store_true",
                      help="verify existing fixtures without rewriting them")
  args = parser.parse_args()
  directory = Path(__file__).resolve().parent
  for name, data in fixtures().items():
    path = directory / name
    if args.check:
      if not path.exists() or path.read_bytes() != data:
        parser.exit(1, f"Fixture needs regeneration: {path}\n")
    else:
      path.write_bytes(data)


if __name__ == "__main__":
  main()
