# Fuse 1.10.2: Phase 3 closeout and Phase 4 gaps

**Decision:** retain the execution checkpoint. Phase 3 is not fully closed. Fix
terminal machine-selection failure first. Start settings isolation and tests
without switching preparation. Do not replace native startup with the bulk host
entry until diagnostic delivery and ROM/startup policy are proven.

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
`cocoa_fuse_init()` still prepares through `fuse_engine_prepare_legacy()`;
this retains startup policy, not a second CPU dispatcher. Treat the final
preparation switch as a joint Phase 3/4 gate, not a prerequisite for designing
Phase 4. No restart, nonblocking I/O or bounded latency guarantee follows.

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
startup and shutdown still use them until cutover.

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
collects copied messages into a worker-owned `NSMutableArray`. At cutover,
create it before preparation, drain after each outer call (including failure
and shutdown), and order termination after the final main-thread delivery.
The adapter is not used by legacy startup. `python3 fusepb/tests/test_host_diagnostics.py`
tests extracted registration code with simulated initialization and teardown;
it does not establish integrated Cocoa startup parity.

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

- Resolve saved-machine preflight and explicit selection before preparation.
  Map empty ROM paths to their default logical names. `fuse_host_resources`
  must provide `acquire_rom` through shutdown. Resolve bundled versus custom
  bytes, length, `custom` provenance and release ownership. Test missing and
  wrong-sized overrides, optional peripheral failures, standard-ROM autoload,
  embedded snapshot precedence and fallback **before** returning bytes.
  `machine.c` does not retry the filesystem after a provider failure. The
  callback receives a name, not the allowed size list or fallback slot.
- Extract startup actions using `fuse.c:settings_request_startup_actions` as
  the inventory. Clear pointers to NULL, not empty strings. Queue approved
  Finder/media requests, endpoints and test debugger commands separately;
  use explicit operations after READY and preserve ordering. Do not silently
  drop unsupported actions or auto-answer a pending media decision. Coordinate
  with Phase 6 where a response is needed. Preserve internal test entry points
  separately; the bulk path ignores unit-test/help/version flags. This is not
  a new supported product CLI.
- Bulk startup skips `ui_init()`/`ui_end()`; preserve Cocoa's `ui_mouse_present`
  setup and keep display callbacks usable before preparation through teardown.
  Explicitly own save-on-exit before shutdown; the legacy writer is not installed.
  Invalid arguments are rejected before acceptance. An accepted failure consumes
  the attempt; show the error and finish, never prepare a fallback in-process.

**Cutover gate:** run the tagged reference and a production-generated Cocoa
harness, then desktop checks for defaults persistence, reset accept/cancel,
ROM-only edits, missing ROMs, snapshot transitions, startup Open, RZX, mouse,
printer error delivery and quit. Keep the current adapter until those contracts
are covered. No additional development-HEAD merge is required for this analysis.
