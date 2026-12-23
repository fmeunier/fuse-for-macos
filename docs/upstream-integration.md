# Release-first upstream integration

## Current maintenance policy

Fuse 1.10.2 is an unmodified squashed subtree at `fusepb/deps/fuse`,
imported from `babca4bd541aba6015783ea5c0bda5c0e2345d9b`. Follow the
[README](../README) to import a tagged release and compare tree IDs.
Keep Cocoa sources, generators and policy outside the subtree. Run the
native tests and isolated host reference from a clean ordinary clone.
The former submodule and branch instructions below document the initial
migration only; do not repeat them for future releases.

## Original decision and scope

The end state is an **unmodified, vendored Fuse release**, as with libspectrum.
The Mac wrapper owns Cocoa code, build integration, generated configuration
and native policy outside the vendor tree. Do not maintain a parallel Mac
startup path or require patches to each new release. Take generic changes
through upstream releases. A clean submodule checkout alone is not evidence
of this goal: build and test the app against a fresh export of the pinned
tag without overlaying downstream files or rewriting upstream sources.

Release a validated upstream baseline near current HEAD using the normal Fuse
release process. Integrate that **tagged release**, with matching libspectrum,
into Fuse for macOS using approximately the current hosting model. Establish an
independently releasable compatibility checkpoint before undertaking elective
host API migration. Feed generic integration findings into a later upstream
release and consume those fixes through its tag.

The approximately monthly upstream release cadence makes this preferable to
holding the upcoming release for a complete Cocoa migration or continually
merging development HEAD into the Mac port. Correctness failures discovered
before tagging still block release when warranted; this is not permission to
ship known data-loss bugs or broken release artifacts.

This document describes procedure and acceptance gates, not implementation
status. Beads epic `fuse-for-macos-arm64-i3fl` owns progress and dependencies.
Neither this plan nor its issues authorize creating tags, merging branches or
publishing releases without the corresponding implementation/release work.

### Investigation baseline

The initial source review compared:

- macOS wrapper: `b7dca0c`.
- macOS `fuse` submodule: `a7ef783fac989052030f7292619868755aa1aed2`.
- Upstream Fuse: `c90acba4d9fb5773219db606cb1ac1d7885aa8a0`, in
  `/Users/fred/Documents/Code/HomeGrown/fuse-emulator-trunk/fuse`.

These are investigation identities, **not selected release inputs**. Record the
actual release tags and full commit IDs when executing the plan. Do not assume a
future version number or claim that Cocoa has already validated upstream HEAD.
The upstream working tree also has local changes; release only reviewed,
committed inputs, not whatever happens to be present in that directory.

## Invariants throughout the work

- All mutable core work has one owner thread. AppKit and Metal work stays on the
  main thread. Commands carry owned values; UI observations are copied on the
  owner thread rather than read from live core globals.
- Keep `EmulationSessionController` as the app-facing facade and `Emulator` as
  the worker/bridge. Preserve native menus, panels, bindings and Finder behaviour.
- Retain audio-paced execution, silent elapsed-time execution, fastload wall-time
  policy and independent Metal presentation unless a separate change justifies
  replacing them. Display refresh is not the emulation clock.
- Do not combine old and new frame-dispatch algorithms. Replace the complete
  CPU/event/frame/RZX/interrupt companion group when adopting execution changes.
- Keep sources, generated settings/options/Z80 files, configuration and dependency
  headers coherent. A shared version string does not prove matching capabilities.
- Host turns may still block on audio or I/O. The reviewed source interface does
  not promise cooperative execution, cross-thread cancellation, session restart,
  multiple simultaneous machines or a stable binary ABI.
- Native UI redesign, NSConnection replacement, a new renderer and a mandatory
  switch to archive linking are outside this integration's prerequisites.

## Historical release and branch model

Call the upcoming upstream release **N** and a later feedback release **N+1**;
these labels express order, not actual version numbers or mandatory dates.

Use separate integration branches/worktrees for the macOS wrapper and its Fuse
submodule. Start from the existing downstream branch, merge the full upstream
release history once, and retain downstream customisations deliberately. Do not
cherry-pick the extraction's individual development commits as an alternative to
merging the release.

Update the staged libspectrum subtree using the repository's established import
procedure. Do not copy generated headers from the upstream developer build into
Xcode. Preserve unrelated changes and untracked files in all existing worktrees.

At each accepted checkpoint:

1. Commit and push submodule changes to the downstream Fuse remote first.
2. Commit and push wrapper changes and the corresponding submodule pointer.
3. Record the exact input revisions, verification evidence and retained patches
   in the integration issues.

