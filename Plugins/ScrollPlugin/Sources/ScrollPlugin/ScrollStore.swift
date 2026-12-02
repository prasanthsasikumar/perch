import AppKit
import Foundation
import Observation
import PerchActions
import PerchKit
import ScrollKit

/// Scroll's settings, and what the companion last said.
///
/// Settings are Perch's: kept here, written to the plugin's storage, and
/// re-read by the companion on `.reload`. Whether the tap is running, and
/// whether macOS lets it, comes the other way, in `status`.
@MainActor
@Observable
public final class ScrollStore {
    public enum CompanionState: Equatable {
        case off
        case starting
        case running
        /// Started, but not heard from. Perch keeps trying.
        case notResponding
        case failed(String)
    }

    /// The one line at the top of the panel.
    public enum State: Equatable {
        case starting
        case active
        case needsAccessibility
        case paused
        case helperNotRunning
    }

    public var settings: ScrollSettings {
        didSet {
            guard settings != oldValue else { return }
            scheduleSave()
            updateCompanion()
        }
    }
    public private(set) var status: ScrollStatus?
    public private(set) var companion: CompanionState = .off
    public private(set) var isScrollReverserRunning = false
    /// Waiting for a button press to bind.
    public private(set) var isLearning = false
    /// The mouse the panel is editing. Defaults to the active one.
    private var chosenMouse: MouseModel?
    public var selectedMouse: MouseModel? {
        get { chosenMouse ?? status?.activeModel ?? knownMice.first }
        set { chosenMouse = newValue }
    }
    public private(set) var loadFailureNotice: String?
    public private(set) var saveFailureNotice: String?

    @ObservationIgnored private let storage: PluginStorage
    @ObservationIgnored private let link: ScrollCompanionLink
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let runningBundleIdentifiers: () -> [String]
    @ObservationIgnored private let openURL: (URL) -> Void
    @ObservationIgnored private var isEnabled = false
    /// The setup is on screen, and needs the companion to ask for and report
    /// Accessibility, though it reverses nothing yet.
    @ObservationIgnored private var isSettingUp = false
    @ObservationIgnored private var isRunningCompanion = false
    @ObservationIgnored private var lastHeard: Date?
    @ObservationIgnored private var lastLaunch: Date?
    @ObservationIgnored private var pendingSave: DispatchWorkItem?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var lastLearnCount = 0
    /// Asked for before the companion was up to hear it.
    @ObservationIgnored private var pendingPostEvent = false
    @ObservationIgnored private var learnTimer: DispatchWorkItem?
    /// The companion stops listening after 15 s; so does the store.
    @ObservationIgnored var learnTimeout: TimeInterval = 15

    public static let filename = ScrollLink.configFilename

    public init(
        storage: PluginStorage,
        link: ScrollCompanionLink,
        clock: @escaping () -> Date = { .now },
        runningBundleIdentifiers: @escaping () -> [String] = {
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        },
        openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.storage = storage
        self.link = link
        self.clock = clock
        self.runningBundleIdentifiers = runningBundleIdentifiers
        self.openURL = openURL
        do {
            settings = try storage.load(ScrollSettings.self, named: Self.filename) ?? .default
        } catch {
            settings = .default
            loadFailureNotice = "Couldn't read Scroll's settings, so they were reset. A copy was kept as scroll.json.bak."
        }
        link.onStatus = { [weak self] status in self?.receive(status) }
        link.onLaunchFailure = { [weak self] message in
            guard let self, self.isRunningCompanion else { return }
            self.companion = .failed(message)
        }
    }

    public var configURL: URL { storage.url(named: Self.filename) }

    // MARK: - Lifecycle

    /// The companion runs while the plugin is on and set up, while its setup
    /// is on screen, or while Mouse buttons is on (even with no button yet,
    /// so the first one can be added). Never for someone who upgraded and has not looked.
    private var wantsCompanion: Bool {
        isEnabled && (settings.hasCompletedSetup || isSettingUp || settings.buttonsOn)
    }

