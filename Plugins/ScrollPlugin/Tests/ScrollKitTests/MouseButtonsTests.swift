import PerchActions
import ScrollKit
import XCTest

final class MouseButtonsTests: XCTestCase {
    private func mouse(_ pid: Int, _ name: String = "M") -> MouseModel {
        MouseModel(vendorID: 0x46d, productID: pid, name: name)
    }

    private func profile(_ m: MouseModel, _ bindings: [ButtonBinding] = [ButtonBinding(button: 3, action: .copy, parameter: "")]) -> MouseProfile {
        MouseProfile(model: m, bindings: bindings)
    }

    private func settings(buttonsOn: Bool = true, isOn: Bool = true, profiles: [MouseProfile]) -> ScrollSettings {
        var s = ScrollSettings.default
        s.isOn = isOn
        s.hasCompletedSetup = true
        s.buttonsOn = buttonsOn
        s.profiles = profiles
        return s
    }

    func testModelIdentityIgnoresName() {
        XCTAssertEqual(MouseModel(vendorID: 0x46d, productID: 0xb023, name: "MX Master 3"),
                       MouseModel(vendorID: 0x46d, productID: 0xb023, name: "MX Master 3 #2"))
        XCTAssertEqual(Set([mouse(1, "a"), mouse(1, "b")]).count, 1)
    }

    func testButtonNames() {
        XCTAssertEqual(MouseButton.name(2), "Middle")
        XCTAssertEqual(MouseButton.name(3), "Back")
        XCTAssertEqual(MouseButton.name(4), "Forward")
        XCTAssertEqual(MouseButton.name(5), "Button 6")
    }

    func testActiveIsMostRecentlyConnectedWithProfile() {
        let a = mouse(1), b = mouse(2), c = mouse(3)
        let s = settings(profiles: [profile(a), profile(b)])
        XCTAssertEqual(s.activeProfile(connected: [a, b, c])?.model, b)
    }

    func testActiveFallsBackToEarlierConnected() {
        let a = mouse(1), c = mouse(3)
        let s = settings(profiles: [profile(a), profile(mouse(2))])
        XCTAssertEqual(s.activeProfile(connected: [a, c])?.model, a)
    }

    func testNoActiveWhenButtonsOff() {
        let a = mouse(1)
        let s = settings(buttonsOn: false, profiles: [profile(a)])
        XCTAssertNil(s.activeProfile(connected: [a]))
    }

    func testNeedsTapForButtonsWithoutReversing() {
        let a = mouse(1)
        let s = settings(isOn: false, profiles: [profile(a)])
        XCTAssertFalse(s.isReversing)
        XCTAssertTrue(s.needsTap(connected: [a]))
    }

    func testNeedsTapFalseWhenProfiledMouseNotConnected() {
        var s = settings(isOn: false, profiles: [profile(mouse(1))])
        XCTAssertFalse(s.needsTap(connected: [mouse(2)]))
        XCTAssertFalse(s.needsTap(connected: []))
        s.isOn = true
        XCTAssertTrue(s.needsTap(connected: []))
    }

    func testEmptyParameterBindingIsIgnored() {
        let p = profile(mouse(1), [ButtonBinding(button: 3, action: .keyboardShortcut, parameter: "  ")])
        XCTAssertNil(ButtonTable(profile: p).binding(for: 3))
    }

    func testNoActionAndSoundFXAreNotRunnable() {
        XCTAssertFalse(ButtonBinding(button: 3, action: .none, parameter: "").isRunnable)
        XCTAssertFalse(ButtonBinding(button: 3, action: .soundFX, parameter: "x").isRunnable)
        XCTAssertTrue(ButtonBinding(button: 3, action: .copy, parameter: "").isRunnable)
    }

    func testLeftAndRightNeverInTable() {
        let p = profile(mouse(1), [
            ButtonBinding(button: 0, action: .copy, parameter: ""),
            ButtonBinding(button: 1, action: .paste, parameter: ""),
            ButtonBinding(button: 2, action: .cut, parameter: ""),
        ])
        let t = ButtonTable(profile: p)
        XCTAssertNil(t.binding(for: 0))
        XCTAssertNil(t.binding(for: 1))
        XCTAssertEqual(t.binding(for: 2)?.action, .cut)
        XCTAssertNil(ButtonTable(profile: nil).binding(for: 2))
    }

    func testTrackpadsAndVendorlessDevicesAreNotMice() {
        XCTAssertTrue(MouseModel.isExcludedPointer(vendorID: 0x05AC, name: "Apple Internal Trackpad"))
        XCTAssertTrue(MouseModel.isExcludedPointer(vendorID: 0x004C, name: "Magic Trackpad"))
        XCTAssertTrue(MouseModel.isExcludedPointer(vendorID: 0x004C, name: "magic TRACKPAD 2"))
        XCTAssertTrue(MouseModel.isExcludedPointer(vendorID: 0, name: "Mouse"))
        XCTAssertFalse(MouseModel.isExcludedPointer(vendorID: 0x004C, name: "Magic Mouse"))
        XCTAssertFalse(MouseModel.isExcludedPointer(vendorID: 0x046D, name: "MX Master 3"))
    }
}
