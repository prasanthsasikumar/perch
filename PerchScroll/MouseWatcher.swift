import Foundation
import IOKit.hid
import ScrollKit

/// Which mice are attached, so Scroll can pick the profile of the one in use.
///
/// It only asks IOKit which devices match and are removed; it never opens a
/// device (`IOHIDDeviceOpen`, or `IOHIDManagerOpen`, which opens them all),
/// so macOS never asks for Input Monitoring. Main thread.
final class MouseWatcher {
    var onChange: (([MouseModel]) -> Void)?
    /// In connect order; a model attached twice sits where it last arrived.
    private(set) var connected: [MouseModel] = []

    private var manager: IOHIDManager?
    /// Every matched device with its model, in the order they arrived.
    private var devices: [(device: IOHIDDevice, model: MouseModel)] = []

    func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<MouseWatcher>.fromOpaque(context).takeUnretainedValue().added(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<MouseWatcher>.fromOpaque(context).takeUnretainedValue().removed(device)
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        self.manager = manager
    }

    func stop() {
        guard let manager else { return }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        self.manager = nil
        devices = []
        publish()
    }

    private func added(_ device: IOHIDDevice) {
        guard let model = Self.model(of: device) else { return }
        devices.removeAll { $0.device == device }
        devices.append((device, model))
        publish()
    }

    private func removed(_ device: IOHIDDevice) {
        let before = devices.count
        devices.removeAll { $0.device == device }
        if devices.count != before { publish() }
    }

    private func publish() {
        var models: [MouseModel] = []
        for entry in devices {
            models.removeAll { $0 == entry.model }
            models.append(entry.model)
        }
        guard models != connected || models.map(\.name) != connected.map(\.name) else { return }
        connected = models
        onChange?(models)
    }

    /// Nil for what isn't a mouse someone would map buttons on: Apple's
    /// trackpads, and internal devices that report no vendor.
    private static func model(of device: IOHIDDevice) -> MouseModel? {
        let vendor = intProperty(device, kIOHIDVendorIDKey) ?? 0
        let product = intProperty(device, kIOHIDProductIDKey) ?? 0
        let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Mouse"
        if vendor == 0 { return nil }
        if vendor == 0x05AC && name.localizedCaseInsensitiveContains("Trackpad") { return nil }
        return MouseModel(vendorID: vendor, productID: product, name: name)
    }

    private static func intProperty(_ device: IOHIDDevice, _ key: String) -> Int? {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue
    }
}
