import Foundation

/// What PerchScroll's tap does with the extra mouse buttons, without any
/// `CGEvent` in sight so it can be tested.
///
/// A button whose press ran an action, or was learned, has its drags and its
/// release swallowed too, so the app under the pointer never sees half a
/// click. That holds even if the table changes mid-press. Left and right
/// (0 and 1) always pass.
///
/// Not thread-safe: the tap holds a lock around every call. Nothing here
/// allocates, since it runs inside the tap's callback.
public final class ButtonState {
    public enum Decision: Equatable {
        /// Leave the event alone.
        case pass
        /// Drop the event.
        case swallow
        /// Drop the event and run this binding.
        case run(ButtonBinding)
        /// Drop the event and report this button to the panel.
        case learned(Int)
    }

    private var table = ButtonTable(profile: nil)
    private var isLearning = false
    /// One bit per button number whose press was taken. `CGEvent` numbers
    /// buttons 0...63 here; higher ones are never taken.
    private var swallowed: UInt64 = 0

    public init() {}

    /// Whether a taken button is still held, so its release is still to be
    /// swallowed. The tap must stay installed until it is, or the app under
    /// the pointer gets a release with no press.
    public var hasSwallowed: Bool {
        swallowed != 0
    }

    public func setTable(_ table: ButtonTable) {
        self.table = table
    }

    public func beginLearning() {
        isLearning = true
    }

    public func cancelLearning() {
        isLearning = false
    }

    /// Forgets presses in progress, for when a mouse goes away and its
    /// release will never come.
    public func clearSwallowed() {
        swallowed = 0
    }

    public func down(button: Int) -> Decision {
        guard Self.isExtra(button) else { return .pass }
        if isLearning {
            isLearning = false
            swallowed |= Self.bit(button)
            return .learned(button)
        }
        guard let binding = table.binding(for: button) else {
            swallowed &= ~Self.bit(button)
            return .pass
        }
        swallowed |= Self.bit(button)
        return .run(binding)
    }

    public func up(button: Int) -> Decision {
        guard Self.isExtra(button), swallowed & Self.bit(button) != 0 else { return .pass }
        swallowed &= ~Self.bit(button)
        return .swallow
    }

    public func dragged(button: Int) -> Decision {
        guard Self.isExtra(button), swallowed & Self.bit(button) != 0 else { return .pass }
        return .swallow
    }

    private static func isExtra(_ button: Int) -> Bool {
        button >= 2 && button < 64
    }

    private static func bit(_ button: Int) -> UInt64 {
        UInt64(1) << UInt64(button)
    }
}