A compatibility-only Mac release may ship before any elective API migration.
Later groups can use release N where its APIs suffice; they do not all have to
wait for N+1. If a group needs an upstream change, park that group and consume the
fix at a later tagged sync. Do not upgrade the whole project to HEAD to unblock
an optional migration.

## Phase 0 — Validate and tag the upstream baseline

**Tracking:** `fuse-for-macos-arm64-i3fl.2` (downstream coordination; actual upstream
release work belongs in the upstream tracker).

1. Select a reviewed committed revision near current HEAD. Freeze extraction/API
   redesign for the release candidate; allow release-blocking fixes.
2. Identify the required libspectrum revision and release artifact. The current
   staged Mac dependency lacks the regular-file filesystem API required by the
   reviewed Fuse HEAD, even though its version is also 1.8.0. Verify the actual
   headers and link capability. Do not rely on the version number alone.
3. Run the normal upstream release matrix and relevant lifecycle, input, media,
   debugger and audio checks. Exercise host source and archive consumers, and
   build/test from the release archive, not only the developer checkout.
4. Document what actually ships: preparation/execution interfaces, settings and
   debugger header/configuration requirements, required dependencies, legacy
   compatibility and remaining blocking/lifecycle limits. Do not advertise
   capabilities solely because an architectural design document proposes them.
5. Release the required libspectrum artifact before or alongside Fuse N, then
   publish Fuse N through the normal upstream process. Record tags and full SHAs.

**Gate:** reproducible released inputs and passing release gates. Full Cocoa host
API adoption is not an upstream release condition. If a compatible dependency
artifact is not available, resolve that before selecting the Mac integration
baseline rather than silently substituting an arbitrary development dependency.

## Phase 1 — Pin inputs and capture the current Mac baseline

**Tracking:** `fuse-for-macos-arm64-i3fl.3`.

1. Create clean wrapper and submodule integration worktrees/branches. Record old
   and target Fuse/libspectrum identities, Xcode configuration, generators and
   relevant dependency/toolchain versions.
2. Inventory the downstream delta against its last upstream baseline. Classify
   each retained change as native platform functionality, a replaceable hosting
   workaround, independent emulator divergence, or obsolete/generated output.
3. Capture current behaviour before replacing dependencies. Include 48K, 128K,
   +3, NTSC and Timex; normal sound, silence and fastload; input/focus; preferences
   and ROMs; snapshots, tape/disks, RZX, debugger and shutdown.
4. Record existing failures separately. Preserve reproductions and available
   state/audio/recording evidence without committing private ROMs or media.

**Gate:** a reproducible old baseline and a reviewed patch inventory. No elective
API migration has started.

## Phase 2 — Build the compatibility integration (first delivery milestone)

**Tracking:** `fuse-for-macos-arm64-i3fl.4`.

1. Merge Fuse N and import the matching released libspectrum. Resolve by intended
   behaviour rather than choosing whole conflicted files from either side.
2. Retain the existing Cocoa hosting model, preferences behaviour and controller
   interfaces. Where old lifecycle exports or build assumptions no longer fit,
   add the minimum coherent compatibility plumbing. Keeping the integration
   model does not mean every historical patch can remain byte-for-byte unchanged.
3. Reconcile settings generators and their lifecycle signatures sufficiently for
   the new core. Preserve native keys, empty-ROM-path handling and bindings. This
   required adaptation is not yet the full settings migration in phase 4.
4. Audit Xcode source membership and configuration: new core/configuration/host/
   filesystem and disk/IDE sources, extracted UI/widget hooks, duplicate symbols,
   entry-point ownership and internal-test capability. Keep `fuse-main.c` from
   conflicting with the native app entry point.
5. Preserve CoreAudio subframe delivery explicitly: upstream now gates it with
   `SOUND_SUBFRAME_OUTPUT`, absent from the reviewed `fusepb/config.h`. Audit other
   new feature definitions instead of assuming Autoconf and Xcode agree.
6. Regenerate derived sources with the matching inputs. Keep one selected
   implementation of every settings, display, sound and execution component.
7. Run the verification matrix below and fix regressions. Do not use this phase
   to replace NSConnection, redesign preferences/debugger, or modernize rendering.
8. Commit/push the coherent compatibility checkpoint and decide independently
   whether it should become a Mac release.

**Gate:** approximately the same Mac app on the new released emulator/dependency,
with required integration changes verified and retained divergence recorded.
This milestone must be usable without phases 3–7. "Small changes" is a goal, not
a guarantee about conflict resolution effort. Never preserve an incompatible
frame algorithm just to avoid a larger necessary compatibility change.

## Phase 3 — Adopt upstream lifecycle and worker execution

**Tracking:** `fuse-for-macos-arm64-i3fl.5`.

See the [Fuse 1.10.2 closeout and Phase 4 gap analysis](fuse-1.10.2-host-review.md)
for checkpoint evidence, remaining gates and the preparation handoff.

