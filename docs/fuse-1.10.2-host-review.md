# Fuse 1.10.2: Phase 3 closeout and Phase 4 gaps

**Current decision:** normal Cocoa launches use bulk host preparation. The
initial review below records the earlier execution checkpoint. Phase 4 added
native preference isolation, diagnostic delivery, ROM and startup policy, then
switched preparation after isolated desktop acceptance (see `.6.4`).

## Scope and evidence

Reviewed macOS `fb799f2` with `fuse/` at `e99891f8` against the peeled
`fuse-1.10.2` release `babca4bd541aba6015783ea5c0bda5c0e2345d9b`, not development
HEAD. The `fuse-host*.h` interfaces, `fuse-config.c`, `fuse-host.c` and
`fuse-operations.c` match the tag. The settings generator and data do not.
Use the matching generated headers and implementation for each build; do not
move a generated `settings_info` between the reference build and Cocoa.

Rechecked the following on the Mac at this checkpoint:

- `make test-host-reference`: passed. The isolated tagged null frontend
  compares legacy, frame and mixed/partial budget automation results including
  RZX, tests host preparation and operations, and checks sound scheduling and
  equivalence. The additional worker test checks frame-edge stepping, copied
  display lifetime, stale commands and pause independence. It is not a native
  Core Audio or Metal comparison.
- `make test-core`, `make test-worker-lifecycle` and `make test` passed (238
  Mac tests). Native processes covered normal quit, unavailable joysticks and
  debugger-command exit. The latter does not exercise an open debugger panel.
- `fusepb/tests/test_{worker_pause,debugger_break,rzx_reset,rom_preferences,rom_availability,startup_rom_preflight,startup_rom_failure}.py`
  passed. These include extracted-method and source checks, not end-to-end
  host preparation using Cocoa settings.
- Prior desktop acceptance covered gameplay/sound, pause across Settings,
  debugger Step/Continue/Break/close, fastload, a real joystick and changing
  machine during Spectaculator replay followed by Quit. The earlier temporary
  panel probe is not a checked-in regression test. No Intel runtime claim.

## Phase 3 disposition

`Emulator.m` uses one worker for both `fuse_run_frame()` and
`fuse_run_tstates()` via `WorkerDebugger.h`. It polls native input before an
active turn, not at every emulated boundary. There is no Cocoa-specific
`spectrum.c` hook. The worker stops the timer and parks on debugger stops;
`DebuggerDisplay.h` copies values before AppKit delivery. Commands return via
`EmulationSessionController` to the worker run loop. Shutdown is worker-owned.
The app has one preparation path. No build switch, retry or fallback to
`cocoa_fuse_init()` is provided.
No restart, nonblocking I/O or bounded latency guarantee follows.

| Remaining work | Evidence and acceptance |
| --- | --- |
| **`.5.4` Terminal selection error** | `fuse_engine_end_machine_operation()` in `fuse.c` enters `LEGACY_FAILED` on `FAILED`; `fuse-host.h` permits only shutdown. `Emulator.applyMachinePreference` instead rewrites a string and returns to `PreferencesController.handleWillClose:`, which continues display/joystick/peripheral work. Later turns cannot run. Distinguish rejection from terminal failure, stop scheduling, report once and shut down without further core mutation. Test failed ROM switch and recoverable rejection separately. This is a code-path finding, not a reproduced hang. |
| `.5.5` Turn and pause outcomes | `runWorkerFrame:budget:` handles completion and debugger stop explicitly; exit relies on `fuse_exiting`. Other outcomes share a retry path. A delay on the audio path is not decision handling. Park a pending decision until resolved; do not enable new decision-producing calls without a responder. Allow a new budget after interruption. A rejected final unpause restores `isPaused = 1` without scheduling a retry; the stand-in test calls unpause again. Exercise the real owner-loop recovery. `event_timer` still has a Cocoa writer but no tracked reader; retire the flag, not unrelated timer work. |
| `.5.6` Evidence | Verify native 50/60 Hz transitions, partial-budget progress, read/write watchpoints, and quit while stopped. The same-revision null comparisons do not establish these UI/timing properties. |

