# Cocoa input audit — Fuse 1.10.2

Phase 5, `i3fl.7.3`, checkpoint 1. This is a migration design, not an
implementation or a hardware test. `fuse-host-input.h`, `fuse-operations.c`
and `input.c` match the release tag at submodule `f280626b`. `keyboard.c`,
`peripherals/joystick.c` and the Cocoa backend do not. A working host call
against this checkout is not evidence of a pristine vendor build.

## Keyboard first

`DisplayHostView` handles full-screen Escape. `EmulationSessionController`
already drops repeats and copies the keycode, first character ignoring
modifiers (zero if absent), event kind and modifier flags on main. Retain
that boundary. `Emulator` decodes Recreated physical packets before normal
keycode and Unicode fallback. Keep the zero-character path for Recreated,
including its press-encoded releases. Mac keycode zero is A, not the end of
the physical mapping (`0xff`); the other two tables use zero terminators.

Replace `input_event()` in `fusepb/keystate.c` and `Emulator` modifier
handling with `fuse_host_keyboard_event(input_key, pressed)`. Do not send
`INPUT_KEY_NONE`, native codes or `input_event_type` as keys. The host
already applies keyboard joystick mappings, shifted arrows and Recreated
decoding. Do not inject these a second time. Use
`fuse_host_spectrum_key_event()` for explicit Caps/Symbol matrix overrides,
not for normal typing. Retain the special-key state machine initially;
characterize transitions, especially special-to-normal, before changing it.

The host deliberately bypasses `input.c` UI routing. Before cutover, handle
windowed Escape while captured explicitly and consume the matching release.
Keep Command shortcuts, synthetic `releaseCmdKeys:withCode:` events and
full-screen Escape in native policy. Command suppression is not loss of
focus: it must not silently clear unrelated gamepad or mouse buttons.
Track accepted presses by physical identity so layout/modifier changes and
unmatched shortcut key-ups cannot release another key or upset normal_count.
Do not replay Recreated packet history as held keys.

## Physical joysticks

`Emulator` polls before active turns. `fuse/ui/cocoa/cocoajoystick.c` owns
SDL handles for two one-based device choices, samples configured X/Y axes
(strictly beyond ±16384), emits both directions every poll and caches edges
for up to 15 buttons per device. Settings reopens handles. The host takes
logical slots, **not** SDL device indices, and only four directions plus
one Fire. `input.c:do_joystick` currently resolves each button to Fire,
Menu (Fire on Cocoa) or a Spectrum matrix key.

Build a wrapper-owned sampler and mapping adapter in `fusepb/`, replacing
rather than duplicating the compiled Cocoa poller. Preserve the required
`ui_joystick_init/end/poll` hooks, SDL backend, unavailable-device handling,
axis selection, persisted mappings and keyboard joystick enable switch.
Use `fuse_host_joystick_event()` for directions and logical Fire; translate
matrix targets explicitly via `fuse_host_spectrum_key_event()`. Never cast
native button ordinals to host enums. Do not edit `fuse/`.

The core sets/clears bits, not source counts. Diff sampled state by source,
then combine duplicate destinations before emitting edges. Two slots can
share an output; Cursor/Sinclair and mapped Fire can overlap physical
keyboard keys. Account for those aliases, not just duplicate buttons in one
slot. The keyboard API does not return its resolved targets. Test overlap
against observed matrix/port values; if a combination cannot be represented
safely, isolate and document the gap rather than replaying all input or
assuming slot-local counters solve it. Release old mappings before replacing
them and invalidate sampler caches after a clear or disconnect.

## Mouse, focus and lifecycle

`EmulationSessionController` still forwards `NSEvent` to the worker for
mouse events. Extract scalars on main instead. Preserve truncation and the
existing ±128 clamp per event, positive Y down. Deliver captured motion via
`fuse_host_mouse_motion()` and logical left/right via `fuse_host_mouse_event()`;
Fuse applies the swap preference. Do not send the acquisition click as a
Spectrum button. `ui.c:ui_mouse_button` currently toggles capture on button
**up** when uncaptured or using the middle button, subject to presence,
Kempston enablement and suspension. Middle is not a third host button.

Unify capture transitions now split across `DisplayHostView` full screen,
`FuseController` confirmations, `cocoaui.m` and worker input. Keep cursor
association, hide/unhide and window mouse tracking balanced on main. Share
copied capture state, not live `ui_mouse_grabbed` reads. Release held mouse
buttons when capture ends. Do not synchronously call back to an owner waiting
for a modal response.

Replace keyboard-only resignation cleanup with ordered worker-side
`fuse_host_release_all()` and reset local modifier, special-key and sampler
state. It preserves synthetic typing and mouse position. Gate polling while
unfocused; otherwise the next poll can immediately undo the release. Treat
focus loss, pause, debugger stop and machine reset as distinct events. Reset
and selection do not promise automatic releases. Never defer a lost-focus
clear behind new presses. On BUSY, defer unaccepted work to an outer worker
turn in order; commit local state only on success. Never retry after terminal
shutdown. No new engine calls on AppKit.

## Evidence required before cutover

- Start with `make test-host-reference` (`host-operations-main.c` covers
  core input equivalence and admission). Add isolated native probes for the
  actual Cocoa path; null UI cannot establish shortcut or capture behavior.
- Keyboard: A at code zero, repeat suppression, shifted punctuation and
  arrows, modifier overlap, Command menu actions, both Escape cases, F-keys,
  empty-character Recreated down/up packets, focus loss mid-packet and BUSY.
- Joystick: deterministic two-device samples, exact thresholds, missing or
  disconnected devices, Fire/Menu/key mappings, shared output release in
  both orders, keyboard joystick toggle, reconfiguration while held, silent,
  audio and fastload turns. Confirm real hardware separately.
- Mouse/focus: first click, middle release, swapped buttons, clamped deltas,
  counter wrap, full screen, alerts, nested Settings, debugger, app switching
  and quit while captured. Check no stuck bits, hidden cursor or delayed
  presses, and that synthetic typing survives physical cancellation.
- Recheck the pristine-tag gaps separately: punctuation translation, keymap
  sentinel, `joy_keyboard` gating and joystick reinitialization currently
  depend on downstream code. Do not change the upstream checkout to bridge
  them.
