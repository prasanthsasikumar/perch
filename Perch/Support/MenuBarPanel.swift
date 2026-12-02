import AppKit
import KeyboardShortcuts
import MenuBarExtraAccess

extension KeyboardShortcuts.Name {
    /// No default shortcut — unset until the user records one in Settings.
    static let openPerch = Self("openPerch")
}

/// Opens and closes the panel from code: the keyboard shortcut and the
/// welcome window's hand-off.
///
/// It presses the status item directly rather than binding a presented
/// flag with MenuBarExtraAccess's `.menuBarExtraAccess(isPresented:)`. That
/// scene modifier stores its observers in a plain property of the scene
/// struct, inside a retain cycle, so every time the menu bar label changed
/// and SwiftUI rebuilt the scene, another set of KVO and window observers
/// leaked. After ten days there were about 19,000 of each, all run on every
/// click of the menu bar icon, and the panel took over a second to open.
/// Only the package's `NSStatusItem.togglePresented()` is used, which keeps
/// up with how each macOS version presents a window-style `MenuBarExtra`.
@MainActor
enum MenuBarPanel {
    /// Call once, at launch.
    static func registerShortcut() {
        KeyboardShortcuts.onKeyUp(for: .openPerch) { toggle() }
    }

    static func toggle() {
        statusItem?.togglePresented()
    }

    /// The class of the status item a `MenuBarExtra` creates. The other
    /// status bar windows (one per display with "Displays have separate
    /// Spaces") hold `NSStatusItemReplicant`s, which this excludes.
    private static var statusItemClassName: String {
        if #available(macOS 26.0, *) { "NSSceneStatusItem" } else { "NSStatusItem" }
    }

    /// Perch's one status item. `statusItem` is a private property of a
    /// private window class; checking that it exists first turns a future
    /// AppKit change into a shortcut that does nothing, not a crash.
    private static var statusItem: NSStatusItem? {
        let key = NSSelectorFromString("statusItem")
        return NSApp.windows
            .filter { $0.className.contains("NSStatusBarWindow") && $0.responds(to: key) }
            .compactMap { $0.value(forKey: "statusItem") as? NSStatusItem }
            .first { $0.className == statusItemClassName }
    }
}