Phase 7 (`.9`) is now a parity and cleanup pass. Do not build another bridge.
Audit remaining legacy `ui_debugger_*` entry points and live reads in
`DebuggerController.m`, stale displays after reset or machine change, edit and
breakpoint parity, and recovery from a rejected command. The desktop choice of
a nonmodal panel supersedes the earlier plan to retain modality.

## Phase 4: what the release actually provides

### 1. Isolate generated operations first (`.6.1`)

At review time `fuse_host_copy_settings()` reached Cocoa preference registration
through `settings_copy()` and `settings_defaults()`. A read-only worker snapshot
therefore touched AppKit. The following changes remove that dependency.

**Checkpoints 1–2:** Open Recent owns and persists its paths independently
of settings autosave. `cocoa_register_defaults()` runs on the main thread at
launch and after resetting the shared
defaults instance. Normal Cocoa sessions save automatically. The old
`autosavesettings` key is neither registered, read nor written; the explicit
`--no-autosave-settings` test override still works. Explicit legacy preference
reads and writes remain separate from the core ownership operations;
normal startup and shutdown now use detached native values instead.

**Checkpoint 3:** `fusepb/settings-cocoa.pl` removes the native conversion
column and recent-list row before invoking the unmodified Fuse 1.10.2
`settings-header.pl` and `settings.pl` on the same normalized schema. It does
not patch generated code. `SettingsCore.c` compiles `settings_core.inc` as C;
`settings.m` now contains only wrapper-generated Objective-C. The record has
no Cocoa sidecar. Rebuild all clients together; never interchange records
across builds. `settings.dat` and `ui/options.dat` still differ from the tag.

`fusepb/settings-preferences.pl` now generates registration, preference reads
and writes directly from the Cocoa schema. Its initial values include 13
launch-file keys that are intentionally not read or written. Empty ROM fields
select default ROMs; empty optional strings clear using the core string setter.
`settings-cocoa-header.pl --bindings` shares the preflight machine slots with
the ROM editor. The editor exposes 40 machine slots and 12 peripheral slots;
SpeccyBoot and TTX2000S have preference mappings but no editor rows.
`settings-startup.pl` owns the temporary Cocoa `settings_init` and `settings_end`
entry points. It applies native defaults, preferences, then explicit launch
arguments, preserving the media argument index and test autosave suppression.
The schema builds the existing macOS getopt table, not the separate upstream
automation build. The generated native side can be built independently with
`cd fuse && perl ../fusepb/settings-cocoa.pl --native settings.dat`.

The core's 40 machine and 14 peripheral slots match the released order. Do not
use `SETTINGS_ROM_COUNT` (30) as the slot count. `SettingsCore.c` confines the
eight ROM spelling aliases to one translation unit. Its self-copy guards avoid
freeing the source before copying it. `show_help` and `show_version` are
transient CLI requests, not preferences; use upstream behaviour.

**Shutdown:** The released generator depends on setuid rather than memory.
A native build with `FUSE_STARTUP_TEST` observed memory teardown first, then
exactly one settings callback with the record still owned. The writer uses
only record values, not live machines. A normal quit persisted the changed
speed; a subsequent explicit no-save run left it intact across relaunch.

After `make fuse`, run `python3 fusepb/tests/test_settings_release.py` to
check both scripts against the local tag, compare generated bytes and verify
launch mappings. Git is not required for production generation. Run
`python3 fusepb/tests/test_settings_boundary.py` for the linked Deployment
objects, plus `test_rom_preferences.py` and `test_recent_snapshots.py` in
`fusepb/tests/` for native round trips.

### 2. Resolve the diagnostic gap (`.6.2`)

`fuse_host_prepare(config, resources)` accepts a diagnostic callback via
`fuse_host_config_set_diagnostics()` but only a subset of settings.
`fuse_host_prepare_settings(settings, resources)` accepts a full record but
calls `prepare_host(NULL, settings, resources)`. `fuse.c` passes that NULL to
`fuse_engine_set_host_diagnostics()` in `fuse-config.c`, clearing the callback.
While host resources are active `ui.c` bypasses the legacy UI error handler.
Console output remains, but normal Mac error delivery is lost throughout the
session. The released null test for config diagnostics does not cover this gap.

