import PerchKit
import ScrollKit
@testable import ScrollPlugin
import XCTest

/// Records what the store asks of the companion, and lets a test play the
/// companion's part.
@MainActor
final class FakeScrollLink: ScrollCompanionLink {
    var onStatus: ((ScrollStatus) -> Void)?
    var onLaunchFailure: ((String) -> Void)?
    private(set) var launches = 0
    private(set) var sent: [ScrollCommand] = []

    func launch() { launches += 1 }
    func send(_ command: ScrollCommand) { sent.append(command) }

    func reply(_ configure: (inout ScrollStatus) -> Void = { _ in }) {
        var status = ScrollStatus()
        configure(&status)
        onStatus?(status)
    }
}

@MainActor
final class ScrollStoreTests: XCTestCase {
    private var directory: URL!
    private var link: FakeScrollLink!
    private var now = Date(timeIntervalSince1970: 1_000_000)
    private var running: [String] = []
    private var opened: [URL] = []

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        link = FakeScrollLink()
        running = []
        opened = []
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore(setUp: Bool = false) throws -> ScrollStore {
        if setUp {
            var settings = ScrollSettings.default
            settings.hasCompletedSetup = true
            try PluginStorage(directory: directory).save(settings, named: ScrollStore.filename)
        }
        return ScrollStore(
            storage: PluginStorage(directory: directory),
            link: link,
            clock: { [unowned self] in now },
            runningBundleIdentifiers: { [unowned self] in running },
            openURL: { [unowned self] in opened.append($0) }
        )
    }

    private func savedSettings() throws -> ScrollSettings? {
        try PluginStorage(directory: directory).load(ScrollSettings.self, named: ScrollStore.filename)
    }

    /// Upgraders get the plugin switched on. Nothing runs until they open it.
    func testEnablingBeforeSetupStartsNothing() throws {
        let store = try makeStore()
        store.setEnabled(true)
        XCTAssertEqual(link.launches, 0)
        XCTAssertEqual(store.companion, .off)
        store.setEnabled(false)
    }

    /// Someone who only wants buttons never ran the reversing setup.
    func testTurningButtonsOnWithNoProfilesStartsTheCompanion() throws {
        let store = try makeStore()
        store.setEnabled(true)
        XCTAssertEqual(link.launches, 0)
        store.settings.buttonsOn = true
        XCTAssertEqual(link.launches, 1)
        XCTAssertEqual(store.companion, .starting)
        store.setEnabled(false)
    }

    func testSetupStartsTheCompanionSoItCanAskForAccessibility() throws {
        let store = try makeStore()
        store.setEnabled(true)
        store.beginSetup()
        XCTAssertEqual(link.launches, 1)
        XCTAssertEqual(store.companion, .starting)
        store.setEnabled(false)
    }

