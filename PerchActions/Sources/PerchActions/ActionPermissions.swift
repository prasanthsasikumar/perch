import Foundation

/// The permissions a companion app needs to run actions, shared by Tap and Scroll.
public enum PermissionKind: String, Codable, CaseIterable, Sendable {
    case accessibility
    case inputMonitoring
    case automation
}

public enum PermissionState: String, Codable, Sendable {
    case granted
    case denied
    case notDetermined
    case unknown

    public var displayName: String {
        switch self {
        case .granted: "Granted"
        case .denied: "Denied"
        case .notDetermined: "Not Determined"
        case .unknown: "Unknown"
        }
    }
}

public struct ActionPermissions: Codable, Equatable, Sendable {
    /// Required: keystrokes, media keys, lock screen.
    public var accessibility: PermissionState = .unknown
    /// macOS lists keystroke posting separately; either grant will do.
    public var postEvent: PermissionState = .unknown
    /// Optional: a second way to notice typing.
    public var inputMonitoring: PermissionState = .unknown
    /// System Events, which is how most shortcuts are typed.
    public var appleEvents: PermissionState = .unknown

    public init() {}

    public var canPostEvents: Bool { accessibility == .granted || postEvent == .granted }

    public func state(of kind: PermissionKind) -> PermissionState {
        switch kind {
        case .accessibility: canPostEvents ? .granted : accessibility
        case .inputMonitoring: inputMonitoring
        case .automation: appleEvents
        }
    }
}