Prefer an upstream entry accepting both a bulk record and notification context.
If adopting before a later tag, review a minimal downstream adapter at the
shared preparation boundary. Copy severity and text synchronously on the
worker; deliver on the main thread after returning, including startup failure
before termination. Do not block, reenter or turn notices into decisions.
Keep console-only RZX messages distinct. Do not prepare twice or initialize
with a subset then reset to compensate for missing startup settings.

**Temporary downstream implementation (after this review):** The private
`cocoa_prepare_settings_with_diagnostics()` passes a callback and borrowed
context through 1.10.2's existing validation, registration and cleanup. It does
not expand either public host interface. `fusepb/models/HostDiagnostics.h`
collects copied messages into a worker-owned `NSMutableArray` created before
preparation. The worker drains the inbox after turns and shutdown, ordering
termination after final main-thread delivery.
The adapter is not used by legacy startup. `python3 fusepb/tests/test_host_diagnostics.py`
tests extracted registration code with simulated initialization and teardown;
it does not establish integrated Cocoa startup parity. `make test-host-rom`
now also exercises the bridge in an isolated Cocoa app (see `.6.4` below).

At the next merge, verify the released signature, replace the private call with
`fuse_host_prepare_settings_with_diagnostics()`, and drop the compatibility
changes in `fuse.c`, `fuse.h`, `fuse-engine.h` and `fuse-config.c`. Keep the
Cocoa inbox and replace the extraction test with the released API test.

### 3. Stage runtime edits (`.6.3`)

At review time `PreferencesController.m` wrote defaults on opening, reloaded
live settings on closing, and ran posthooks on AppKit. SwiftUI `@AppStorage`
and `JoystickConfigurationController.m` also wrote through. Pausing does not
make these owner-thread host operations. Stage edits and submit a diff to a
fresh worker-owned copy.
Only include runtime fields allowed by the matching `settings_check_runtime()`.
Keep autosave, fullscreen, status bar and native presentation outside the batch.
Free owned copies with `fuse_host_free_settings()`. Applying is not saving.

**Candidate construction:** The generated
`cocoa_build_runtime_candidate()` compares two borrowed, typed snapshots,
merges only edited runtime fields into a fresh `fuse_host_copy_settings()`
record and validates with `legacy = 0`. It never imports `start_machine` from
the edited snapshot. `test_settings_release.py` checks the field set against
the released validator.

**Worker transaction:** `WorkerSettings.h`
stages a changed machine target before host submission. The explicit choice in
Settings authorizes the switch, so the worker proceeds without a second dialog.
A required peripheral reset goes back to AppKit only if Confirm Actions is
enabled in the proposed settings. Otherwise the worker proceeds automatically
through the same revalidation and RZX teardown.
A pending proposal and the pre-approval state stay on the worker. A generation
identifies each question. Cancel or discard releases both records. Approval
rechecks state and validation, consumes the answer before calling out, then
stops RZX before submitting the authorized change. Readback after `OK` or
`MEDIA_ERROR` is owned by the caller. A missing readback must not cause a
second apply. `test_settings_boundary.py` links Deployment's real copy, apply,
validation and free paths with simulated engine admission and device effects.

**Native staging (connected to the panel):** `cocoa_preference_values()`
projects a record into an immutable dictionary without touching shared defaults.
On the main thread, `SettingsDraft` seeds a unique defaults suite for one
presentation. The suite is disk-backed, not a volatile domain. `changes` only
returns edited keys from the opening projection. `cocoa_read_preferences()`
reads a supplied store, retaining the existing string and ROM conversions.
Both SwiftUI hosting views use the draft as their default AppStorage store.
Joystick Apply writes into the outer draft; Reset and printer file choices
are staged too. ROM paths stay in the panel's editable row dictionaries.
The modal cleanup detaches both hosting views and discards the suite. The
native execution probe reuses one controller, checks Video's automatic
filter repair in the draft and exercises nested joystick Apply and Cancel.

**Panel handoff:** Opening copies a worker snapshot by value. AppKit builds
ROM rows from a detached record. After the modal loop returns, but before
releasing its pause, the panel sends only normalized edits. The worker merges
these onto current state, retaining the proposal across any authorization
alert. The host owns machine, peripheral and printer operations. Presentation
and physical joystick edits are applied on the worker after host acceptance
and readback. AppKit persists returned values for edited keys, not the draft.
The isolated native execution probe cancels a mixed DivMMC edit, approves
enable and disable, then verifies prompt-free switching in both audio modes.