1. Define the bridge's mappings for preparation, run results, shutdown and errors.
   Preserve command-line/startup semantics until their host replacements exist.
2. Adopt `fuse_run_frame()` / `fuse_run_tstates()` and the corresponding lifecycle
   as a complete group. Remove superseded private frame helpers, flags and
   exports only after all their consumers move.
3. Preserve the worker run loop and current audio/silent/fastload scheduling.
   Handle paused, debugger-stopped, pending-decision, interrupted and exiting
   outcomes without spinning or losing the ability to service commands.
4. Give native joystick polling/event collection an explicit owner: host turns
   omit legacy frame-end UI pumping and joystick polling.
5. Aggregate Cocoa's nested pause reasons into the host's idempotent pause state.
   Releasing one reason must not release another owner's pause. Withholding turns
   is not equivalent to Pause, which has audio and competition-RZX effects.
6. Compare same-revision state, frame/event chronology, audio and RZX behaviour,
   including partial-frame budgets, resets and model/timing changes.

**Gate:** no mixed execution algorithm; native pacing, input, pause and shutdown
remain correct. No claim of bounded wall-clock latency or restart support.

## Phase 4 — Separate native settings and ROM-resource policy

**Tracking:** `fuse-for-macos-arm64-i3fl.6`.

1. Keep upstream core defaults/layout/copy/application separate from native
   persistence and presentation settings. Preserve existing `NSUserDefaults`
   keys and bindings through an explicit bridge.
2. Prepare using the release's supported settings interface. Map command-line
   precedence explicitly, remove forbidden startup fields from the preparation
   record, and attach approved startup media/endpoints in the correct order.
3. Apply runtime batches on the worker. A reset-required result must lead to user
   authorization before resubmission; cancellation leaves the proposed batch
   unapplied. Applying core settings does not itself persist preferences.
4. Supply ROM bytes with explicit custom provenance. Preserve standard-ROM
   autoload behaviour, configured paths, embedded snapshot ROM semantics and
   the distinction between saved-machine fallback and explicit selection.
5. Perform saved-machine preflight before accepted preparation. Preparation
   failure consumes the attempt; do not try to recover by preparing a second
   machine in the same process. Report unrecoverable failures and shut down.
6. Verify diagnostic delivery for the chosen preparation entry: host sessions
   bypass the legacy UI error handler. Copy diagnostics for main-thread display
   without blocking or reentering Fuse. If bulk preparation lacks a required
   notification hook in N, retain a narrow bridge or defer adoption pending an
   upstream fix rather than silently losing native error reporting.
7. Retire only the core-setting duplication made unnecessary by this mapping;
   retain native-only settings and any required native generator support.

**Gate:** defaults/persistence, CLI precedence, reset accept/cancel, ROM-only edits,
missing-ROM startup and snapshot/machine transitions preserve their semantics.
The main thread does not mutate the running settings record.

## Phase 5 — Migrate commands, input and owned observations

**Tracking:** `fuse-for-macos-arm64-i3fl.7`.

1. Move routine machine, media, memory, peripheral, capture and recording commands
   behind `Emulator`, in small feature groups using the APIs actually shipped.
   Defer commands that can return unresolved media decisions until their broker
   is implemented in phase 6; never auto-discard or treat a pending question as
   success merely to complete a command conversion.
2. Copy observations on the worker and publish owned Cocoa values. Replace live
   global access in menu validation, tape/rollback views and memory/trainer tools
   as coverage becomes available. Keep debugger-specific conversion in phase 7.
3. Use normalized host input while preserving native shortcut policy, keyboard
   translation, composite keys, source aggregation, mouse capture and focus loss.
   Test characterless Recreated Spectrum packets explicitly.
4. Audit feature parity before deleting private access. The reviewed tape browser
   observations do not include Cocoa's archive-information panel. Isolate and
   document uncovered internals instead of dropping functionality.
5. Remove each obsolete export or workaround only after its final consumer moves.

**Gate:** adopted commands run on the owner thread, copied data remains valid
across core changes, and native workflows retain their features. Remaining
private dependencies have a named purpose and follow-up owner.

## Phase 6 — Migrate resumable native media decisions

**Tracking:** `fuse-for-macos-arm64-i3fl.8`.

1. Convert modified-tape eject first: worker operation, returned decision ID,
   native main-thread question/save panel, then worker-delivered answer.
2. Verify that pattern before extending it to tape replacement, general Open,
   floppies, Microdrives, IDE/MMC and sequential Quit decisions.
3. Treat IDs as single-use and handle stale/cancelled replies, failed saves,
   replacement while pending and termination during outstanding interaction.
   A failed operation may have partial effects; query resulting state rather
   than assuming rollback or blindly retrying.
