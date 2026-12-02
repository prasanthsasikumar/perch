import Foundation
import PerchActions

/// A kind of mouse, told apart by its USB/Bluetooth vendor and product ids.
/// Two of the same model share a profile; the name is only for display.
public struct MouseModel: Codable, Hashable, Sendable {
    public var vendorID: Int
    public var productID: Int
    public var name: String

    public init(vendorID: Int, productID: Int, name: String) {
        self.vendorID = vendorID
        self.productID = productID
        self.name = name
    }

    /// Whether a pointing device is not a mouse to map buttons on: Apple's
    /// trackpads (USB reports vendor 0x05AC, Bluetooth 0x004C) and internal
    /// devices that report no vendor.
    public static func isExcludedPointer(vendorID: Int, name: String) -> Bool {
        if vendorID == 0 { return true }
        return (vendorID == 0x05AC || vendorID == 0x004C) && name.localizedCaseInsensitiveContains("Trackpad")
    }

    public static func == (a: MouseModel, b: MouseModel) -> Bool {
        a.vendorID == b.vendorID && a.productID == b.productID
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(vendorID)
        hasher.combine(productID)
    }
}

/// An action bound to one extra mouse button.
public struct ButtonBinding: Codable, Equatable, Identifiable, Sendable {
    /// The `CGEvent` button number: 2 is middle, 3 back, 4 forward.
    public var button: Int
    public var action: ActionType
    public var parameter: String

    public var id: Int { button }

    public init(button: Int, action: ActionType, parameter: String = "") {
        self.button = button
        self.action = action
        self.parameter = parameter
    }

    /// Whether pressing the button should do anything. An action that needs
    /// a parameter does nothing without one, and `.soundFX` has no meaning
    /// for a button.
    public var isRunnable: Bool {
        action != .none && action != .soundFX
            && (!action.needsParameter || !parameter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

/// The bindings for one mouse model.
public struct MouseProfile: Codable, Equatable, Identifiable, Sendable {
    public var model: MouseModel
    public var bindings: [ButtonBinding]

    public var id: MouseModel { model }

    public init(model: MouseModel, bindings: [ButtonBinding] = []) {
        self.model = model
        self.bindings = bindings
    }
}

public enum MouseButton {
    /// What to call a button in the panel. Left and right (0 and 1) are never
    /// offered, so they have no name here.
    public static func name(_ button: Int) -> String {
        switch button {
        case 2: "Middle"
        case 3: "Back"
        case 4: "Forward"
        default: "Button \(button + 1)"
        }
    }
}

/// The runnable bindings of one profile, indexed by button for the tap's
/// hot path. Left and right are never in it, whatever the file says.
public struct ButtonTable: Sendable {
    private let bindings: [Int: ButtonBinding]

    public init(profile: MouseProfile?) {
        var table: [Int: ButtonBinding] = [:]
        for binding in profile?.bindings ?? [] where binding.button >= 2 && binding.isRunnable {
            table[binding.button] = binding
        }
        bindings = table
    }

    public func binding(for button: Int) -> ButtonBinding? {
        bindings[button]
    }
}