- Submit with `allow_reset = 0`. `NEEDS_RESET` leaves the candidate unapplied;
  return to AppKit, authorize explicitly, then revalidate before resubmission.
  On cancel, discard proposed changes including any eager defaults writes.
- **Machine selection is different.** In `fuse-config.c:fuse_settings_apply`,
  `periph_postcheck()` runs only when there is no machine target. A changed
  `start_machine` selects immediately even with `allow_reset = 0`. Authorize
  destructive changes before submission and preserve the existing RZX stop
  policy before replacing the clock. Do not apply a second machine switch or
  duplicate `periph_posthook()` after success.
- ROM-only edits affect the next load, not the running machine. A printer
  `MEDIA_ERROR` can leave settings applied and the output disabled; read back
  actual state. Do not roll back blindly or retry a terminal `FAILED`.

### 4. Prepare once with native resources (`.6.4`)

**First checkpoint (not wired into startup):** `fusepb/models/HostROM.h`
resolves one configured slot against its bundle default and permitted sizes.
`python3 -B fusepb/tests/test_host_rom.py` exercises this byte resolver under
AddressSanitizer after `make fuse`. Each success owns a fresh buffer; failure
leaves no release obligation. This is not yet an engine callback test.

**Slot adapter (also not wired into startup):** `HostROMProvider.h` uses
`COCOA_HOST_ROM_SLOTS`, generated from `settings.dat` and the load sizes in
`machines/` and `peripherals/`. Two slots can share a missing override but
require different bundled fallbacks. A detached host record carries the field
name and configured path together, so acquisition needs neither a reverse
filename lookup nor access to live settings. Decode a detached copy before
preference projection or persistence. Never write these internal names to
native defaults. The 53 bank slots exclude `rom_sp0256`: µSpeech reads that
speech data directly through `utils_read_auxiliary_file()` in 1.10.2.
`test_settings_boundary.py` exercises the callback with synthetic resources,
shared overrides, and the built Cocoa settings objects, not the full engine.

**Native engine probe:** After `make fuse`, run `make test-host-rom` on a
logged-in Mac. Only the isolated test app redirects the worker's preparation
and shutdown calls to the `HostLifecycle.h` helpers. Each case uses a fresh
process. The probe checks acquisition/release counts, bundled and custom provenance,
wrong-size fallback, lazy ROM replacement on hard reset and embedded snapshot
precedence. A missing 48K ROM fails startup, as does a missing Interface 1
ROM with Interface 1 enabled and a valid 48K ROM. The peripheral disables
itself, but the engine still records a resource failure.

**Preflight:** `HostROMPreflight.h` checks banks
using the provider on a detached launch record. An unavailable saved model
can use a verified 48K fallback; an explicit selection cannot. `48_ntsc`
shares the 48K bank. Check optional devices against the resulting machine,
not the rejected one. Only enabled, supported devices with unavailable banks
are disabled in the launch copy. Report the missing bank, fallback and
skipped devices to the caller; preflight never writes preferences. The
worker boundary probe covers all 16 machine IDs. Native launch tests pair
the unguarded Interface 1 failure with a guarded success, and verify that a
wrong-sized second 128K bank selects 48K before the sole preparation call.
Preflight cannot guarantee that files will remain available until acquisition.

- Resolve saved-machine preflight and explicit selection before preparation.
  Map empty ROM paths to their default logical names. `fuse_host_resources`
  must provide `acquire_rom` through shutdown. Resolve bundled versus custom
  bytes, length, `custom` provenance and release ownership. Test missing and
  wrong-sized overrides, optional peripheral failures, standard-ROM autoload,
  embedded snapshot precedence and fallback **before** returning bytes.
  `machine.c` does not retry the filesystem after a provider failure. The
  callback receives a name, not the allowed size list or fallback slot.
