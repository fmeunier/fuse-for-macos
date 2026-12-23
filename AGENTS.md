# AGENTS.md
This repository builds the macOS Cocoa port of Fuse for Apple Silicon.
Primary areas:
- `fusepb/deps/fuse/`: unmodified upstream emulator release
- `fusepb/`: macOS app wrapper, Xcode project, plugins, and staged deps
Use this file as the main root-level guide.
Keep Mac changes outside the vendor trees. Follow README for release imports.

## Rules Sources
- Main style reference: `fusepb/deps/fuse/hacking/coding_style.txt`

## Repository Layout
- `Makefile`: preferred top-level build entry point
- `fusepb/Fuse.xcodeproj`: app project
- `fusepb/Makefile`: regenerates derived files
- `fusepb/scripts/`: dependency/bootstrap scripts
- `fusepb/deps/fuse/unittests/`: built-in emulator unit tests
- `fusepb/deps/fuse/z80/`: Z80 core and standalone core test
- `fusepb/deps/fuse/hacking/`: coding style and maintainer docs

## Build Commands
Run commands from the repo root unless noted otherwise.

### Main build
```sh
make fuse
```
Preferred command. Xcode runs the generation rules in `fusepb/Makefile` as part of building `Fuse.app`. The build stages dependencies/plugins and re-signs nested bundles.
Output: `fusepb/build/Deployment/Fuse.app`

### Clean
```sh
make clean
```

### Faster local Xcode build
```sh
xcodebuild -project fusepb/Fuse.xcodeproj -scheme Fuse -configuration Development -destination 'platform=macOS' build
```
Use this for a faster dev loop. Prefer `make fuse` for full verification.

### Lint / static analysis
There is no dedicated linter. Use Xcode's analyzer via `make analyze`, or directly:
```sh
xcodebuild -project fusepb/Fuse.xcodeproj -scheme Fuse -configuration Development -destination 'platform=macOS' analyze
```

## Test Commands
### Xcode tests
`Fuse.xcscheme` currently has no XCTest bundles. `xcodebuild test` is not the main automated test path.

### Quick Look plugin unit tests
From the repo root:
```sh
make test
```
This runs the `FuseQuickLookTests` Xcode scheme. Requires a macOS host with Xcode.
Tests live in `fusepb/tests/` and cover `FuseQuickLookImage`, `FuseQuickLookPreview`, and `FuseQuickLookThumbnail`.

### Running a single Quick Look test
Use `make test-only` with a `TEST=ClassName/method_name` argument:
```sh
make test-only TEST=FuseQuickLookImageTests/test_scr_file_produces_bitmap_image
```
Substitute the target class and method name separated by `/`.

### Emulator tests
After `make fuse`, run from the wrapper root:
```sh
make test-core
make test-host-reference
make test-host-rom
```
The reference harness verifies and builds a temporary copy of the release.
Do not configure, generate files or edit tests in the vendor tree.
For standalone Z80 tests see `.github/workflows/intel-build.yml`.

## Formatting
- Use 2-space indentation.
- Do not use tabs for indentation.
- Do not reformat entire files unless the task is explicitly a formatting pass.
- Match surrounding legacy style for small edits.
- Prefer `foo( a, b )` and `foo()` for no-argument C calls.
- Control-flow opening braces stay on the same line.
- Function definition opening braces go on the next line.
- Prefer cuddled `else`: `} else {`.
- In C, avoid `//` comments; use `/* ... */`.

## Imports And Includes
- In C files, include `#include <config.h>` first when applicable.
- Then include system headers, then third-party headers, then local headers.
- In Objective-C files, keep `#import` groups together and keep C `#include`s separate.
- Do not reorder large legacy include blocks unless needed for correctness.
- Prefer the file's local convention over imposing a new ordering style.

## Types And Language Use
- Most core code is C with older, conservative style expectations.
- Even though Xcode uses `gnu99`, prefer changes that fit the existing C89-era style.
- Objective-C code in `fusepb/` uses ARC-enabled targets.
- Use existing typedefs and `libspectrum_*` types where appropriate.
- In Cocoa layers, prefer `BOOL`, `NSInteger`, `NSUInteger`, `NSString *`, and `NSArray *`.
- Avoid introducing Swift, C++, or new tooling layers.

## SwiftUI Design Principles
Apply these when SwiftUI is already in use for a view or pane.

### Clarity over precision
- Prefer simple structure.
- Prefer standard SwiftUI layouts.
- Prefer maintainable code.
- Do not chase pixel-perfect matching.
- Avoid layout hacks.
- Avoid excessive constants.

