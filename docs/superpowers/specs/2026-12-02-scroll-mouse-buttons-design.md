# Scroll: per-mouse button actions

Date: 2026-12-02 · Status: approved 2026-12-02

## Intent

Prasanth pairs several mice with one Mac: a GravaStar X PRO (connected
today), an ABKY M670, a Logi M650 and two MX Master 3s. He wants each
mouse's extra buttons to do things he chooses, and the choice to depend on
which mouse is connected. The Scroll plugin already sits on mouse input
through the PerchScroll companion, so it grows a second feature, "Buttons",
alongside reversing.

## Goals

- A **profile per mouse model**: for each button beyond left and right, an
  action. A mouse with no profile is left completely alone.
- The **active profile follows the connected mouse**. With several mice
  connected, the one connected most recently wins.
- Actions are **Tap's action list** (copy, paste, Mission Control, media
  keys, desktops, keyboard shortcut, open app or URL, run a Shortcut, shell
  command, AppleScript, and the rest), so the two plugins offer the same
  things and run them the same way.
- Setting a button up is done by **pressing it**: Perch shows "Press a
  button on your <mouse>…", the companion reports the button number, and a
  row for it appears.

## Non-goals

- Telling apart two mice connected at the same time on every press
  (approach B or C below; B can be added later without redoing this).
- Remapping **left and right click**. Losing them can leave the user unable
  to click their way back into Settings.
- Hold, double-press, chords, or button-plus-movement gestures.
- Per-app profiles (Tap has app rules; not here, for now).
- Remapping keyboards, trackpads or the scroll wheel itself.

## Anti-goals

- Any lag on ordinary clicks or scrolls. The tap callback stays as it is
  now: read a few fields, decide, return; actions run on the main queue
  while the tap runs on its own thread.
- Fighting Logi Options+ (installed and running on this Mac). Perch must
  never remap a button on a mouse that has no Perch profile, and the panel
  warns when Logi Options+ is running, as it does for Scroll Reverser.
- A mouse that stops working if the companion crashes. Nothing is seized:
  the event tap only rewrites or drops events while the companion is alive,
  and macOS passes events straight through when it is gone.

## Approaches considered

- **A. Profile follows the connected mouse (chosen).** IOHIDManager in the
  companion lists connected mice and reports connects and disconnects;
  the existing CGEvent tap also takes `otherMouseDown`/`otherMouseUp` and
  swaps a mapped press for its action. No new permission. Limit: with two
  mice connected, the most recently connected one's profile applies to both.
- **B. Profile follows the mouse last moved.** As A, plus opening each
  mouse through IOHIDManager to see its input. Needs Input Monitoring, and a
  press just after switching hands can be attributed to the other mouse.
- **C. Seize each mouse.** Exact attribution, but heavy, conflicts with
  Logi Options+, and a crashed companion leaves the mouse dead.

Prasanth picked A.

## Design

### Shared actions: a new `PerchActions` package

`ActionType`, `KeyChord`, `GestureSlot`'s action and parameter fields, and
`PerchTap/ActionExecutor.swift` move out of Tap into a new package,
`PerchActions` (library `PerchActions`), used by TapKit, ScrollKit, PerchTap
and PerchScroll. Raw values of `ActionType` must not change; they are in
users' saved Tap gesture maps. Tap's executor dependencies on its sound
(`.soundFX`) and HUD stay in Tap: the shared executor takes a closure for
"play the sound" and Scroll hides `.soundFX` from its picker.

PerchScroll gains the `com.apple.security.automation.apple-events`
entitlement (AppleScript actions; Spin's note says Release builds need it
declared) and an `NSAppleEventsUsageDescription`.

### Identifying a mouse

`MouseModel` (ScrollKit): `vendorID`, `productID`, `name` (HID `Product`).
Identity is vendor + product, so both MX Master 3s share a profile, which
is what you want for two of the same mouse. Devices matched: Generic
Desktop / Mouse (usage page 1, usage 2), excluding Apple's built-in and
Magic trackpads (they report as pointers but are not what this feature is
about). A Magic Mouse is allowed.

All five mice connect over Bluetooth today, where each reports its own
vendor, product and name. A USB cable reports the same identity, so a
profile carries over. A USB receiver (Logi Bolt, Unifying, a 2.4 GHz
dongle) reports only itself: it appears in the list as its own "mouse" and
can have its own profile, shared by every mouse on that receiver. No
special handling beyond that.

Risk to check first while building: some gaming mice send keystrokes, not
button events, from their side buttons. If the GravaStar X PRO does, its
side buttons never reach `otherMouseDown` and can't be learned; the build
reports this rather than working around it.

### Settings (in `scroll.json`, extending `ScrollSettings`)

```swift
public var buttonsOn: Bool                  // Buttons' own switch, independent of isOn
public var profiles: [MouseProfile]         // one per mouse model set up

public struct MouseProfile: Codable, Equatable, Identifiable {
    public var model: MouseModel
    public var bindings: [ButtonBinding]    // empty = profile exists but does nothing
}
public struct ButtonBinding: Codable, Equatable, Identifiable {
    public var button: Int                  // CGEvent button number, 2 and up
    public var action: ActionType
    public var parameter: String
}
```