**Action extraction:** `HostStartupActions.h` moves
all 33 rejected strings out of a detached record, including empty strings.
`test_settings_release.py` checks this inventory against both the release and
local `settings_request_startup_actions()`. The worker retains conflicting
requests for diagnostics but skips them in legacy order. Endpoints precede
media, snapshots precede tapes and recording, and debugger commands come
last. `test_settings_boundary.py` checks ownership, conflicts and failure
handling. The native probe saves a joystick snapshot in one process and
opens it in another. Both mapping questions block execution and recording;
only the test declines the mappings. The next action records a real RZX
once the snapshot completes. The cursor is not a general media dispatcher:
the caller owns the full pending request and supplies the result of each
consumed decision, including any follow-up ID.

**Launch input boundary:** The generated `cocoa_parse_launch_options()` is
shared by legacy initialization and detached host startup. It reports an
explicit machine only when getopt actually consumes that option. The probe
reads isolated preferences on the main thread, then applies real arguments
on the worker. It verifies saved speed 109, runtime override 117 and no-save
readback. `HostLaunchFiles.h` identifies a borrowed path after READY and
copies it into the appropriate action before dispatch starts. An untyped
snapshot after `--` overrides a named snapshot; a late path during a joystick
question returns BUSY without replacing it. Generic disks, inactive storage
controllers and unsupported inputs need explicit routing, not silent discard.

**Document-open handoff:** `FuseController` captures immutable path
copies on the main thread from `beginHostLaunch` until the final drain. The
initial drain leaves capture active so a second open cannot reenter the worker
while a startup decision is outstanding. The isolated `document-open` case
uses Launch Services to send an SZX to the verified temporary app, not via
argv or the default file handler. After READY, the worker parks a fresh
batch and returns to its run loop. `whenHostLaunchReady:` delivers the paths
once AppKit has finished launching, whether or not the worker was ready
first. No semaphore or nested launch loop is needed. The worker stages and
dispatches the snapshot, parks for both joystick answers, then starts RZX
recording. During the first question the probe submits a mutable tape path
and changes the original string. The tape remains absent until the probe
stops recording and calls `finishHostLaunch` on main. Ordinary Open then
mounts the tape and updates native history. `document-empty` also verifies
progress without a document. Normal Cocoa launches enable capture during
controller initialization and schedule the final drain on main.

**Lifecycle:** `HostLifecycle.h` uses the private
bulk diagnostic bridge and advertises Cocoa mouse input before preparation.
The ROM provider names the failed bank when the engine only sets its failure
flag. Preflight does not emit that error for recoverable checks. The native
probe verifies a real unknown-machine error after failed preparation and a
missing-tape error deliberately left for the final drain. The worker keeps
the inbox alive until `fuse_shutdown()` returns and queues delivery before
`emulatorDidFinish`. The test checks main-thread receipt before AppKit
termination, not interactive alert presentation.

Capture exit preferences while READY, before `fuse_exiting` or a pending
quit makes `fuse_host_copy_settings()` unavailable. Decode the ROM names
on the worker and pass only immutable native values to the main queue.
The worker captures on committed stop, not on a cancellable media check.
It also snapshots before an interactive debugger command, retaining the
result only on exit. The isolated app verifies speed 117 after each path
and a plain `48.rom` key; no-save launches keep 109. A future host quit
request that parks on a pending decision still needs separate handling.

**Breakpoint exit:** A private manual stop lets a startup debugger command
install `break 0` before the first opcode. The probe edits speed to 129
*after* arming the breakpoint. Its command exits inside the first turn, so
host readback is already refused. Only on `FUSE_RUN_EXITING`, the worker
projects the still-owned generated record directly before teardown. This
1.10.2 exception avoids copying on every frame; it is not for failed turns.
Frame and budget probes verify 129 saved and no-save retaining 109.

**Startup dispatcher:** `HostStartupDispatch.h` reserves each
operation, retains the full pending request and resumes on a consumed reply.
Invalid joystick slots leave the same question pending; stale IDs cannot
answer a subsequent one. Two real joystick questions precede tape insertion
and RZX recording. The tape alone activates the phantom typist, whereas the
same tape following a snapshot does not. A missing tape stops dispatch once
without starting recording. Interface 2 insertion is verified by reading a
marker byte from mapped memory after reset. Microdrive arguments order the
inputs, not the physical destinations: legacy `utils_open_loaded_file()`
passes -1 to choose the first empty drive. With drive 1 occupied, the eighth
argument loads into drive 2. Inactive Interface 1 or eight occupied drives
return a media error without replacing anything. Tests use a synthetic 8 KiB
Interface 1 bank for attachment checks, not firmware emulation.

