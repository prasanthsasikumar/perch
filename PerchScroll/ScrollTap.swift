import CoreGraphics
import Foundation
import os
import ScrollKit

/// The event tap that turns scrolls around and catches the extra mouse
/// buttons. It runs on a thread of its own ("PerchScroll tap"), so a button
/// action busy on the main thread can never make it slow to answer.
///
/// The callback runs for every scroll and extra-button event on the Mac, and
/// macOS disables a tap that is slow to answer, so it reads a few fields,
/// decides, and at most rewrites six numbers. Nothing in it waits on the main
/// thread, logs, or allocates; an action it decides on is handed to the main
/// queue (the one allocation, made only when a mapped button is pressed).
///
/// Everything the callback shares with the main thread (the settings
/// snapshot, the `ButtonState`, the port, what the last scroll was) is
/// behind one `os_unfair_lock`, held only for the length of a decision.
final class ScrollTap {
    /// A mapped button was pressed. Called on the main queue.
    private let onRun: (ButtonBinding) -> Void
    /// A button was pressed while learning. Called on the main queue.
    private let onLearned: (Int) -> Void
    /// The last taken button was released, so the tap may no longer be
    /// needed. Called on the main queue.
    private let onReleased: () -> Void

    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        return lock
    }()

    // Guarded by `lock`.
    private var _settings = ScrollSettings.default
    private let buttons = ButtonState()
    private var _lastDevice: ScrollDevice?
    private var _lastWasReversed = false
    private var _port: CFMachPort?

    // Main thread only.
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    init(
        onRun: @escaping (ButtonBinding) -> Void,
        onLearned: @escaping (Int) -> Void,
        onReleased: @escaping () -> Void
    ) {
        self.onRun = onRun
        self.onLearned = onLearned
        self.onReleased = onReleased
    }

    deinit {
        stop()
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    private func locked<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return body()
    }

    // MARK: - Main thread

    var settings: ScrollSettings {
        get { locked { _settings } }
        set { locked { _settings = newValue } }
    }

    var lastDevice: ScrollDevice? { locked { _lastDevice } }
    var lastWasReversed: Bool { locked { _lastWasReversed } }

    var isActive: Bool {
        guard let port = locked({ _port }) else { return false }
        return CGEvent.tapIsEnabled(tap: port)
    }

    func setTable(_ table: ButtonTable) { locked { buttons.setTable(table) } }
    func beginLearning() { locked { buttons.beginLearning() } }
    func cancelLearning() { locked { buttons.cancelLearning() } }
    func clearSwallowed() { locked { buttons.clearSwallowed() } }
    /// A taken button is still held; removing the tap now would let its
    /// release through to the app on its own.
    var hasSwallowed: Bool { locked { buttons.hasSwallowed } }

    /// Returns false if macOS refused, which it does without Accessibility.
    @discardableResult
    func start() -> Bool {
        if locked({ _port }) != nil { return true }
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
            | CGEventMask(1) << CGEventType.otherMouseDown.rawValue
            | CGEventMask(1) << CGEventType.otherMouseUp.rawValue
            | CGEventMask(1) << CGEventType.otherMouseDragged.rawValue
        // Appended at the tail, as Scroll Reverser does, so a scroll is
        // turned around after any other tap (a mouse utility's smoothing,
        // say) has had it, and the app gets the final word.
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: scrollTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }

        // The thread hands its run loop back before it starts running, so
        // `stop()` always has one to stop. This is the only wait, and it is
        // main waiting briefly on the tap thread, never the other way.
        var threadRunLoop: CFRunLoop?
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            let current = CFRunLoopGetCurrent()
            CFRunLoopAddSource(current, source, .commonModes)
            threadRunLoop = current
            ready.signal()
            // Returns once stopped, or once the source is invalidated and the
            // run loop has nothing left to wait on; the thread then exits.
            CFRunLoopRun()
        }
        thread.name = "PerchScroll tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()

        locked { _port = port }
        CGEvent.tapEnable(tap: port, enable: true)
        self.source = source
        self.runLoop = threadRunLoop
        return true
    }

    func stop() {
        let port = locked { () -> CFMachPort? in
            let port = _port
            _port = nil
            _lastDevice = nil
            _lastWasReversed = false
            // A release that arrives after the tap is gone is never seen.
            buttons.clearSwallowed()
            return port
        }
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source {
            CFRunLoopSourceInvalidate(source)
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
        }
        source = nil
        runLoop = nil
    }

    /// macOS switches a tap off when a callback is slow, or when secure input
    /// starts; switch it back on. Called from main and from the tap thread.
    func reenable() {
        guard let port = locked({ _port }), !CGEvent.tapIsEnabled(tap: port) else { return }
        CGEvent.tapEnable(tap: port, enable: true)
    }

    // MARK: - Tap thread

    fileprivate func handleScroll(_ event: CGEvent) {
        let device = ScrollClassifier.device(
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        )
        os_unfair_lock_lock(lock)
        let axes = _settings.axesToReverse(for: device)
        _lastDevice = device
        _lastWasReversed = !axes.isEmpty
        os_unfair_lock_unlock(lock)
        ScrollReversal.reverse(axes, on: EventFields(event: event))
    }

    /// Whether to let the button event through.
    fileprivate func handleButton(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        os_unfair_lock_lock(lock)
        let decision: ButtonState.Decision = switch type {
        case .otherMouseDown: buttons.down(button: button)
        case .otherMouseUp: buttons.up(button: button)
        default: buttons.dragged(button: button)
        }
        let releasedLast = type == .otherMouseUp && decision == .swallow && !buttons.hasSwallowed
        os_unfair_lock_unlock(lock)

        switch decision {
        case .pass:
            return true
        case .swallow:
            if releasedLast {
                let onReleased = onReleased
                DispatchQueue.main.async { onReleased() }
            }
            return false
        case .run(let binding):
            let onRun = onRun
            DispatchQueue.main.async { onRun(binding) }
            return false
        case .learned(let number):
            let onLearned = onLearned
            DispatchQueue.main.async { onLearned(number) }
            return false
        }
    }
}

/// A scroll event's delta fields, the way `ScrollReversal` reads and writes them.
private struct EventFields: ScrollFieldAccess {
    let event: CGEvent

    func value(of field: ScrollField) -> Double {
        field.isFractional
            ? event.getDoubleValueField(field.eventField)
            : Double(event.getIntegerValueField(field.eventField))
    }

    func setValue(_ value: Double, of field: ScrollField) {
        if field.isFractional {
            event.setDoubleValueField(field.eventField, value: value)
        } else {
            event.setIntegerValueField(field.eventField, value: Int64(value))
        }
    }
}

/// Returns the event it was given, changed in place or not, or nil to drop
/// a button event that was taken.
private func scrollTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<ScrollTap>.fromOpaque(userInfo).takeUnretainedValue()
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        tap.reenable()
    case .scrollWheel:
        tap.handleScroll(event)
    case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
        if !tap.handleButton(type, event) { return nil }
    default:
        break
    }
    return Unmanaged.passUnretained(event)
}
