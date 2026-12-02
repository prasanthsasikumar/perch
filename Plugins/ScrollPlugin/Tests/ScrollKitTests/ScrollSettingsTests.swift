import ScrollKit
import XCTest

final class ScrollSettingsDecodingTests: XCTestCase {
    func testOldSettingsFileDecodesWithButtonsOff() throws {
        let json = #"{"isOn":true,"reverseMouse":true,"reverseTrackpad":false,"reverseVertical":true,"reverseHorizontal":true,"hasCompletedSetup":true}"#
        let s = try JSONDecoder().decode(ScrollSettings.self, from: Data(json.utf8))
        XCTAssertFalse(s.buttonsOn)
        XCTAssertEqual(s.profiles, [])
    }

    func testStatusDecodesWithoutNewFields() throws {
        let json = #"{"isTrusted":true,"isTapActive":true,"lastDevice":"mouse","lastWasReversed":true}"#
        let s = try XCTUnwrap(ScrollStatus(encoded: json))
        XCTAssertTrue(s.isTrusted)
        XCTAssertEqual(s.lastDevice, .mouse)
        XCTAssertEqual(s.connectedMice, [])
        XCTAssertNil(s.activeModel)
        XCTAssertEqual(s.learnCount, 0)
        XCTAssertFalse(s.logiOptionsRunning)
    }

    func testStatusRoundTrips() throws {
        var s = ScrollStatus()
        s.connectedMice = [MouseModel(vendorID: 1, productID: 2, name: "M")]
        s.learnedButton = 3
        s.learnCount = 2
        XCTAssertEqual(ScrollStatus(encoded: try XCTUnwrap(s.encoded)), s)
    }

    func testCommandsRoundTrip() {
        for c in [ScrollCommand.learnButton, .cancelLearn, .requestPostEvent, .requestAutomation] {
            XCTAssertEqual(ScrollCommand(encoded: c.encoded), c)
        }
        XCTAssertEqual(ScrollCommand.learnButton.encoded, "learn")
    }
}