4. Preserve Save/Discard/Cancel policy and AppKit's termination acknowledgement.
   Unconditional core shutdown is not permission to discard modified media.
5. Remove synchronous callback/reply-mode support only when its last consumer
   has migrated; unrelated NSConnection methods can stay.

**Gate:** migrated workflows do not suspend a core stack waiting for UI or reenter
Fuse from callbacks. Cancellation and failures preserve the appropriate media,
execution stays parked when required, and close/quit remains responsive and safe.

## Phase 7 — Migrate debugger interaction independently

**Tracking:** `fuse-for-macos-arm64-i3fl.9`; can proceed independently of phase 6
after phase 5, with shared bridge changes coordinated.

1. Replace blocking activation with explicit debugger-stop outcomes while keeping
   the worker available for inspect, command, step, continue and quit requests.
2. Copy registers, breakpoint/map/event views and memory on the worker. Convert
   commands and edits as well as reads; merely copying the display is not enough.
3. Preserve current debugger UI behaviour. Do not bundle a nonmodal redesign or
   transport replacement into this boundary migration.
4. Test execute/read/write stops, step across budget boundaries, continue,
   breakpoint changes, reset interactions and quit while stopped.
5. Retire synchronous debugger glue and private exports after demonstrated parity.

**Gate:** debugger controllers no longer access migrated mutable internals from
AppKit, and the conversion is separately reversible from media decisions.

## Feedback cycle — Learn here, improve the next upstream release

**Tracking:** `fuse-for-macos-arm64-i3fl.10`; starts at the compatibility checkpoint
and continues during subsequent adoption.

1. Classify each finding as upstream correctness, a generic host-contract gap, or
   Mac-specific policy/glue. Link the actual upstream issue from its downstream
   integration issue; avoid using this document as a second task tracker.
2. Supply a minimal reproduction and an upstream regression test where possible.
   Same-revision legacy/host comparison is more diagnostic than comparing every
   output byte against a previous release with different emulation behaviour.
3. Make generic improvements upstream for N+1 (or the next appropriate release).
   Preserve shipped source signatures through additive APIs/wrappers where
   possible; new Cocoa adoption must not require silently changed N semantics.
4. Keep optional adoption on the last verified checkpoint until its required API
   ships. If a correctness fix must be carried locally sooner, record its patch,
   upstream issue and removal condition explicitly. Do not move an existing tag.
5. At the next tagged sync, merge the intervening release once, rerun the relevant
   gates and retire matching carry patches. Do not repeat completed migrations.
6. Reconcile the adoption ledger: exact revisions, adopted groups, removed patches,
   intentional native customisations, private dependencies and remaining limits.

## Verification and rollback

For every code-changing checkpoint, run the narrow relevant tests during work,
then the full Mac build and regression gates before acceptance:

```sh
make -C fusepb
make fuse
make test
```

Run applicable upstream checks in a separate configured build with the required
null/automation settings, not by reconfiguring a dirty Mac worktree. Relevant
examples at the investigated upstream revision include `check-null-host`,
`check-host-prepare`, `check-host-operations`, `check-legacy-lifecycle`,
`check-startup-unwind`, `check-sound-scheduler`, `check-sound-engine-equivalence`
and `check-coreaudio`. Verify actual target availability and configuration at
release N. Use Lua scenarios as optional developer regression tools, not a new
mandatory Mac runtime dependency.

Native acceptance covers:

- Apple Silicon and the supported Intel build; distinguish compilation from
  runtime/manual acceptance.
- Audio/silent/fastload transitions, nested pause and commands while stopped.
- 48K/128K/+3/NTSC/Timex timing and machine/display changes.
- Keyboard shortcuts, composite input, Recreated keyboard and focus release-all.
- Preferences persistence, empty/missing ROM paths and explicit startup choices.
- Media Save/Discard/Cancel, failed writes, replacement, RZX and snapshot changes.
- Debugger break/step/continue and debugger-initiated quit.
- Finder Open/drag-and-drop, native panels, close/termination acknowledgement.
- Framebuffer replacement, resize and GPU/resource lifetime through shutdown.

Record commands, results, known failures and manual evidence in the phase issue.
Do not attribute intentional cross-release emulation fixes (for example +2A/+3
floating-bus changes) to the hosting extraction without investigation.

Keep feature groups in reviewable commits and preserve the compatibility
checkpoint. Reject a group that fails its gate; revert the whole coherent group
instead of keeping mixed implementations. A failure in elective adoption does
not invalidate a verified compatibility-only release. Source compilation in
Xcode remains acceptable throughout; a separate static core target or relocation
of Cocoa adapters can be considered later for a concrete maintenance benefit.