    public func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled { refreshConflicts() }
        updateCompanion()
    }

    /// Starts or stops the companion to match `wantsCompanion`.
    private func updateCompanion() {
        if wantsCompanion, !isRunningCompanion {
            isRunningCompanion = true
            saveNow()
            companion = .starting
            launch()
            ticker = Timer.scheduledTimer(withTimeInterval: ScrollLink.heartbeatInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } else if !wantsCompanion, isRunningCompanion {
            isRunningCompanion = false
            ticker?.invalidate()
            ticker = nil
            link.send(.quit)
            companion = .off
            status = nil
            lastHeard = nil
            lastLearnCount = 0
            pendingPostEvent = false
            endLearning()
        }
    }

    private func launch() {
        lastLaunch = clock()
        link.launch()
    }

    /// Once a second while the companion should run: restart it if it has
    /// gone quiet, and look for Scroll Reverser.
    func tick() {
        guard isRunningCompanion else { return }
        refreshConflicts()
        let now = clock()
        let timeout = ScrollLink.heartbeatTimeout
        if let lastHeard, now.timeIntervalSince(lastHeard) <= timeout { return }
        if case .failed = companion { return }
        // Give a launch the same grace as a heartbeat before calling it lost.
        if let lastLaunch, now.timeIntervalSince(lastLaunch) <= timeout { return }
        companion = .notResponding
        launch()
    }

    /// After a failure the user asked to try again.
    public func retry() {
        guard isRunningCompanion else {
            updateCompanion()
            return
        }
        companion = .starting
        launch()
    }

    func receive(_ newStatus: ScrollStatus) {
        guard isRunningCompanion else { return }
        lastHeard = clock()
        if companion != .running { lastLearnCount = 0 }
        companion = .running
        status = newStatus
        if pendingPostEvent {
            pendingPostEvent = false
            link.send(.requestPostEvent)
        }
        let isNewPress = newStatus.learnCount > lastLearnCount
        lastLearnCount = newStatus.learnCount
        if isLearning, isNewPress, let button = newStatus.learnedButton {
            endLearning()
            if let model = selectedMouse { addBinding(button: button, to: model) }
        }
    }

    // MARK: - Buttons

    /// Connected mice in connect order, then those with a profile that are not
    /// plugged in.
    public var knownMice: [MouseModel] {
        var result: [MouseModel] = []
        for model in (status?.connectedMice ?? []) + settings.profiles.map(\.model) where !result.contains(model) {
            result.append(model)
        }
        return result
    }

    /// Binds `button` of `model`, doing nothing yet. Left and right are never
    /// offered. The first binding turns Buttons on and asks for the
    /// permission that posting events needs.
    public func addBinding(button: Int, to model: MouseModel) {
        guard button >= 2 else { return }
        let isFirst = !settings.profiles.contains { !$0.bindings.isEmpty }
        var profiles = settings.profiles
        let index = profiles.firstIndex { $0.model == model } ?? {
            profiles.append(MouseProfile(model: model))
            return profiles.count - 1
        }()
        guard !profiles[index].bindings.contains(where: { $0.button == button }) else { return }
        profiles[index].bindings.append(ButtonBinding(button: button, action: .none))
        settings.profiles = profiles
        if isFirst {
            settings.buttonsOn = true
            requestPostEvent()
        }
    }

    public func removeBinding(button: Int, from model: MouseModel) {
        guard let index = settings.profiles.firstIndex(where: { $0.model == model }) else { return }
        settings.profiles[index].bindings.removeAll { $0.button == button }
    }

    public func setAction(_ action: ActionType, parameter: String, button: Int, model: MouseModel) {
        guard let p = settings.profiles.firstIndex(where: { $0.model == model }),
              let b = settings.profiles[p].bindings.firstIndex(where: { $0.button == button }) else { return }
        settings.profiles[p].bindings[b].action = action
        settings.profiles[p].bindings[b].parameter = parameter
    }

    /// Learning needs Accessibility; without it the companion would ignore
    /// the request and the panel would wait for nothing.
    public func startLearning() {
        guard isRunningCompanion, isTrusted, !isLearning else { return }
        isLearning = true
        link.send(.learnButton)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isLearning else { return }
                self.endLearning()
                self.link.send(.cancelLearn)
            }
        }
        learnTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + learnTimeout, execute: work)
    }

    public func cancelLearning() {
        guard isLearning else { return }
        endLearning()
        link.send(.cancelLearn)
    }

    private func endLearning() {
        learnTimer?.cancel()
        learnTimer = nil
        isLearning = false
    }

    /// Held until the companion has been heard from: sent while it is still
    /// starting, the request would be dropped.
    public func requestPostEvent() {
        if companion == .running { link.send(.requestPostEvent) } else { pendingPostEvent = true }
    }
    public func requestAutomation() { link.send(.requestAutomation) }

    // MARK: - Setup

    /// The setup appeared: start the companion so it can ask for
    /// Accessibility and say when it has it. It stays up if the panel closes,
    /// which it does the moment System Settings comes forward; with no tap
    /// installed it does nothing but answer.
    public func beginSetup() {
        isSettingUp = true
        updateCompanion()
    }

    public func completeSetup() {
        settings.hasCompletedSetup = true
        isSettingUp = false
        saveNow()
        updateCompanion()
    }

    public func replaySetup() {
        settings.hasCompletedSetup = false
        saveNow()
    }

    /// The companion asks, so that PerchScroll, the process that needs it, is
    /// what System Settings lists. If it is not running, Perch opens the pane.
    public func requestAccessibility() {
        if companion == .running {
            link.send(.requestAccessibility)
        } else {
            openURL(ScrollLink.accessibilitySettingsURL)
        }
    }

    // MARK: - Scroll Reverser

    public func refreshConflicts() {
        let running = runningBundleIdentifiers().contains(ScrollLink.scrollReverserBundleIdentifier)
        if running != isScrollReverserRunning { isScrollReverserRunning = running }
    }

    // MARK: - Saving

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    public func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try storage.save(settings, named: Self.filename)
            saveFailureNotice = nil
        } catch {
            saveFailureNotice = "Couldn't save Scroll's settings: \(error.localizedDescription)"
            return
        }
        if isRunningCompanion { link.send(.reload) }
    }

    // MARK: - Derived

    public var isTrusted: Bool { status?.isTrusted ?? false }

    public var state: State {
        switch companion {
        case .off, .failed, .notResponding:
            return .helperNotRunning
        case .starting:
            return .starting
        case .running:
            guard let status else { return .starting }
            if !status.isTrusted { return .needsAccessibility }
            if !settings.needsTap(connected: status.connectedMice) { return .paused }
            return status.isTapActive ? .active : .starting
        }
    }
}
