---
title: About Fuse
description: This section describes the Fuse emulator.
order: 10
---

Fuse is a Sinclair ZX Spectrum emulator. It supports several models (including
the 128, Timex and Russian clone machines), with quite faithful emulation of the
display and sound.

The emulator can load Z80, SNA (also `.snapshot`), SZX (also `.zx-state`), SP,
SNP, ZXS, +D (MGTSNP), D40/D80 (.S) and EmuZWin (`.ezx`) snapshots, as well as
TAP, TZX and PZX virtual-tape files. Fuse can open both packed and unpacked EZX
snapshots but cannot write EZX files. To save the current state, choose
*File > Save Snapshot As…* and select SZX, Z80 or SNA. Fuse can also save TZX,
TAP, PZX and CSW tape files. The SLT extension to the Z80 format is partly supported
(enough for multi-load games); however, loading of the old DAT-file variant is
not.

DSK, UDI, FDI, TD0, MGT, IMG, D40, D80, SAD, TRD, SCL and OPD disk images are
supported when a disk interface is being emulated, including the integrated disk
drives on +3, Pentagon or Scorpion machines as well as the +D, DISCiPLE, DivIDE,
DivMMC, ZXMMC, Opus Discovery, Beta 128 and Didaktik 80 interfaces. DCK
cartridge images are supported when emulating a Timex 2068 variant. Interface 2
ROM cartridges are also supported.

Finally, there is also support for reading and writing the RZX input recording
format.
