import Foundation
import ServiceManagement

/// Launch-at-login via `SMAppService.mainApp` (macOS 13+).
///
/// Sandbox-compatible and needs no login-item helper target and no extra
/// entitlement — the main app registers itself as a login item.
enum LaunchAtLogin {
    /// Whether the app is currently registered to launch at login.
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Register or unregister the main app as a login item. No-op if it is
    /// already in the desired state.
    static func set(_ on: Bool) throws {
        let service = SMAppService.mainApp
        if on {
            guard service.status != .enabled else { return }
            try service.register()
        } else {
            switch service.status {
            case .notRegistered, .notFound:
                return   // already off
            default:
                try service.unregister()
            }
        }
    }
}