    func testEnablingOnceSetUpWritesSettingsThenStartsTheCompanion() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        XCTAssertNotNil(try savedSettings())
        XCTAssertEqual(link.launches, 1)
        store.setEnabled(false)
    }

    func testDisablingQuitsTheCompanion() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        link.reply { $0.isTrusted = true; $0.isTapActive = true }
        store.setEnabled(false)
        XCTAssertEqual(link.sent.last, .quit)
        XCTAssertEqual(store.companion, .off)
        XCTAssertNil(store.status)
    }

    func testFinishingSetupIsSavedAndTheCompanionToldToReread() throws {
        let store = try makeStore()
        store.setEnabled(true)
        store.beginSetup()
        store.completeSetup()
        XCTAssertEqual(try savedSettings()?.hasCompletedSetup, true)
        XCTAssertEqual(link.sent.last, .reload)
        XCTAssertEqual(link.launches, 1)
        store.setEnabled(false)
    }

    /// The companion picks up a change without a restart.
    func testAChangedSettingIsSavedAndReloaded() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        store.settings.reverseTrackpad = true
        store.saveNow()
        XCTAssertEqual(try savedSettings()?.reverseTrackpad, true)
        XCTAssertEqual(link.sent.last, .reload)
        XCTAssertEqual(link.launches, 1)
        store.setEnabled(false)
    }

    func testStates() throws {
        let store = try makeStore(setUp: true)
        XCTAssertEqual(store.state, .helperNotRunning)
        store.setEnabled(true)
        XCTAssertEqual(store.state, .starting)
        link.reply { $0.isTrusted = false }
        XCTAssertEqual(store.state, .needsAccessibility)
        link.reply { $0.isTrusted = true; $0.isTapActive = true }
        XCTAssertEqual(store.state, .active)
        store.settings.isOn = false
        XCTAssertEqual(store.state, .paused)
        store.setEnabled(false)
    }

    func testASilentCompanionIsRestarted() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        link.reply { $0.isTrusted = true }
        now += ScrollLink.heartbeatTimeout + 1
        store.tick()
        XCTAssertEqual(store.companion, .notResponding)
        XCTAssertEqual(store.state, .helperNotRunning)
        XCTAssertEqual(link.launches, 2)
        store.setEnabled(false)
    }

    func testAccessibilityIsAskedForByTheCompanionWhenItIsRunning() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        store.requestAccessibility()
        XCTAssertEqual(opened, [ScrollLink.accessibilitySettingsURL])
        link.reply()
        store.requestAccessibility()
        XCTAssertEqual(link.sent.last, .requestAccessibility)
        XCTAssertEqual(opened.count, 1)
        store.setEnabled(false)
    }

    func testScrollReverserIsNoticed() throws {
        let store = try makeStore()
        store.refreshConflicts()
        XCTAssertFalse(store.isScrollReverserRunning)
        running = ["com.apple.finder", ScrollLink.scrollReverserBundleIdentifier]
        store.refreshConflicts()
        XCTAssertTrue(store.isScrollReverserRunning)
    }

    // MARK: - Buttons

    private let mouseA = MouseModel(vendorID: 1, productID: 1, name: "A")
    private let mouseB = MouseModel(vendorID: 1, productID: 2, name: "B")
    private let mouseC = MouseModel(vendorID: 1, productID: 3, name: "C")

    func testButtonsAloneStartTheCompanion() throws {
        let store = try makeStore()
        store.setEnabled(true)
        XCTAssertEqual(link.launches, 0)
        store.addBinding(button: 3, to: mouseA)
        XCTAssertEqual(link.launches, 1)
        store.setEnabled(false)
    }

    func testLearnedButtonGoesToSelectedModel() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        link.reply { $0.isTrusted = true; $0.connectedMice = [self.mouseA, self.mouseB]; $0.activeModel = self.mouseB }
        store.selectedMouse = mouseA
        store.startLearning()
        XCTAssertTrue(store.isLearning)
        XCTAssertEqual(link.sent.last, .learnButton)
        link.reply {
            $0.isTrusted = true; $0.connectedMice = [self.mouseA, self.mouseB]
            $0.learnedButton = 3; $0.learnCount = 1
        }
        XCTAssertFalse(store.isLearning)
        XCTAssertEqual(store.settings.profiles.first { $0.model == mouseA }?.bindings.map(\.button), [3])
        XCTAssertNil(store.settings.profiles.first { $0.model == mouseB })
        store.setEnabled(false)
    }

    func testSameLearnCountIsNotAddedTwice() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        link.reply { $0.isTrusted = true; $0.connectedMice = [self.mouseA] }
        store.startLearning()
        for _ in 0..<2 {
            link.reply { $0.isTrusted = true; $0.connectedMice = [self.mouseA]; $0.learnedButton = 3; $0.learnCount = 1 }
        }
        XCTAssertEqual(store.settings.profiles.first?.bindings.count, 1)
        // Learning again with the same count (a stale status) adds nothing.
        store.startLearning()
        link.reply { $0.isTrusted = true; $0.connectedMice = [self.mouseA]; $0.learnedButton = 3; $0.learnCount = 1 }
        XCTAssertTrue(store.isLearning)
        store.setEnabled(false)
    }

    func testLearningDoesNotStartWithoutAccessibility() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        link.reply { $0.isTrusted = false }
        store.startLearning()
        XCTAssertFalse(store.isLearning)
        XCTAssertFalse(link.sent.contains(.learnButton))
        store.setEnabled(false)
    }

    func testLearningEndsOnItsOwnAfterTheTimeout() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        link.reply { $0.isTrusted = true }
        store.learnTimeout = 0.05
        store.startLearning()
        XCTAssertTrue(store.isLearning)
        let expectation = expectation(description: "timeout")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { expectation.fulfill() }
        wait(for: [expectation], timeout: 2)
        XCTAssertFalse(store.isLearning)
        store.setEnabled(false)
    }

    func testFirstBindingTurnsButtonsOnAndAsksForPostEvent() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        store.addBinding(button: 3, to: mouseA)
        store.addBinding(button: 4, to: mouseA)
        XCTAssertTrue(store.settings.buttonsOn)
        XCTAssertFalse(link.sent.contains(.requestPostEvent))
        link.reply()
        link.reply()
        XCTAssertEqual(link.sent.filter { $0 == .requestPostEvent }.count, 1)
        store.requestPostEvent()
        XCTAssertEqual(link.sent.filter { $0 == .requestPostEvent }.count, 2)
        store.setEnabled(false)
    }

    func testLearningWorksAfterTheCompanionRestarts() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        link.reply { $0.isTrusted = true }
        store.startLearning()
        link.reply { $0.isTrusted = true; $0.learnedButton = 3; $0.learnCount = 1 }
        store.setEnabled(false)
        store.setEnabled(true)
        link.reply { $0.isTrusted = true }
        store.selectedMouse = mouseA
        store.startLearning()
        link.reply { $0.isTrusted = true; $0.learnedButton = 4; $0.learnCount = 1 }
        XCTAssertEqual(store.settings.profiles.first { $0.model == mouseA }?.bindings.map(\.button), [4])
        store.setEnabled(false)
    }

    func testLeftAndRightAreNeverBound() throws {
        let store = try makeStore(setUp: true)
        store.addBinding(button: 0, to: mouseA)
        store.addBinding(button: 1, to: mouseA)
        XCTAssertTrue(store.settings.profiles.isEmpty)
    }

    func testEditingBindings() throws {
        let store = try makeStore(setUp: true)
        store.addBinding(button: 3, to: mouseA)
        store.setAction(.mute, parameter: "x", button: 3, model: mouseA)
        XCTAssertEqual(store.settings.profiles.first?.bindings.first?.action, .mute)
        XCTAssertEqual(store.settings.profiles.first?.bindings.first?.parameter, "x")
        store.removeBinding(button: 3, from: mouseA)
        XCTAssertEqual(store.settings.profiles.first?.bindings, [])
    }

    func testStateActiveWithButtonsOnlyWhenTapActive() throws {
        let store = try makeStore(setUp: true)
        store.settings.isOn = false
        store.setEnabled(true)
        link.reply { $0.isTrusted = true; $0.connectedMice = [self.mouseA]; $0.activeModel = self.mouseA }
        XCTAssertEqual(store.state, .paused)
        store.addBinding(button: 3, to: mouseA)
        link.reply { $0.isTrusted = true; $0.connectedMice = [self.mouseA]; $0.activeModel = self.mouseA }
        XCTAssertEqual(store.state, .paused)
        store.setAction(.mute, parameter: "", button: 3, model: mouseA)
        link.reply { $0.isTrusted = true; $0.connectedMice = [self.mouseA]; $0.activeModel = self.mouseA }
        XCTAssertEqual(store.state, .starting)
        link.reply { $0.isTrusted = true; $0.isTapActive = true; $0.connectedMice = [self.mouseA]; $0.activeModel = self.mouseA }
        XCTAssertEqual(store.state, .active)
        store.setEnabled(false)
    }

    func testKnownMiceListsDisconnectedProfiles() throws {
        let store = try makeStore(setUp: true)
        store.setEnabled(true)
        store.addBinding(button: 3, to: mouseC)
        link.reply { $0.connectedMice = [self.mouseA] }
        XCTAssertEqual(store.knownMice, [mouseA, mouseC])
        link.reply { $0.connectedMice = [self.mouseA, self.mouseC] }
        XCTAssertEqual(store.knownMice, [mouseA, mouseC])
        store.setEnabled(false)
    }

    func testThePluginDeclaresInput() {
        XCTAssertEqual(Scroll.capabilities, [.input])
        XCTAssertEqual(Scroll.identifier, "org.ahlab.perch.scroll")
    }
}
