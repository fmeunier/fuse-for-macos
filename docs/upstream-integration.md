# Maintaining Fuse for macOS against upstream releases

Use released tags, not development branches. Keep both squashed subtrees
identical to upstream. A normal clone must build without fetching tags,
initialising submodules or installing a sibling source checkout.

## Updating a dependency

| Dependency | GitHub mirror | Subtree | Current tag |
|---|---|---|---|
| Fuse | `fuse-emulator/fuse` | `fusepb/deps/fuse` | `fuse-1.10.2` |
| libspectrum | `fuse-emulator/libspectrum` | `fusepb/deps/libspectrum` | `libspectrum-1.9.0` |

1. Check the Fuse release's library requirements. If both need updating,
   update and verify libspectrum first. Start from a clean integration branch.
2. Follow the [README](../README) for remote setup and subtree commands.
   Verify the selected tag and record its peeled commit as the upstream
   source. Keep the squash and its `git-subtree-split` provenance separate
   from wrapper changes. Do not resolve an incompatibility by patching the
   imported files.
3. Compare the imported tree with the tag, including executable bits. For
   example, after fetching the corresponding tag, run from the repository
   root with the appropriate dependency and release:

   ```sh
   dep=fuse
   tag=fuse-1.10.2
   git rev-parse "$tag^{commit}"
   test "$(git rev-parse "HEAD:fusepb/deps/$dep")" = "$(git rev-parse "$tag^{tree}")"
   git status --short --untracked-files=all -- "fusepb/deps/$dep"
   ```

4. For libspectrum, review the wrapper generator, compatibility header and
   Xcode input list as described in the README. The build uses the staged
   configured header. For Fuse, review source membership, host API contracts,
   ROMs, generator inputs and the compatibility checks below.
5. Update the version table and test expectations only after explaining the
   differences. `test_host_reference.py` pins release contents and modes;
   `test_settings_release.py` checks generators, launch options and ROM
   mappings. Keep `settings-f280626b.json` as an independent baseline for
   existing Mac preferences, not output regenerated from the code under test.

## Build and ownership boundaries

Run `make fuse` from the repository root. Xcode supplies the configuration's
`$(DERIVED_FILE_DIR)/generated/` to `fusepb/Makefile` for Settings, Options,
Z80 and debugger parser sources. Change the wrapper rules and Xcode inputs
and outputs together. Never generate inside a subtree. Tests may supply an
isolated `CORE_GEN_DIR`; upstream Autotools checks run on disposable copies.

- **Engine:** `Emulator` owns preparation, execution, commands and shutdown on
  one worker. Pause is not permission for another thread to read live state.
  Keep nested Cocoa pauses distinct from independent core pauses and debugger
  stops. Retry unaccepted busy work in order, never after terminal failure.
- **Presentation:** AppKit and Metal stay on main. Publish owned copies and
  validate generations before acting on selections. Never synchronously call
  the worker from a callback for which the worker is waiting.
- **Settings and startup:** keep native defaults and drafts separate from
  core records. Persist accepted values, not failed edits or temporary ROM
  fallbacks. Capture Finder paths in order and add successful opens to Recents.
- **Media and Quit:** return from the host operation before showing a panel.
  Park execution and validate the request ID and question on reply. A reply
  can produce another question. Cancelling Quit discards provisional settings,
  not earlier completed saves or ejections.

### Input

AppKit owns shortcuts, focus, pointer capture and cursor visibility. Send
scalar events, not `NSEvent` objects, to the worker. Pair key releases by
physical identity even if modifiers change. Preserve characterless Recreated
packets. Let Fuse translate ordinary keys and keyboard joystick mappings once.

`CocoaJoystick.c` maps physical devices to logical slots. Combine inputs that
share a matrix key or joystick bit so releasing one source does not cancel
another. Release old mappings before replacing them. Losing focus discards
queued input, releases held controls and stops polling until focus returns.
Command shortcuts and ending pointer capture must not clear unrelated inputs.

## Compatibility checks for the next Fuse tag

Retire an adapter only when the released replacement covers its behaviour
and the corresponding regression tests pass without it.

| Wrapper responsibility | What to verify before changing it |
|---|---|
| Diagnostics (`cocoaerror.m`) | Replace the `ui.c`-only `ENABLE_AUTOMATION` hook when bulk preparation delivers diagnostics through failure and cleanup. Do not enable the full automation subsystem. |
| Machine catalogue and pacing | Check copied metadata and timing after startup, explicit changes and snapshot loads. Preserve PAL/NTSC transitions in audio and silent modes before removing the timer reset hook. |
| Media menus and tape browser | Treat menu callbacks as invalidation, not authoritative paths or flags. Prefer typed change notifications and copied archive metadata when available. |
| RZX and debugger | Check replay state, bookmark identity, external snapshot decisions, stopped-state refresh and physical watchpoints. Do not infer permission to use current state from a missing snapshot. |
| Microdrives | Remove the per-slot fallback only when first Save As retains the filename for Save, replacement, eject and Quit without leaking it to a new cartridge. |
| Keyboard | Preserve Mac keycode zero (A) separately from the release table terminator. Check Symbol Shift punctuation and keyboard joystick precedence before removing fallback mappings. |
| Internal commands (`CoreCommands.h`) | Recheck help, version and unit tests on every tag. The legacy runner is not an interactive startup path. |

Report generic gaps upstream with a minimal reproduction and expected host
behaviour. Adopt fixes through a later release tag. Keep native policy and
workarounds in the wrapper until then.

## Verification and release acceptance

Build a fresh clone without upstream tags or cached products. Verify that
both subtrees stay clean and that a direct Development scheme build works
without a prior generation step. Run from the wrapper root:

```sh
make fuse
codesign --verify --deep --strict fusepb/build/Deployment/Fuse.app
make test
make test-core
make test-host-reference
make test-disk-save
make test-worker-lifecycle
make test-host-rom
make test-worker-execution
make test-host-execution
```

Use the local signing configuration for native execution; signature checks
alone do not prove Sparkle loads. Desktop tests require an unlocked session
and audio output. Isolate native preference tests with verified unique bundle
IDs, not just a temporary home. `make test-fullscreen` changes desktop Spaces;
run it explicitly when testing presentation changes.

Check visible launch and ROM fallback, input and focus, playback and pause,
media prompts, debugger controls, Quit and relaunch on Apple Silicon. Record
optional Intel builds separately from native Intel execution. Compare Help
and release notes with the last shipped Mac version. Integration acceptance
is separate from signing for distribution, notarization and
[Sparkle publication](sparkle.md).
