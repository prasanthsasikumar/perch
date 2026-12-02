import AppKit
import Carbon.HIToolbox
import PerchActions
import SwiftUI

/// The extra input an action needs (a URL, an app, a shortcut…), or nothing
/// for actions that need none.
///
/// Typing goes into local state and is passed on through `onChange`. Bound
/// straight to a store, the field is rebuilt by the store's own update after
/// the first keystroke and drops the rest.
public struct ActionParameterField: View {
    private let action: ActionType
    private let parameter: String
    private let onChange: (String) -> Void
    @State private var text = ""

    public init(action: ActionType, parameter: String, onChange: @escaping (String) -> Void) {
        self.action = action
        self.parameter = parameter
        self.onChange = onChange
    }

    public var body: some View {
        Group {
            if action == .keyboardShortcut {
                ShortcutRecorder(text: parameter, onChange: onChange)
            } else if action.needsParameter {
                TextField(action.parameterLabel, text: $text, prompt: Text(action.parameterPlaceholder), axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                    .font(action == .shellCommand || action == .appleScript
                        ? .system(.body, design: .monospaced) : .body)
                    .onChange(of: text) { _, value in
                        if value != parameter { onChange(value) }
                    }
            }
        }
        .onAppear { text = parameter }
        .onChange(of: parameter) { _, value in
            if value != text { text = value }
        }
    }
}

/// Click, then press the keys: the chord is stored as text such as
/// `cmd+shift+k`, which is what the executor reads. Escape cancels; Delete
/// on its own clears.
///
/// Shortcuts macOS keeps for itself (⇧⌘3, ⌘Space, ⌘Tab) never reach the
/// app, so they can't be recorded; those have their own actions.
public struct ShortcutRecorder: View {
    private let text: String
    private let onChange: (String) -> Void
    @State private var monitor: Any?
    @State private var resignObserver: NSObjectProtocol?

    public init(text: String, onChange: @escaping (String) -> Void) {
        self.text = text
        self.onChange = onChange
    }

    private var isRecording: Bool { monitor != nil }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            recorder
            if isRecording {
                Text("macOS keeps some shortcuts for itself, such as ⇧⌘3, ⇧⌘4 and ⇧⌘5. For those, pick the Screenshot or Screenshot Selection action instead.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear(perform: stop)
    }

    private var recorder: some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                Text(label)
                    .foregroundStyle(isRecording || text.isEmpty ? .secondary : .primary)
                    .frame(minWidth: 120)
            }
            .help(isRecording ? "Press the keys, or Escape to cancel" : "Click, then press the shortcut")
            .accessibilityLabel(isRecording ? "Recording shortcut" : "Shortcut \(label)")

            if !text.isEmpty, !isRecording {
                Button {
                    onChange("")
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Clear")
                .accessibilityLabel("Clear shortcut")
            }
        }
    }

    private var label: String {
        if isRecording { return "Press a shortcut…" }
        if text.isEmpty { return "Record Shortcut" }
        // Text typed in older versions may not parse; show it as it is.
        return KeyChord(parsing: text)?.symbols ?? text
    }

    private func toggle() {
        isRecording ? stop() : start()
    }

    private func start() {
        // Perch is a menu bar app, and clicking its Settings window does not
        // make it the active app: without this the keys go to whatever app
        // was in front and the recorder waits for nothing.
        let window = NSApp.windows.first { $0.isVisible && $0.frame.contains(NSEvent.mouseLocation) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            record(event)
            return nil
        }
        // Clicking another app ends recording rather than leaving it waiting.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { stop() }
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        monitor = nil
        resignObserver = nil
    }

    private func record(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: KeyChord.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        // .function is left out: macOS sets it on every arrow and F-key press.

        if modifiers.isEmpty, event.keyCode == kVK_Escape {
            stop()
            return
        }
        if modifiers.isEmpty, event.keyCode == kVK_Delete {
            onChange("")
            stop()
            return
        }
        guard let chord = KeyChord(keyCode: event.keyCode, modifiers: modifiers).text else {
            NSSound.beep() // a key with no name here, such as a keypad key
            return
        }
        onChange(chord)
        stop()
    }
}
