import Carbon.HIToolbox
@testable import PerchActions
import XCTest

final class KeyChordTests: XCTestCase {
    func testPlainShortcut() {
        XCTAssertEqual(KeyChord(parsing: "cmd+shift+3"), KeyChord(keyCode: UInt16(kVK_ANSI_3), modifiers: [.command, .shift]))
    }

    func testSymbolsAndWords() {
        let expected = KeyChord(keyCode: UInt16(kVK_ANSI_S), modifiers: [.command, .option])
        XCTAssertEqual(KeyChord(parsing: "⌘⌥S"), expected)
        XCTAssertEqual(KeyChord(parsing: "Command-Option-S"), expected)
        XCTAssertEqual(KeyChord(parsing: " alt + cmd + s "), expected)
    }

    func testNamedKeysAndFunction() {
        XCTAssertEqual(KeyChord(parsing: "fn+ctrl+left"), KeyChord(keyCode: UInt16(kVK_LeftArrow), modifiers: [.function, .control]))
        XCTAssertEqual(KeyChord(parsing: "esc"), KeyChord(keyCode: UInt16(kVK_Escape)))
        XCTAssertEqual(KeyChord(parsing: "cmd+space"), KeyChord(keyCode: UInt16(kVK_Space), modifiers: [.command]))
        XCTAssertEqual(KeyChord(parsing: "F11"), KeyChord(keyCode: UInt16(kVK_F11)))
    }

    func testNoKeyOrUnknownKey() {
        XCTAssertNil(KeyChord(parsing: "cmd+shift"))
        XCTAssertNil(KeyChord(parsing: ""))
        XCTAssertNil(KeyChord(parsing: "cmd+banana"))
    }

    func testTextRoundTrips() throws {
        let chords = [
            KeyChord(keyCode: UInt16(kVK_ANSI_3), modifiers: [.command, .shift]),
            KeyChord(keyCode: UInt16(kVK_LeftArrow), modifiers: [.control]),
            KeyChord(keyCode: UInt16(kVK_ANSI_Minus), modifiers: [.command]),
            KeyChord(keyCode: UInt16(kVK_ANSI_Equal), modifiers: [.command, .option]),
            KeyChord(keyCode: UInt16(kVK_Space), modifiers: [.function]),
            KeyChord(keyCode: UInt16(kVK_F5)),
        ]
        for chord in chords {
            let text = try XCTUnwrap(chord.text)
            XCTAssertEqual(KeyChord(parsing: text), chord, text)
        }
    }

    func testTextAndSymbols() {
        let chord = KeyChord(keyCode: UInt16(kVK_ANSI_K), modifiers: [.shift, .command])
        XCTAssertEqual(chord.text, "cmd+shift+k")
        XCTAssertEqual(chord.symbols, "⇧⌘K")
        XCTAssertEqual(KeyChord(keyCode: UInt16(kVK_RightArrow), modifiers: [.control]).symbols, "⌃→")
    }

    func testUnknownKeyHasNoText() {
        XCTAssertNil(KeyChord(keyCode: UInt16(kVK_ANSI_Keypad5)).text)
    }
}