A Timex Dock switches 48K to TC2068 but preserves an already capable TS2068.
A +3 DSK switches 48K to +3 and loads drive A. Missing files in both tests
leave 48K selected. Generic disk classification follows startup controller
priority and refuses an unconfigured 48K. A real SAD image mounts on +3,
Beta 128, +D, DISCiPLE, Didaktik 80 and Opus. Use ordinary Open for generic
+3/Beta autoload only where its machine routing agrees with startup; otherwise
insert explicitly rather than risk silent success without a mounted disk.
The probe observes the extra reset for +3 and Beta. A combined DSK/SZX launch
has the disk mounted without that reset while the snapshot waits for joystick
answers. A TRD selects Scorpion from 48K. Missing peripheral and Scorpion
firmware is represented by synthetic banks in these attachment tests, not
by a claim of working firmware. An inactive +D rejects explicit insertion.

**Storage and endpoints:** temporary RS-IDE images exercise master and slave
on Simple IDE, ZXATASP and DivIDE, plus ZXCF, DivMMC and ZXMMC. ZXMMC is
available on +3, not 48K. An untyped HDF with no configured controller uses
host Open to activate ZXCF. An explicit inactive target or a configured but
unavailable controller fails instead of redirecting the image. The worker
retains the controller and unit for a pending save decision. Simple IDE uses
the existing channel-only reset after successful insertion, including a
resumed replacement. The native dirty-storage probe uses ZXCF: a write
through the emulated ATA ports dirties sector zero. Save commits exactly that
sector to the outgoing image, Discard leaves it unchanged, and Cancel keeps
it mounted and dirty. The incoming image is unchanged in all three cases.

The probe connects RS232 RX/TX and SinclairNET to temporary files, not real
serial hardware. Missing TX stops before SinclairNET and leaves RX connected.
Fuse 1.10.2 lacks a host SinclairNET operation, so the worker calls the legacy
Interface 1 endpoint after checking availability. Unsupported kinds fail
with the argument retained.

**RZX:** the native harness records five frames in separate processes with
and without an initial embedded snapshot. Both replay after two explicit
joystick replies, even when the test removes the RZX after the first question.
External replay first parks for a snapshot path; cancellation and a missing
snapshot stop the batch without starting the conflicting recording. A wrong
reply kind, invalid path or duplicate ID cannot consume a live question.
`HostStartupQuestions.h` sends copied replay and mapping questions to the
main queue. The presenter uses the native snapshot filter and the existing
four joystick choices without a nested worker pause. The worker checks both
ID and question kind. With Set joysticks on snapshot load disabled, None
is returned without an alert, not cancellation of the snapshot. The isolated
probe substitutes panel selection and alert clicks, then checks actual
Joystick 1 and Keyboard assignments, cancellation and disabled prompts.
`Emulator.parkStartup:prompt:completion:` takes ownership of the file batch
and returns to the normal worker loop. AppKit sends each answer through
`submitMediaDecision:`. A chained question keeps the timer stopped; the
probe verifies a subsequent frame after success or cancellation. Quitting
from the chooser discards the parked batch without calling its completion.
These scenarios use the real scheduler without a semaphore or nested worker
loop. Production preparation and a desktop check with real panels remain.
The released host always asks for an external snapshot when there is no
embedded initial snapshot. Accept the extra chooser if Finder supplies a snapshot and such
an RZX together at launch. Revisit this when a released host API supports
current-state replay. Do not bypass host decisions for CLI parity.

**Media replies:** the worker routes tape, floppy and IDE/MMC save decisions
and disk-side merge replies by question kind and ID. AppKit uses the copied
Confirm Actions policy and does not pause a parked worker. Declining merge
loads the selected side rather than cancelling Open. The isolated test app
uses real +3 Side A/B images and substitutes alert responses. Save to a
retained target and Discard both chain to Merge. Cancelling the save chooser
or failing to write an unformatted disk leaves the dirty disk inserted and
suppresses Merge. Tape replacement uses two outgoing TAP blocks and one
incoming block. Save reproduces both original blocks, Discard writes nothing,
and Cancel or a failed write leaves the original tape mounted and modified.
The normal scheduler runs a frame after each outcome.