Decoded with defaults for missing keys, like the existing fields, so an
older `scroll.json` still reads. `isReversing` stays; a new `needsTap`
covers "reversing, or buttons on with at least one binding for a connected
model", and the companion installs the tap on `needsTap`.

### Companion (PerchScroll)

- `MouseWatcher`: IOHIDManager matching mice, device-matched and
  device-removed callbacks on the main run loop. Keeps the list of connected
  models in connect order. No device is opened, so no Input Monitoring.
- `ScrollTap`'s mask adds `otherMouseDown` and `otherMouseUp`. For a press:
  look up the active profile (most recently connected model with a profile)
  and the button number. Bound: drop the down event, remember the button as
  "swallowed", queue the action on the main queue; drop the matching up.
  Unbound: pass through. `otherMouseDragged` for a swallowed button is also
  dropped. Lookup is a dictionary from button number, built when settings or
  connected mice change, so the callback does no allocation.
- **Where actions run (my call, revised while planning)**: the event tap
  moves off the main run loop onto its own thread; actions stay on the main
  queue, as in Tap. The executor blocks (synchronous AppleScript to System
  Events, short sleeps, a first-time Automation prompt) and NSAppleScript is
  only safe on the main thread, so the tap is what moves: a slow action can
  then never stall clicks or scrolls or get the tap disabled. The tap
  thread reads settings and the button lookup from an immutable snapshot
  swapped under a lock.
- **Connect order at launch (my call)**: mice already connected when the
  companion starts are ordered as IOHIDManager lists them. Two set-up mice
  connected at launch is rare for this user; the order is not persisted. The
  next connect or disconnect re-orders as usual.
- **Learning**: a `learnButton` command makes the next `otherMouseDown`
  (any mouse, button ≥ 2) be swallowed and reported in status instead of
  acted on, then learning ends. Times out after 15 s.
- Status gains `connectedMice: [MouseModel]`, `activeModel: MouseModel?`,
  `learnedButton: Int?` (with a counter so the same button learned twice is
  seen as new), and `logiOptionsRunning: Bool`.

### Perch (ScrollPlugin)

- **Settings page**: a new "Buttons" section under the reversing ones.
  Master toggle. A list of mice: every connected mouse, plus every model with
  a profile (shown "not connected"). Selecting one shows its bindings, one
  row per button, named from the CGEvent button number (0-based; 0 and 1
  are left and right and never offered): 2 "Middle", 3 "Back", 4 "Forward",
  5 and up "Button 6", "Button 7" and so on, each with Tap's action picker and parameter field
  (reusing Tap's picker view, moved into PerchActions' UI half or copied if
  SwiftUI views can't be shared cleanly — builder's call). "Add button"
  starts learning; "Remove" deletes a row. A Logi Options+ warning appears
  when it is running: "Logi Options+ is also remapping buttons on Logitech
  mice. For a Logitech mouse, unassign the button in Logi Options+ or leave
  it unbound here."
- **Relation to reversing (my call)**: Buttons is independent of
  reversing. "Reverse scrolling" off does not pause buttons, and Buttons
  does not require the reversing setup. The companion runs when
  `wantsCompanion` = (reversing set up and on) or (buttons on with at least
  one binding). Accessibility is still requested through the same setup
  card when Buttons needs it first. The panel status and the filled menu bar
  icon count as active when either feature is active.
- **Panel**: one line under the reversing status, "Buttons: <active mouse
  name>" or "Buttons: no set-up mouse connected", plus a link to Settings.
- Defaults: `buttonsOn` false until the first binding is added, then true.
  No profiles. Nothing changes for current users on upgrade.

### Permissions (my call, after the builder check)

Accessibility, already granted to PerchScroll, covers dropping mouse
events. Running actions needs what Tap's executor needs, so
`PerchTap/Permissions.swift` moves into PerchActions with the executor:
Post Event access (macOS drops Command-chords without it even when
Accessibility looks granted) and Automation of System Events (the executor
sends key chords through System Events first, CGEvent second). PerchScroll
gains the same Info.plist usage strings as PerchTap. `ScrollStatus` reports
both; the Buttons section shows them beside Accessibility with "Allow…"
buttons that send request commands, as Tap's panel does. They are asked for
when the first binding is added, not at plugin setup, so reversing-only
users never see them.

## Testing

- ScrollKit unit tests: settings decoding (old file, new file), `needsTap`,
  active-profile choice from a connect order, binding lookup.
- PerchActions: Tap's existing action tests move with the code; Tap's
  suite must still pass unchanged.
- Manual on this Mac: the GravaStar X PRO's buttons 3–5 mapped to Mission
  Control, Desktop ←/→ (middle, back, forward); disconnect it and confirm the buttons do their
  default again on another mouse; Logi Options+ warning appears.

## Left to the builder

- Exact UI layout of the Buttons section within the existing Form style.
- Whether the picker view moves into a shared UI target or is duplicated.
- The learning timeout's exact value and its on-screen countdown, if any.
