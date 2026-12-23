#!/usr/bin/env python3
"""Run the built Cocoa app's core tests without changing user preferences."""
import argparse
import os
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument("--app", type=pathlib.Path,
                      default=ROOT / "fusepb/build/Deployment/Fuse.app")
  args = parser.parse_args()
  executable = args.app.resolve() / "Contents/MacOS/Fuse"
  if not executable.is_file():
    parser.error("Fuse.app not found; run make fuse first")

  with tempfile.TemporaryDirectory(prefix="fuse-core-tests-") as directory:
    directory = pathlib.Path(directory)
    home = directory / "home"
    home.mkdir()
    fixtures = directory / "fixtures"
    fixtures.mkdir()
    environment = os.environ.copy()
    environment.update(HOME=str(home), CFFIXED_USER_HOME=str(home),
                       FUSE_TEST_SRCDIR=str(ROOT / "fusepb/deps/fuse"), NSUnbufferedIO="YES")
    try:
      result = subprocess.run([
        str(executable), "--no-sound", "--no-autosave-settings",
        "--no-confirm-actions", "--machine=48", "--unittests",
      ], cwd=fixtures, env=environment, capture_output=True, text=True,
         timeout=120)
    except subprocess.TimeoutExpired:
      print("core-unittests: timed out", file=sys.stderr)
      return 1

    if result.returncode or "Final return value: 0 (should be 0)" not in result.stdout:
      sys.stdout.write(result.stdout)
      sys.stderr.write(result.stderr)
      print("core-unittests: failed (exit {})".format(result.returncode),
            file=sys.stderr)
      return 1

  print("core-unittests: passed")
  return 0


if __name__ == "__main__":
  raise SystemExit(main())
