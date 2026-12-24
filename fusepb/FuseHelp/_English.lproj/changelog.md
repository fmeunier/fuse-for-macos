---
title: What's New In Fuse?
description: This section describes the changes for recent versions of the Fuse emulator.
---

## What's new in Fuse for macOS 1.10.2

### Emulation core improvements:
* Open EmuZWin (`.ezx`) snapshots (XJ and Fredrick Meunier). Finder also supports Quick Look previews, thumbnails and Spotlight indexing for these files.
* Emulate floating bus behaviour on the Spectrum +2A and +3 (fixes bug #360; thanks, Woody, Nicholas Naime, Sergio Baldoví and Rob Pearmain) (Fredrick Meunier).
* Connect the ZX Printer independently of serial and parallel printers (fixes bug #277; thanks, Stuart Brady). See [Printer Emulation](printer.html) (Fredrick Meunier).
* Correct screenshot capture on Timex displays (Fredrick Meunier).

### Disk and tape improvements:
* Improve reading of extended DSK images with oversized tracks (fixes bug #473) (Gergely Szasz and Fredrick Meunier).
* Track floppy drive motor state even when no disk is inserted, and reject truncated UDI disk image headers (Fredrick Meunier).
* Avoid repeatedly checking for loader patterns during accelerated loading (patch #530) and report reset failures during tape autoload (Fredrick Meunier).

### macOS improvements:
* Reduce the time the emulator window appears blank at startup and fix missed screen updates when entering or leaving full screen while paused (Fredrick Meunier).
* Prevent a burst of fast emulation when resuming with sound disabled (Fredrick Meunier).
* Release joystick inputs when the emulator loses focus (Fredrick Meunier).
* Fix missed key presses and releases when macOS sends Recreated ZX Spectrum keyboard events without a character (fixes bug #56) (Fredrick Meunier).
* Fix overlapping controls and delayed menus in Real Joystick Setup. Start normally when a configured joystick is disconnected, without losing its settings (Fredrick Meunier).
* Keep the debugger window open without blocking the rest of the application while emulation is stopped. Refresh the debugger after a reset and let Command-Q quit Fuse even when the debugger is the active window (Fredrick Meunier).
* Stop RZX recording or playback before resetting or changing machines (Fredrick Meunier).
* Preserve saved machine and peripheral settings when Fuse temporarily falls back to a different configuration because a ROM is missing (Fredrick Meunier).
* Open SCR and MLT screen images when launching Fuse from the Finder (Fredrick Meunier).
* Fix a crash when saving a modified +3 disk during ejection and improve error reporting when saving media (Fredrick Meunier).
* Fix New, Open and Write Protect for Microdrive 2 so they no longer affect Microdrive 1. Remember where a new cartridge was first saved so subsequent saves don't ask for a filename again (Fredrick Meunier).
* Fix Save and Close for DivMMC and ZXMMC cards, and prompt to save modified cards when quitting (Fredrick Meunier).

## What's new in Fuse for macOS 1.10.1

### Tape improvements:
* Support writing PZX files from the tape save dialog (Fredrick Meunier).
* Improve direct tape recording timing and polarity, correct playback timing on machines with clocks other than 3.5 MHz, and support ROM tape traps for standard PZX data blocks (Fredrick Meunier).
* Avoid mistaking keyboard scans for tape loader activity (thanks, Sergio Baldoví) (Fredrick Meunier).
* Preserve complete UTF-8 tape browser descriptions and show CSW recording details and stored RLE sample rates (Fredrick Meunier).

### Emulation core improvements:
* Improve AY sound accuracy across video frame boundaries (Fredrick Meunier).
* Correct restoration of machine and peripheral ROMs from snapshots (thanks, Sergio Baldoví) (Fredrick Meunier).
* Improve Timex cartridge loading, reset, replacement, ejection and snapshot handling (thanks, Sergio Baldoví) (Fredrick Meunier).
* Correct UDI and FDI disk image decoding, and clear joystick state on reset and snapshot load to prevent stuck inputs (Fredrick Meunier).
* Correct composite 3x scaler rendering at the right edge of the screen and movie recording across embedded RZX snapshots (thanks, Alberto Garcia) (Fredrick Meunier).

### Audio improvements:
* Improve Core Audio to reduce audio latency where possible (Fredrick Meunier).
* Add balanced low-level noise during exact silence to prevent DAC auto-muting on some devices (thanks, Alberto Garcia) (Fredrick Meunier).

### macOS improvements:
* Modernise the Poke Finder and binary import/export dialogs with native SwiftUI layouts (Fredrick Meunier).
* Correct RAM bank and offset reporting in Poke Finder results (fixes bug #32) (Fredrick Meunier).
* Fix the X key when using a Recreated ZX Spectrum keyboard (fixes bug #36) (Fredrick Meunier).
* Prevent quitting from hanging while keyboard events are being forwarded to the emulator (Fredrick Meunier).
* Coordinate debugger exit and application termination with emulator teardown, preserving the debugger's process exit status (thanks, Joerg Pleumann) (Fredrick Meunier).
* Skip unavailable disk controllers when selecting a drive (thanks, Amru Shabeer) (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.10.0

### Emulation core improvements:
* Improve automatic detection and acceleration of custom tape loaders, preserve tape signal state when switching from ROM traps, and stop automatically restarting tapes at end of tape (Fredrick Meunier).
* Correct tape-loading sound through the beeper and handle unusual tape flag blocks (Fredrick Meunier).
* Refuse to save classic DSK images containing unformatted tracks, avoiding invalid disk images (thanks, Sergio Baldoví) (Fredrick Meunier).

### Machine-specific improvements:
* Support 8K and 16K Interface 1 ROM images, including their size in snapshots (thanks, Andy Potter) (Fredrick Meunier).
* Support the DISCiPLE on 128K machines, with an inhibit switch in Peripherals preferences (thanks, Stuart Brady, Alan Pearson and Gergely Szasz) (Sergio Baldoví and Fredrick Meunier).
* Correct +D address decoding (Fredrick Meunier).

### RZX improvements:
* Improve playback compatibility with older Fuse, Spectaculator and SPIN recordings, including interrupt timing, snapshot paging and tape-save input (Fredrick Meunier).
* Place autosave snapshots after interrupt processing for more reliable unfinalised recordings (thanks, Sergio Baldoví) (Fredrick Meunier).

### Quick Look and Spotlight improvements:
* Improve SCREEN$ extraction from Microdrive images, rejecting corrupt, duplicate or incomplete records instead of displaying damaged previews (Fredrick Meunier).
* Improve Spotlight filename indexing for Microdrive images, ignoring malformed records and bad checksums (Fredrick Meunier).

### Miscellaneous improvements:
* Improve composite scaler performance and edge colours (Fredrick Meunier).
* Show pulse counts for RLE Pulse tape blocks and add the FMF extension when recording movies (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.9.2

### Emulation core improvements:
* Improve ZX Spectrum ULA beeper emulation with separate MIC and speaker paths, improved speaker-response modelling and automatic machine-appropriate speaker selection (Fredrick Meunier).
* Preserve snapshot peripheral ROMs across soft resets and correct Multiface ROM handling after machine resets (Fredrick Meunier and Sergio Baldoví).
* Correct tape traps for short ROM blocks and emulate the ROM flag comparison performed by real hardware (Fredrick Meunier; thanks, Woody).
* Avoid rereading startup media and reduce display dirty-tracking memory usage (Fredrick Meunier).

### macOS improvements:
* Improve communication between the main UI and emulator threads, avoiding synchronous callback deadlocks and stale keyboard state after changing applications (Fredrick Meunier).

### Quick Look and Spotlight improvements:
* Add Spotlight metadata for HDF, Opus, DISCiPLE/+D and Didaktik disk geometry, Interface 2 and Timex DCK cartridges, tape and RZX contents, and additional snapshot peripherals (Fredrick Meunier).
* Correct SCREEN$ extraction from Microdrive images, including screen data stored in the first record (Fredrick Meunier).
* Validate embedded TZX screen and inlay data before extracting Quick Look images (Fredrick Meunier).
* Identify MLT screenshots as MultiColour rather than HiColour in Spotlight metadata (Fredrick Meunier).

### Miscellaneous improvements:
* Allocate Pokefinder working memory only when needed (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.9.1

### New features:
* Replace the legacy OpenGL display renderer with a Metal renderer (Fredrick Meunier).
* Quick Look thumbnails and previews can now display SCREEN$ files stored in Microdrive cartridges (Fredrick Meunier).
* Spotlight now indexes filenames in tape images, Microdrive cartridges, TR-DOS disk images and SCL archives, and disk geometry in +3 DSK/EDSK images (Fredrick Meunier).

### Scaler improvements:
* Add PAL TV composite filter chroma blending across lines (Fredrick Meunier).

### Miscellaneous improvements:
* Fall back to the default settings when loading a settings file fails (Fredrick Meunier).
* Decode BASIC tokens and symbols in tape header names (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.9.0

### New features:
* Add NTSC TV filters and update the PAL TV filters to the new composite-video implementation (derived from snes\_ntsc by Shay Green) (patch #374) (matja and Fredrick Meunier).
* Support for automatic application updating (Fredrick Meunier).

### Emulation core improvements:
* Tape traps now restore the pulse level correctly after loading a ROM block (fixes bugs #398, #401, #402 and #411) (Alberto Garcia).
* TZX handling now preserves the embedded pause at the end of a block (fixes bugs #377 and #480) (Alberto Garcia).
* Pressed keys are now released after restoring a snapshot (fixes bug #77) (thanks, jdaw1) (Fredrick Meunier).

### Debugger improvements:
* Add modulo (`%`) and bit-shift (`<<`, `>>`) operators to debugger expressions (Fredrick Meunier).

### Miscellaneous improvements:
* Support Microdrive (MDR) file write-protect and sector count metadata in Spotlight (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.8.0

### New features:
* Add new Quick Look thumbnail and preview extensions (Fredrick Meunier).

### Emulation core improvements:
* Speed up display dirty-bit scanning (Fredrick Meunier).

### Debugger improvements:
* Remove `$`-prefixed hexadecimal input syntax from the debugger; use `0x` for hexadecimal values (fixes bug #407) (thanks, Gergely Szasz and Sergio Baldoví).
* Fix missing bit numbers in DD/FD CB disassembly (fixes bug #515) (Cesar Hernandez).

### Miscellaneous improvements:
* Migrate the Preferences window panes to SwiftUI (Fredrick Meunier).
* Fix tape browser main-thread window access (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.7.0

### New features:
* Add Currah μSpeech emulation (Stuart Brady, Vic Chwe and Sergio Baldoví).

### Emulation core improvements:
* Z80 flags register is now correct after SCF and CCF (Sergio Baldoví).
* Fix activation of joystick and IF2 peripherals when loading a snapshot (thanks, ICEknight) (Sergio Baldoví).
* More accurate emulation of AM29F010B flash ROM (Guesser).
* EDSK disk images: allow loading unformatted disk images (fixes bug #455) (Gergely Szasz).
* EDSK disk images: allow merging disk sides with different bytes per track (fixes bug #454) (Gergely Szasz).
* EDSK disk images: handle special "Stored data length" extension per Simon Owen's spec, fixing load of Cabal, NARC and Robin of Sherlock (fixes bug #452) (Gergely Szasz).
* EDSK disk images: pad disk tracks to a multiple of 256 bytes, fixing Action Countdown, Discology +3, Genial, Gonzzalezz, SP5 and Trigger (Lightgun) (fixes bug #451) (Gergely Szasz).
* Fix SCAN bug in uPD765 FDC, allowing formatting on CP/M Plus and Fuzix (fixes bug #453) (thanks, Phil Reynolds and Vic Chwe) (Gergely Szasz).

### Scaler improvements:
* Fix display corruption with HQ 3x scaler (thanks, Philip Kendall) (Sergio Baldoví).
* Fix antialiasing effect of AdvMAME3x scaler (Sergio Baldoví).

### Miscellaneous improvements:
* Fix resize window crash (Fredrick Meunier).
* "Save binary" can once again save 65536 bytes (regression introduced in 1.5.6; thanks, thrice) (Philip Kendall).
* Saving and loading binary data no longer increments tstate count or triggers breakpoints (thanks, Sergio Baldoví) (Philip Kendall).
* More improvements disabling phantom typist after finishing loading TAP or standard ROM TZX files (thanks, Alberto Garcia) (Fredrick Meunier).
* "Variant" Alkatraz loaders (e.g. Gauntlet 3 and Shadow Dancer), "Variant" Search Loader programs (e.g. Lotus Esprit Turbo Challenge and Space Crusade) and Dinaload loaders (e.g. Astro Marine Corps) are now accelerated (Philip Kendall).
* Stop RZX playback/recording on machine reset/change (Sergio Baldoví).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.5.6

### Emulation core improvements:
* Z80 flags register is now correct after SCF and CCF (Sergio
Baldoví).

### Miscellaneous improvements:
* More improvements disabling phantom typist after finishing loading TAP or standard ROM TZX files (thanks, Alberto Garcia) (Fredrick Meunier).
* Saving and loading binary data no longer increments tstate count or triggers breakpoints (thanks, Sergio Baldoví) (Philip Kendall).
* "Variant" Alkatraz loaders (e.g. Gauntlet 3 and Shadow Dancer), "Variant" Search Loader programs (e.g. Lotus Esprit Turbo Challenge and Space Crusade) and Dinaload loaders (e.g. Astro Marine Corps) are now accelerated (Philip Kendall).
* Stop emulator recording playback/recording on machine reset/change (Sergio Baldoví).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.5.5

### Emulation core improvements:
* Improve sound accuracy on Unix 64 bits systems (thanks, Fredrick Meunier) (Sergio Baldoví).

### Miscellaneous improvements:
* Allow the use of real joystick hats/dpads (thanks, Sarah) (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.5.4

### Miscellaneous improvements:
* Save SCR from current display file (thanks, Einar Saukas) (Fredrick Meunier).
* Use 44.1KHz as default sound frequency (Fredrick Meunier).
* Fix TC2048 and TC2068 timings regression (Sergio Baldoví).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.5.3

### Emulation core improvements:
* Disable inactive peripherals after loading a snapshot (Sergio Baldoví).

### Miscellaneous improvements:
* Re-enable sound after phantom typist finishes loading TAP, standard ROM TZX
  or +3 DSK images (thanks, Alberto Garcia) (Fredrick Meunier).
* RZX files containing a snapshot which cannot be compressed are now written
  correctly (Philip Kendall, thanks Chris Flynn).

## What's new in Fuse for macOS 1.5.2

### Emulation core improvements:
* Emulate ROM bug loading zero length blocks when using tape traps
  (ub880d).

### Machine specific improvements:
* Fix the format of double-sided +3 disks (Sergio Baldoví).

### Miscellaneous improvements:
* Spectrum reset is accelerated when auto-load is enabled and a
  file is loaded from the menu (Fredrick Meunier).
* Add preferences for changing the auto-load mode (Fredrick Meunier).

## What's new in Fuse for macOS 1.5.1

### Debugger improvements:
* Prevent crash when we try to disassemble an instruction with many DD or FD
  prefixes (Philip Kendall; thanks, Miguel Angel Rodríguez Jódar).
* Fix crash when setting debugger variables (Gergely Szasz).

### Profiler improvements:
* Prevent crash when we try to profile an instruction with many DD or FD
  prefixes (Philip Kendall; thanks, Sergio Baldoví).

## What's new in Fuse for macOS 1.5.0

### Debugger improvements:
* Ensure conditional timed breakpoints work correctly (Philip Kendall).

### Miscellaneous improvements:
* Autoload snapshots replaced by a "phantom typist" which types LOAD "" or
  similar.
* Alkatraz loaders (e.g. Cobra and Fairlight) are now accelerated (Philip
  Kendall).

## What's new in Fuse for macOS 1.4.1

### Emulation core improvements:
* Improvements to the loader acceleration code to reduce errors - Blood
  Brothers, City Slicker, Driller, Dynamite Dan, Games Compendium (by Gremlin),
  Joe Blade II, Kokotoni Wilf, Powerplay, Saboteur, Trapdoor and Zanthrax now
  all load successfully (thanks, windale and ub880d) (Philip Kendall).
* Multiface 3 returns values stored from ports 0x1ffd and 0x7ffd (thanks,
  Fredrick Meunier) (Sergio Baldoví).
* Set contention for DivIDE/DivMMC EPROM memory and clear data to 1's (Sergio
  Baldoví).
* Fix generation of malformed RZXs (thanks, Nicholas Naime) (ub880d).

### Debugger improvements:
* Add new "tape:microphone" and "spectrum:frames" system variables to allow
  access to the current tape level and frame count since reset (Philip Kendall).

### Deprecated features removed:
* All Z80 variables in the debugger must now be referenced as "z80:NAME" rather
  than just "NAME" e.g. "set z80:af 0x1234" rather than just "set af 0x1234"
  (Philip Kendall).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.4.0

### New features:
* Add DivMMC emulation (Philip Kendall and Sergio Baldoví).
* Add ZXMMC emulation (Philip Kendall and Sergio Baldoví).

### Miscellaneous improvements:
* Add support for MLT format screenshots (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.3.8

### Emulation core improvements:
* Add workaround for Multiface One and 128 clash (thanks, Fredrick Meunier)
  (Sergio Baldoví).
* Limit RZX sentinel warning to once per playback (Sergio Baldoví).
* Disable Melodik interface on 128K machines (Sergio Baldoví).
* Correct the list of machines for Multiface One (Fredrick Meunier).
* Fix Z80 snapshot writing when +D is enabled (thanks, Fredrick Meunier) (Sergio
  Baldoví).
* Fix offset of keyboard mappings in Z80 v3 snaphots (Sergio Baldoví).
* Don't use MDR random length by default (Fredrick Meunier).
* Also include Eject options for Opus and Didaktik disk interfaces (thanks,
  Alain Vezes) (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.3.7

### New features:
* Add Multiface One/128/3 interface emulation (Gergely Szasz and Sergio
  Baldoví).

### Machine specific improvements:
* Restore +2A/+3 ALL_RAM mode from snapshots (Sergio Baldoví).

### Miscellaneous improvements:
* Fix crash when saving CSW tapes (thanks, Nicholas Naime and Fredrick Meunier)
  (Sergio Baldoví).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.3.6

### New features:
* Add Covox interface emulation (Fredrick Meunier).

### Emulation core improvements:
* Disable accelerate loader while recording RZX files (thanks, windale) (Sergio
  Baldoví).
* Fix releasing captured Kempston mouse (thanks, Robert Uttley) (Fredrick
  Meunier).

### Miscellaneous improvements:
* Restored ability to select save formats (thanks, TomD) (Fredrick Meunier).
* Work around invalid "used bits in last byte" field in TZX tapes (thanks,
  Philip Kendall and Sergio Baldoví) (Fredrick Meunier).
* Save SpecDrum level as unsigned in SZX snapshots (Sergio Baldoví).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.3.5

### Emulation core improvements:
* Disable tape traps when playing/recording RZX files (thanks, windale) (Sergio
  Baldoví).
* Silently skip PLTT blocks in SZX snapshots (thanks, windale) (Fredrick Meunier
  and Sergio Baldoví).
* Validate "used bits in last byte" field in TZX tapes (thanks, Nicholas Naime
  and Fredrick Meunier) (Sergio Baldoví).
* Fix the load of PZX tapes with malformed strings (thanks, Nicholas Naime)
  (Sergio Baldoví).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.3.4

### Debugger improvements:
* Fix syntax for "breakpoint read" debugger command in the manual (thanks, Andy
  Chadbourne) (Sergio Baldoví).

## What's new in Fuse for macOS 1.3.3

### Emulation core improvements:
* Add support for the hidden MEMPTR register (thanks, Boo-boo, Vladimir Kladov
  and the members of the "Z80 Assembly Programming On The ZX Spectrum"
  Facebook group) (Philip Kendall).
* Mark new disks as needing to be saved (Gergely Szasz).

### Miscellaneous improvements:
* Remove duplicated insert/eject code from DivIDE, Simple IDE and ZXATASP
  interfaces (Philip Kendall).
* Improve IDE interface master/slave initialisation code (Philip Kendall).
* Fix multiple save of disks (Gergely Szasz).
* Allow overwriting disk images (Gergely Szasz).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.3.2

### Emulation core improvements:
* Allow keyboard arrow keys to be used as a cursor joystick (thanks,
  solaris104) (Fredrick Meunier).
* Limit sound generation to less than 500% speed (thanks, windale and
  Sergio Baldoví) (Fredrick Meunier).

### Miscellaneous improvements:
* QuickLook Generator: speed improvements by enabling concurrent requests
  (Fredrick Meunier).
* New Fuse Help with improved organisation and cross-references (Fredrick
  Meunier).

### Various other minor bugfixes.

## What's new in Fuse for macOS 1.3.1

### Emulation core improvements:
* Warn on inserting a disk image larger than the emulated drive (thanks,
  Stefano Bodrato) (Fredrick Meunier).

### Miscellaneous improvements:
* Fix Recreated ZX Spectrum Bluetooth keyboard support on the Mac (thanks, Allan
  Høiberg and Jason Hudson) (Fredrick Meunier).

### Various other minor bugfixes.

## What's new in Fuse For Mac OS X 1.3.0

### New features:
* Recreated ZX Spectrum Bluetooth keyboard support (thanks, thrice, Philip
  Kendall and Sergio Baldoví) (Ekkehard Morgenstern).

### Emulation core improvements:
* Reset machine when auto-loading TR-DOS disks (thanks, BogDan Vatra and
  Fredrick Meunier) (Sergio Baldoví).

### Machine specific improvements:
* Update +3e ROMs to v1.43 (Sergio Baldoví; thanks, Garry Lancaster).

### Various other minor bugfixes.
