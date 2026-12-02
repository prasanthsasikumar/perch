# Scroll Mouse Buttons Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let each mouse model have its own actions for buttons 3 and up (middle, back, forward, …), applied automatically while that mouse is connected.

**Architecture:** Tap's action model, executor and permissions move into a new local package `PerchActions` shared by both companions and both plugins. PerchScroll gains an IOHIDManager mouse watcher and handles `otherMouseDown/Up/Dragged` in its event tap, which moves to its own thread. ScrollSettings grows per-model profiles; ScrollStore and the Settings page edit them, with press-to-learn.

**Tech Stack:** Swift 5.9 packages, SwiftUI, AppKit, CoreGraphics event taps, IOKit HID, XcodeGen (`project.yml`), XCTest.

**Spec:** `docs/superpowers/specs/2026-12-02-scroll-mouse-buttons-design.md`

## Global Constraints

- macOS 14.0 deployment target; packages `platforms: [.macOS(.v14)]`.
- `ActionType` raw values never change (they are in users' saved Tap maps). The JSON keys of `TapPermissions` and `TapStatus` never change.
- Left and right buttons (CGEvent button numbers 0 and 1) are never offered or remapped.
- A mouse model with no profile, or with Buttons off, gets every event passed through untouched.
- A `scroll.json` written by Perch 2.9.1 must still decode, with Buttons off and no profiles.
- The tap callback allocates nothing and never waits on the main thread.
- After adding any file, run `xcodegen generate` before `xcodebuild` (new files are otherwise silently absent).
- Host tests: `xcodebuild test -project Perch.xcodeproj -scheme Perch -destination 'platform=macOS,arch=arm64'`. Package tests: `swift test --package-path <package>`.
- No occurrence of the banned old project name anywhere.
- Finish by installing the Release build to `/Applications/Perch.app` (see the always-install note: quit Perch, move the old app to Trash, `ditto`, verify, open).

## Review Focus

1. **A button learned on one mouse while two are connected.** Learning reports the button number only; the binding goes to the mouse selected in Settings, not to whichever is "active". Pinned in Task 5 (`testLearnedButtonGoesToSelectedModel`).
2. **The active mouse disconnects while its button is held down.** The swallowed-button set must clear on disconnect, or the next press of that button on another mouse is eaten. Pinned in Task 3 (`testDisconnectClearsSwallowedButtons`).
3. **Buttons on but reversing never set up (a Buttons-only user).** The companion must start and Accessibility must be asked for. Pinned in Task 5 (`testButtonsAloneStartTheCompanion`).
4. **A binding whose action needs a parameter left empty** (e.g. Keyboard Shortcut with no shortcut). It must do nothing, not crash or type garbage. Pinned in Task 3 (`testEmptyParameterBindingIsIgnored`).
5. **Two set-up mice connected, newer one disconnects.** The older one's profile becomes active again. Pinned in Task 3 (`testActiveFallsBackToEarlierConnected`).

---

### Task 1: Check the GravaStar's side buttons reach the event tap

Spec risk: some gaming mice send keystrokes from side buttons. Settle it before building on it.

**Files:**
- Create (scratchpad, not committed): `<scratchpad>/buttonprobe.swift`

- [ ] **Step 1: Write a listen-only probe**

A Swift script that creates a `.listenOnly` `CGEvent.tapCreate` on `.cgSessionEventTap` for `otherMouseDown` and `keyDown`, prints `button <mouseEventButtonNumber>` or `key <keycode> flags <flags>` for each, and runs the main run loop for 30 s.

- [ ] **Step 2: Run it and have the user press middle, back, forward and any extra buttons on the GravaStar X PRO**

Run: `swift <scratchpad>/buttonprobe.swift` (the terminal may need Input Monitoring; if the tap is nil, say so and ask the user to grant it).
Expected: `button 2`, `button 3`, `button 4` (and higher for extra buttons). If keystrokes appear instead, stop and report to the user: those buttons are out of scope for this design.

No commit.

---

### Task 2: `PerchActions` package, Tap moved onto it

**Files:**
- Create: `PerchActions/Package.swift` — products `PerchActions` (models, Foundation only), `PerchActionRunner` (executor + permissions, AppKit), `PerchActionsUI` (SwiftUI picker).
- Move: `Plugins/TapPlugin/Sources/TapKit/Models/ActionType.swift` → `PerchActions/Sources/PerchActions/ActionType.swift` (with `ActionCategory`)
- Move: `Plugins/TapPlugin/Sources/TapKit/Actions/KeyChord.swift` → `PerchActions/Sources/PerchActions/KeyChord.swift`
- Move from `TapLink.swift`: `PermissionState`, `PermissionKind`, `TapPermissions` → `PerchActions/Sources/PerchActions/ActionPermissions.swift`, renamed `ActionPermissions`
- Move: `PerchTap/ActionExecutor.swift` → `PerchActions/Sources/PerchActionRunner/ActionExecutor.swift`
- Move: `PerchTap/Permissions.swift` → `PerchActions/Sources/PerchActionRunner/Permissions.swift`
- Move: `ActionPicker` out of `Plugins/TapPlugin/Sources/TapPlugin/Views/Widgets.swift` → `PerchActions/Sources/PerchActionsUI/ActionPicker.swift`
- Move tests: `Plugins/TapPlugin/Tests/TapKitTests/KeyChordTests.swift` → `PerchActions/Tests/PerchActionsTests/KeyChordTests.swift`
- Modify: `Plugins/TapPlugin/Package.swift` (TapKit depends on `PerchActions`; TapPlugin on `PerchActionsUI`), `Plugins/TapPlugin/Sources/TapKit/TapKit.swift` (new: `@_exported import PerchActions` and `public typealias TapPermissions = ActionPermissions`), `PerchTap/Companion.swift`, `project.yml` (package `PerchActions: path: PerchActions`; PerchTap depends on product `PerchActionRunner`)

**Interfaces:**
- Produces (module `PerchActions`): `ActionType`, `ActionCategory`, `KeyChord`, `PermissionState`, `PermissionKind`, `ActionPermissions` — unchanged members, all `public`.
- Produces (module `PerchActionRunner`):
  - `public final class Permissions` — same members as today, now `public`.
  - `public final class ActionExecutor { public init(permissions: Permissions, logPrefix: String); public var onBlocked: (() -> Void)?; public func execute(_ action: ActionType, parameter: String, targeting app: NSRunningApplication? = nil) }` — always runs on the main queue (hops if called elsewhere). `.soundFX` and `.none` do nothing here; Tap's companion plays the sound itself before calling `execute`. Logs use `logPrefix` (`"Perch Tap"`, `"Perch Scroll"`).
- Produces (module `PerchActionsUI`): `public struct ActionPicker: View { public init(selection: Binding<ActionType>, excluding: Set<ActionType> = []) }`.

- [ ] **Step 1: Create the package with the moved files; make `PerchActions` tests build**

Run: `swift test --package-path PerchActions`
Expected: PASS (KeyChordTests).

- [ ] **Step 2: Point TapKit, TapPlugin and PerchTap at it**

`GestureSlot` keeps its fields; Tap's companion calls `executor.execute(slot.actionType, parameter: slot.parameter, targeting:)` after playing the sound when `slot.actionType == .soundFX`. `TapLinkTests` must still decode old status JSON (the typealias keeps the type name).

- [ ] **Step 3: Run Tap's suites and the host build**

Run: `swift test --package-path Plugins/TapPlugin && xcodegen generate && xcodebuild -project Perch.xcodeproj -scheme Perch -configuration Debug build`
Expected: all TapKitTests and TapPluginTests PASS; BUILD SUCCEEDED.

- [ ] **Step 4: Commit**

```bash
git add PerchActions Plugins/TapPlugin PerchTap project.yml
git commit -m "refactor: move Tap's actions into a shared PerchActions package"
```

---

### Task 3: ScrollKit model — mice, profiles, bindings, button resolution

**Files:**
- Create: `Plugins/ScrollPlugin/Sources/ScrollKit/MouseButtons.swift`
- Modify: `Plugins/ScrollPlugin/Sources/ScrollKit/ScrollSettings.swift`, `Plugins/ScrollPlugin/Sources/ScrollKit/ScrollLink.swift`, `Plugins/ScrollPlugin/Package.swift` (ScrollKit depends on `PerchActions`)
- Test: `Plugins/ScrollPlugin/Tests/ScrollKitTests/MouseButtonsTests.swift`, `Plugins/ScrollPlugin/Tests/ScrollKitTests/ScrollSettingsTests.swift`

**Interfaces:**
- Produces:
  - `public struct MouseModel: Codable, Hashable, Sendable { public var vendorID: Int; public var productID: Int; public var name: String }` — equality and hash on vendorID + productID only.
  - `public struct ButtonBinding: Codable, Equatable, Identifiable, Sendable { public var button: Int; public var action: ActionType; public var parameter: String; public var id: Int { button } }`
  - `public struct MouseProfile: Codable, Equatable, Identifiable, Sendable { public var model: MouseModel; public var bindings: [ButtonBinding]; public var id: MouseModel { model } }`
  - `public enum MouseButton { public static func name(_ button: Int) -> String }` — 2 "Middle", 3 "Back", 4 "Forward", n ≥ 5 "Button \(n + 1)".
  - `ScrollSettings`: `public var buttonsOn: Bool` (default false), `public var profiles: [MouseProfile]` (default []), `public func activeProfile(connected: [MouseModel]) -> MouseProfile?` (last element of `connected`, in connect order, that has a profile; nil when `!buttonsOn`), `public func needsTap(connected: [MouseModel]) -> Bool` (`isReversing || activeProfile(connected:)?.bindings.contains(where: \.isRunnable) == true`).
  - `ButtonBinding.isRunnable: Bool` — `action != .none && action != .soundFX && (!action.needsParameter || !parameter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)`.
  - `public struct ButtonTable: Sendable { public init(profile: MouseProfile?); public func binding(for button: Int) -> ButtonBinding? }` — dictionary of runnable bindings with button ≥ 2 only.
  - `ScrollStatus` adds `connectedMice: [MouseModel] = []`, `activeModel: MouseModel?`, `learnedButton: Int?`, `learnCount: Int = 0`, `permissions: ActionPermissions = .init()`, `logiOptionsRunning: Bool = false`.
  - `ScrollCommand` adds `learnButton = "learn"`, `cancelLearn = "cancel-learn"`, `requestPostEvent = "request-post"`, `requestAutomation = "request-automation"`.
  - `ScrollLink.logiOptionsBundleIdentifiers: [String]` = `["com.logi.optionsplus", "com.logitech.logioptionsplus.agent"]` (builder: confirm against `/Applications/logioptionsplus.app` and the running agent's Info.plist).

- [ ] **Step 1: Write the failing tests**

```swift
func testOldSettingsFileDecodesWithButtonsOff() throws {
    let json = #"{"isOn":true,"reverseMouse":true,"reverseTrackpad":false,"reverseVertical":true,"reverseHorizontal":true,"hasCompletedSetup":true}"#
    let s = try JSONDecoder().decode(ScrollSettings.self, from: Data(json.utf8))
    XCTAssertFalse(s.buttonsOn); XCTAssertEqual(s.profiles, [])
}
func testModelIdentityIgnoresName() {
    XCTAssertEqual(MouseModel(vendorID: 0x46d, productID: 0xb023, name: "MX Master 3"),
                   MouseModel(vendorID: 0x46d, productID: 0xb023, name: "MX Master 3 #2"))
}
func testButtonNames() {
    XCTAssertEqual(MouseButton.name(2), "Middle"); XCTAssertEqual(MouseButton.name(3), "Back")
    XCTAssertEqual(MouseButton.name(4), "Forward"); XCTAssertEqual(MouseButton.name(5), "Button 6")
}
func testActiveIsMostRecentlyConnectedWithProfile()       // connected [a, b, c], profiles for a and b → b
func testActiveFallsBackToEarlierConnected()               // b disconnects: connected [a, c] → a
func testNoActiveWhenButtonsOff()                          // buttonsOn false → nil
func testNeedsTapForButtonsWithoutReversing()              // isOn false, buttonsOn, runnable binding on connected model → true
func testNeedsTapFalseWhenProfiledMouseNotConnected()      // → false when reversing off
func testEmptyParameterBindingIsIgnored()                  // .keyboardShortcut with "" → ButtonTable.binding(for:) nil
func testLeftAndRightNeverInTable()                        // bindings for 0 and 1 → nil
func testStatusDecodesWithoutNewFields()                   // 2.9.1-era status JSON decodes; connectedMice == []
```

`testDisconnectClearsSwallowedButtons` belongs to Task 4 (companion state).

- [ ] **Step 2: Run to verify they fail**

Run: `swift test --package-path Plugins/ScrollPlugin --filter ScrollKitTests`
Expected: FAIL (types not defined).

- [ ] **Step 3: Implement in `MouseButtons.swift` and the modified files**

`ScrollSettings.init(from:)` uses `decodeIfPresent` for the two new keys, like the existing ones. `ScrollStatus` gets a custom `init(from:)` with `decodeIfPresent` for every new field.

- [ ] **Step 4: Run to verify they pass**

Run: `swift test --package-path Plugins/ScrollPlugin`
Expected: PASS, including the existing ScrollReversalTests and ScrollStoreTests.

- [ ] **Step 5: Commit**

```bash
git add Plugins/ScrollPlugin
git commit -m "feat(scroll): per-mouse button profiles in Scroll's settings"
```

---

### Task 4: PerchScroll companion — watch mice, act on buttons, learn

**Files:**
- Create: `PerchScroll/MouseWatcher.swift`, `Plugins/ScrollPlugin/Sources/ScrollKit/ButtonState.swift` (pure logic, so it lives in ScrollKit and is tested with `swift test`)
- Modify: `PerchScroll/ScrollTap.swift`, `PerchScroll/Companion.swift`, `PerchScroll/Info.plist` (add `NSAppleEventsUsageDescription` "Perch Scroll asks System Events to type the shortcut a mouse button is mapped to, and runs your AppleScript actions."), `PerchScroll/PerchScroll.entitlements` (add `com.apple.security.automation.apple-events` true), `project.yml` (PerchScroll depends on `PerchActionRunner`)
- Test: `Plugins/ScrollPlugin/Tests/ScrollKitTests/ButtonStateTests.swift`

**Interfaces:**
- Consumes: Task 3's `MouseModel`, `ButtonTable`, `ScrollSettings.activeProfile/needsTap`, `ScrollStatus`, `ScrollCommand`; Task 2's `ActionExecutor`, `Permissions`.
- Produces:
  - `final class MouseWatcher { var onChange: (([MouseModel]) -> Void)?; private(set) var connected: [MouseModel]; func start(); func stop() }` — IOHIDManager matching usage page 1 usage 2, callbacks on the main run loop, `connected` in connect order with duplicates of the same model collapsed to its latest position, Apple trackpads excluded (vendor 0x05AC with "Trackpad" in the product name, and vendor 0 internal devices). Never calls `IOHIDDeviceOpen`.
  - `public final class ButtonState` in ScrollKit (pure, no CGEvent types, not thread-safe; the tap guards it): `enum Decision: Equatable { case pass, swallow, run(ButtonBinding), learned(Int) }`; `func down(button: Int) -> Decision`, `func up(button: Int) -> Decision`, `func dragged(button: Int) -> Decision`, `func setTable(_ table: ButtonTable)`, `func beginLearning()`, `func cancelLearning()`, `func clearSwallowed()`. Learning: the next `down` with button ≥ 2 returns `.learned(n)` and swallows its up; button < 2 passes.
  - `ScrollTap` runs its run-loop source on a dedicated `Thread` named "PerchScroll tap" (own `CFRunLoop`); mask adds `otherMouseDown`, `otherMouseUp`, `otherMouseDragged`. Settings snapshot and `ButtonState` are guarded by an `os_unfair_lock`. `.run` and `.learned` are delivered to the main queue via `DispatchQueue.main.async`; the callback returns `nil` for swallow/run/learned and the event otherwise.

- [ ] **Step 1: Write the failing `ButtonStateTests`**

```swift
func testBoundButtonRunsAndItsUpIsSwallowed()      // down(3) == .run(b), up(3) == .swallow
func testUnboundButtonPasses()                      // down(5) == .pass, up(5) == .pass
func testDraggedWhileHeldIsSwallowed()              // down(3) then dragged(3) == .swallow
func testLearningCapturesNextExtraButton()          // beginLearning; down(1) == .pass; down(4) == .learned(4); up(4) == .swallow; down(4) == .run or .pass per table
func testDisconnectClearsSwallowedButtons()         // down(3) (.run), clearSwallowed(), up(3) == .pass
func testTableChangeMidPressStillSwallowsTheUp()    // down(3) .run, setTable(empty), up(3) == .swallow
```

- [ ] **Step 2: Run to verify they fail**

Run: `swift test --package-path Plugins/ScrollPlugin --filter ButtonStateTests`
Expected: FAIL (ButtonState not defined).

- [ ] **Step 3: Implement `ButtonState`, then `MouseWatcher`, then the tap and companion wiring**

Companion: owns `MouseWatcher`, `Permissions`, `ActionExecutor(permissions:logPrefix: "Perch Scroll")`. On settings load or watcher change: rebuild `ButtonTable(profile: settings.activeProfile(connected:))`, call `ButtonState.setTable`; on watcher change also `clearSwallowed()`; install the tap when `settings.needsTap(connected:) && isTrusted`. Handles the four new commands (learn times out after 15 s via a main-queue timer → `cancelLearning`). Status adds connected mice, active model, `learnedButton` + incremented `learnCount`, `permissions.state`, and `logiOptionsRunning` (any running app whose bundle ID is in `ScrollLink.logiOptionsBundleIdentifiers`; checked each heartbeat). `Permissions.startPolling()` only while Buttons has at least one binding.

- [ ] **Step 4: Run tests and build**

Run: `swift test --package-path Plugins/ScrollPlugin --filter ButtonStateTests && xcodegen generate && xcodebuild -project Perch.xcodeproj -scheme Perch -configuration Debug build`
Expected: PASS; BUILD SUCCEEDED.

- [ ] **Step 5: Commit**

```bash
git add PerchScroll Plugins/ScrollPlugin project.yml
git commit -m "feat(scroll): PerchScroll watches mice and runs button actions"
```

---

### Task 5: ScrollStore — buttons lifecycle, editing, learning

**Files:**
- Modify: `Plugins/ScrollPlugin/Sources/ScrollPlugin/ScrollStore.swift`, `Plugins/ScrollPlugin/Package.swift` (ScrollPlugin depends on `PerchActionsUI`)
- Test: `Plugins/ScrollPlugin/Tests/ScrollPluginTests/ScrollStoreTests.swift`

**Interfaces:**
- Consumes: Task 3 types; existing `FakeScrollLink`.
- Produces (on `ScrollStore`):
  - `wantsCompanion` = `isEnabled && (settings.hasCompletedSetup || isSettingUp || settings.hasButtonBindings)`, where `ScrollSettings.hasButtonBindings` = `buttonsOn && profiles.contains { !$0.bindings.isEmpty }` (add to ScrollKit).
  - `state`: `.paused` only when neither reversing nor an active profile with bindings; `.active` when the tap is active and either is in effect.
  - `public var knownMice: [MouseModel]` — connected (from status) first in connect order, then profiled-but-disconnected, no duplicates.
  - `public var selectedMouse: MouseModel?` (defaults to `status?.activeModel` or first of `knownMice`).
  - `public func addBinding(button: Int, to model: MouseModel)` (creates the profile if needed, `.none` action; on the first binding ever sets `buttonsOn = true` and sends `.requestPostEvent`, the spec's "asked for when the first binding is added"), `public func removeBinding(button: Int, from model: MouseModel)`, `public func setAction(_ action: ActionType, parameter: String, button: Int, model: MouseModel)`.
  - `public private(set) var isLearning: Bool`; `public func startLearning()` sends `.learnButton`; `receive(_:)` turning a new `learnCount` with a `learnedButton` into `addBinding(button:to: selectedMouse)` and `isLearning = false`; `cancelLearning()` sends `.cancelLearn`.
  - `public func requestPostEvent()`, `public func requestAutomation()` send the matching commands.

- [ ] **Step 1: Write the failing tests**

```swift
func testButtonsAloneStartTheCompanion()            // hasCompletedSetup false, add a binding → link.launched == 1
func testLearnedButtonGoesToSelectedModel()         // status connected [a, b], active b; selectedMouse = a; startLearning; receive(status learnedButton 3, learnCount 1) → profile a has binding 3, b none
func testSameLearnCountIsNotAddedTwice()            // receive the same status twice → one binding
func testFirstBindingTurnsButtonsOnAndAsksForPostEvent()   // buttonsOn true; link.sent contains .requestPostEvent once
func testStateActiveWithButtonsOnlyWhenTapActive()  // isOn false, binding on connected active model, tap active → .active
func testKnownMiceListsDisconnectedProfiles()       // profile for c, connected [a] → [a, c]
```

- [ ] **Step 2: Run to verify they fail**

Run: `swift test --package-path Plugins/ScrollPlugin --filter ScrollStoreTests`
Expected: FAIL.

- [ ] **Step 3: Implement**

- [ ] **Step 4: Run to verify they pass**

Run: `swift test --package-path Plugins/ScrollPlugin`
Expected: PASS (all, including the five existing store tests).

- [ ] **Step 5: Commit**

```bash
git add Plugins/ScrollPlugin
git commit -m "feat(scroll): store manages per-mouse bindings and press-to-learn"
```

---

### Task 6: Settings page and panel UI

**Files:**
- Create: `Plugins/ScrollPlugin/Sources/ScrollPlugin/Views/ButtonsSection.swift`, `Plugins/ScrollPlugin/Sources/ScrollPlugin/Views/LogiOptionsWarning.swift`
- Modify: `Plugins/ScrollPlugin/Sources/ScrollPlugin/Views/ScrollSettingsView.swift` (insert the section after "Directions"), `Plugins/ScrollPlugin/Sources/ScrollPlugin/Views/ScrollPanelView.swift` (status line)

**Interfaces:**
- Consumes: Task 5's store API; `ActionPicker(selection:excluding: [.soundFX])` from `PerchActionsUI`.

Exact copy (from the spec):
- Section header "Buttons"; toggle "Mouse buttons" bound to `settings.buttonsOn`.
- Mouse list: name, plus "Connected" / "Not connected".
- Rows: `MouseButton.name(button)`, ActionPicker, parameter `TextField(action.parameterLabel, prompt: action.parameterPlaceholder)` when `needsParameter`, remove button.
- Learning: "Add button" → "Press a button on your \(mouse.name)…" with a Cancel button.
- Permissions rows (shown once any binding exists): "Send keystrokes" (post event) and "Control System Events" (automation), each "Granted" or "Allow…".
- Logi warning, shown when `status.logiOptionsRunning`: "Logi Options+ is also remapping buttons on Logitech mice. For a Logitech mouse, unassign the button in Logi Options+ or leave it unbound here."
- Panel line: "Buttons: \(active.name)" or "Buttons: no set-up mouse connected", followed by a "Settings…" link that opens Scroll's settings page the way the panel's existing settings link does; hidden when `!buttonsOn`.

- [ ] **Step 1: Build the views; build the app**

Run: `xcodegen generate && xcodebuild -project Perch.xcodeproj -scheme Perch -configuration Debug build`
Expected: BUILD SUCCEEDED.

- [ ] **Step 2: Run every suite**

Run: `swift test --package-path PerchActions && swift test --package-path Plugins/TapPlugin && swift test --package-path Plugins/ScrollPlugin && xcodebuild test -project Perch.xcodeproj -scheme Perch -destination 'platform=macOS,arch=arm64'`
Expected: all PASS.

- [ ] **Step 3: Commit**

```bash
git add Plugins/ScrollPlugin
git commit -m "feat(scroll): Buttons section in Settings and a status line in the panel"
```

---

### Task 7: Install and verify on this Mac

- [ ] **Step 1: Release build (no-timestamp spec for local use, per the release note), install to `/Applications`, relaunch**

Expected: `codesign --verify --deep --strict /Applications/Perch.app` passes; `PerchScroll.app` has the apple-events entitlement (`codesign -d --entitlements - …/PerchScroll.app`).

- [ ] **Step 2: Manual check with the user, GravaStar X PRO connected**

In Settings › Scroll › Buttons: add Middle → Mission Control, Back → Desktop ←, Forward → Desktop →. Expected: each press does its action, no click or scroll lag, normal left/right clicks unaffected; turning "Reverse scrolling" off leaves buttons working; turning "Mouse buttons" off restores default behaviour; Logi warning visible while Logi Options+ runs; disconnecting the GravaStar (or connecting another, un-set-up mouse) restores default button behaviour on that mouse.

- [ ] **Step 3: Measure that clicks didn't slow down**

Run the real-click timing script from the 2.9.1 work against the menu bar icon. Expected: panel opens in about 100–150 ms, as before.