### Native SwiftUI patterns only
- Prefer `Form`, `Grid`, `VStack`, and `HStack`.
- Avoid `offset`.
- Avoid absolute positioning.
- Avoid spacer hacks used only for alignment.
- Avoid geometry-based layout tricks.
- Avoid `NSViewRepresentable` bridging unless there is a concrete need that SwiftUI cannot handle cleanly.

## Naming
- C variables and functions: `lower_case_with_underscores`
- Macros and enum constants: `UPPER_CASE_WITH_UNDERSCORES`
- Objective-C classes: `UpperCamelCase`
- Objective-C methods: normal Cocoa selector style
- Keep new names descriptive but minimal

## Error Handling
- In core C code, `0` usually means success and non-zero means failure.
- Prefer direct propagation: `if( error ) return error;`
- Use `ui_error()` for user-visible emulator errors.
- Use `fprintf( stderr, ... )` or `NSLog(...)` only where that subsystem already does so.
- Do not add exceptions for normal flow.
- Do not use `abort()` or `fuse_abort()` for recoverable failures.

## Generated Files
Do not hand-edit generated files unless you are intentionally editing generated output.
Examples:
- `$(DERIVED_FILE_DIR)/generated/settings.m`, `settings.h`, `settings_core.inc`, `settings_cocoa.h` from `fusepb/deps/fuse/settings.dat` and the Cocoa generators
- `$(DERIVED_FILE_DIR)/generated/options.m`, `options.h`, `options_cocoa.h` from `fusepb/deps/fuse/ui/options.dat` via `fusepb/options*.pl`
- `$(DERIVED_FILE_DIR)/generated/z80/` from opcode `.dat` files via `fusepb/deps/fuse/z80/z80.pl`
- `$(DERIVED_FILE_DIR)/generated/debugger/` from `fusepb/deps/fuse/debugger/commandl.l` and `commandy.y`
Edit generator inputs, then run `make fuse` or build the Fuse scheme in Xcode. Xcode owns Settings, Options, Z80 and debugger outputs per target and configuration. Automated generation tests pass an explicit temporary `CORE_GEN_DIR`; there is no standalone default.

## macOS-Specific Rules
- The emulator runs on a background thread in `fusepb/models/Emulator.m`.
- AppKit and Metal work must stay on the main thread.
- Use `dispatch_async`, `dispatch_sync`, or `performSelectorOnMainThread:withObject:waitUntilDone:` as already established.
- Box raw C pointers when passing them through Objective-C APIs.

## Warnings And Verification
- Keep warnings clean; the Xcode project enables many warning flags.
- After changing C or Objective-C code, prefer verifying with `make fuse`.
- After changing emulator behavior, also run the relevant upstream test command.
- After changing build scripts or dependency wiring, verify with the narrowest useful command.

## Practical Agent Guidance
- Prefer small, local changes.
- Do not replace existing patterns with modern abstractions without a concrete need.
- Do not touch vendored third-party code under `fusepb/deps/` unless required.
- Verify `HEAD:fusepb/deps/fuse` matches the release tree after each import.

<!-- BEGIN BEADS INTEGRATION v:1 profile:minimal hash:ca08a54f -->
## Beads Issue Tracker

This project uses **bd (beads)** for issue tracking. Run `bd prime` to see full workflow context and commands.

### Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --claim  # Claim work
bd close <id>         # Complete work
```

### Rules

- Use `bd` for ALL task tracking — do NOT use TodoWrite, TaskCreate, or markdown TODO lists
- Run `bd prime` for detailed command reference and session close protocol
- Use `bd remember` for persistent knowledge — do NOT use MEMORY.md files

## Session Completion

**When ending a work session**, you MUST complete ALL steps below. Work is NOT complete until `git push` succeeds.

**MANDATORY WORKFLOW:**

1. **File issues for remaining work** - Create issues for anything that needs follow-up
2. **Run quality gates** (if code changed) - Tests, linters, builds
3. **Update issue status** - Close finished work, update in-progress items
4. **PUSH TO REMOTE** - This is MANDATORY:
   ```bash
   git pull --rebase
   bd dolt push
   git push
   git status  # MUST show "up to date with origin"
   ```
5. **Clean up** - Clear stashes, prune remote branches
6. **Verify** - All changes committed AND pushed
7. **Hand off** - Provide context for next session

**CRITICAL RULES:**
- Work is NOT complete until `git push` succeeds
- NEVER stop before pushing - that leaves work stranded locally
- NEVER say "ready to push when you are" - YOU must push
- If push fails, resolve and retry until it succeeds
<!-- END BEADS INTEGRATION -->
