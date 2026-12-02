import PerchActions
import ScrollKit
import XCTest

final class ButtonStateTests: XCTestCase {
    private let back = ButtonBinding(button: 3, action: .copy)
    private let forward = ButtonBinding(button: 4, action: .paste)

    private func state(_ bindings: [ButtonBinding]) -> ButtonState {
        let model = MouseModel(vendorID: 0x046D, productID: 0xB034, name: "MX Master 3S")
        let state = ButtonState()
        state.setTable(ButtonTable(profile: MouseProfile(model: model, bindings: bindings)))
        return state
    }

    func testBoundButtonRunsAndItsUpIsSwallowed() {
        let state = state([back])
        XCTAssertEqual(state.down(button: 3), .run(back))
        XCTAssertEqual(state.up(button: 3), .swallow)
    }

    func testUnboundButtonPasses() {
        let state = state([back])
        XCTAssertEqual(state.down(button: 5), .pass)
        XCTAssertEqual(state.up(button: 5), .pass)
    }

    func testDraggedWhileHeldIsSwallowed() {
        let state = state([back])
        XCTAssertEqual(state.down(button: 3), .run(back))
        XCTAssertEqual(state.dragged(button: 3), .swallow)
        XCTAssertEqual(state.dragged(button: 5), .pass)
    }

    func testLearningCapturesNextExtraButton() {
        let state = state([back])
        state.beginLearning()
        XCTAssertEqual(state.down(button: 1), .pass)
        XCTAssertEqual(state.up(button: 1), .pass)
        XCTAssertEqual(state.down(button: 4), .learned(4))
        XCTAssertEqual(state.up(button: 4), .swallow)
        // Learning ends after one button; the table decides again.
        XCTAssertEqual(state.down(button: 4), .pass)
        XCTAssertEqual(state.down(button: 3), .run(back))
    }

    func testCancelLearningStopsCapturing() {
        let state = state([back])
        state.beginLearning()
        state.cancelLearning()
        XCTAssertEqual(state.down(button: 3), .run(back))
    }

    func testDisconnectClearsSwallowedButtons() {
        let state = state([back])
        XCTAssertEqual(state.down(button: 3), .run(back))
        state.clearSwallowed()
        XCTAssertEqual(state.up(button: 3), .pass)
    }

    func testTableChangeMidPressStillSwallowsTheUp() {
        let state = state([back])
        XCTAssertEqual(state.down(button: 3), .run(back))
        state.setTable(ButtonTable(profile: nil))
        XCTAssertEqual(state.up(button: 3), .swallow)
        XCTAssertEqual(state.down(button: 3), .pass)
    }

    func testHasSwallowedWhileATakenButtonIsHeld() {
        let state = state([back])
        XCTAssertFalse(state.hasSwallowed)
        XCTAssertEqual(state.down(button: 5), .pass)
        XCTAssertFalse(state.hasSwallowed)
        state.beginLearning()
        XCTAssertEqual(state.down(button: 4), .learned(4))
        XCTAssertTrue(state.hasSwallowed)
        XCTAssertEqual(state.down(button: 3), .run(back))
        XCTAssertEqual(state.up(button: 4), .swallow)
        XCTAssertTrue(state.hasSwallowed)
        XCTAssertEqual(state.up(button: 3), .swallow)
        XCTAssertFalse(state.hasSwallowed)
        XCTAssertEqual(state.down(button: 3), .run(back))
        state.clearSwallowed()
        XCTAssertFalse(state.hasSwallowed)
    }

    func testLeftAndRightAreNeverTouched() {
        let state = state([ButtonBinding(button: 0, action: .copy), ButtonBinding(button: 1, action: .paste)])
        XCTAssertEqual(state.down(button: 0), .pass)
        XCTAssertEqual(state.up(button: 0), .pass)
        XCTAssertEqual(state.down(button: 1), .pass)
        XCTAssertEqual(state.dragged(button: 1), .pass)
    }
}