**Mac acceptance scope:** prioritize Finder and Dock opens, native media
questions, preference and ROM persistence, startup and shutdown. Keep the
internal automation hooks. Command-line combinations alone do not justify
new compatibility code or block cutover.

**Runtime Settings with host ROMs:** `beginHostSessionWithInbox:receive:`
opts the worker into the host lifecycle. Settings snapshots and accepted
readback decode host names. Edits merge on a detached native record before
re-encoding. The isolated app changes a single byte in a temporary 48K ROM,
checks it remains unchanged in mapped memory until hard reset, then clears
the override and verifies the bundled byte returns on the next reset. A
separate failed 128K selection consumes the ROM diagnostic once, skips
readback and saving despite autosave being enabled, and presents one
terminal alert after shutdown. Only the probe starts a host session.

- Queue approved Finder/media requests, endpoints and test debugger commands
  separately; use explicit operations after READY and preserve ordering. Do not silently
  drop unsupported actions or auto-answer a pending media decision. Coordinate
  with Phase 6 where a response is needed. Preserve internal test entry points
  separately; the bulk path ignores unit-test/help/version flags. This is not
  a new supported product CLI.
- Bulk startup skips `ui_init()`/`ui_end()`; preserve Cocoa's `ui_mouse_present`
  setup and keep display callbacks usable before preparation through teardown.
  Explicitly own save-on-exit before shutdown; the legacy writer is not installed.
  Invalid arguments are rejected before acceptance. An accepted failure consumes
  the attempt; show the error and finish, never prepare a fallback in-process.

**Full host execution:** `make test-host-execution` and `make test-worker-execution`
use the production startup path with `FUSE_COCOA_TRACE_STARTUP` for test-only
markers in the temporary app. Unlike `test-host-rom`, neither redirects the
initializer. Main captures preferences
before detaching the worker. The worker prepares with a provider that lives
through shutdown, queues the initial Finder batch and runs the normal scheduler.
A Launch Services TAP open with no emulator arguments checks tape presence on
every completed turn, window visibility, normal AppKit termination and a decoded
ROM preference in the isolated persistent domain. The same build runs Settings,
PAL/NTSC switching, debugger and quit probes with sound on and off, plus an
early breakpoint and terminal machine failure. Both execution targets check
their startup marker so a legacy launch cannot count as host evidence.

The host path presents copied diagnostics on main, combining repeated
messages within a batch. An unsupported Finder document produces one error,
ends that startup batch without retry and permits normal execution. Missing
128K and Interface 1 banks give one warning: the worker runs 48K without
Interface 1 but excludes the temporary keys from exit persistence. An
accepted Settings edit removes its key from that exclusion. The test reads
both the live Settings projection and the saved domain after termination;
other preferences still save. When 48K itself is missing, one critical alert
precedes termination without a frame or exit save. These tests intercept
modal responses.

**Internal hooks:** bulk preparation explicitly clears the one-shot flags.
`CoreCommands.h` uses the released engine's command runner for unit tests,
help and version only. It uses core defaults, no preference writer and no
interactive loop. The unit suite specifically tests filesystem ROM fallback
with temporary files and cannot run unchanged under the host ROM provider.
This is a dependency on an upstream internal interface, not a stable host API.
The downstream-only `cocoa_fuse_init()` definition is no longer called by the
wrapper; removing the definition itself belongs to upstream-tree reconciliation.
The isolated suite runs the full `test_core.py` check against that executable,
checks help/version output, and verifies that a breakpoint command exiting
at PC zero still takes the host path. The Cocoa build does not enable the
upstream automation module; its reference checks use the null frontend.

**Host-only cutover:** desktop acceptance in the separately identified host
app covered startup, display and sound, Settings persistence, machine switching,
media and cold launches, RZX, joystick, mouse, reset confirmation and debugger
controls. Quit Fuse now targets the emulator window for confirmation and media
checks even with the debugger focused. Both execution suites invoke the actual
Quit menu item at debugger stops. The obsolete preference-mutating preflight
and early Finder writes to `settings_current` are gone. Worker preflight tests
and the isolated fatal launch now cover the cases previously checked by
`test_startup_rom_preflight.py` and `test_startup_rom_failure.py`.
