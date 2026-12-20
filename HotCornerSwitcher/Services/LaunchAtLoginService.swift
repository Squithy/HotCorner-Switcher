import AppKit
import Foundation
import ServiceManagement

enum LaunchAtLoginStatus: Equatable {
    case enabled
    case requiresApproval
    case notRegistered
    case unavailable

    var isEnabled: Bool {
        self == .enabled || self == .requiresApproval
    }

    var descriptionText: String {
        switch self {
        case .enabled:
            return "Enabled — Hot Corner Switcher will start automatically when you log in."
        case .requiresApproval:
            return "Pending approval — allow Hot Corner Switcher in System Settings → General → Login Items."
        case .notRegistered:
            return "Disabled — app will not start automatically on reboot."
        case .unavailable:
            return "Unavailable in this build location. Move HotCornerSwitcher.app to /Applications to enable."
        }
    }
}

protocol LaunchAtLoginProviding {
    var status: LaunchAtLoginStatus { get }
    func setEnabled(_ enabled: Bool) throws
    func openLoginItemsSettings()
}

final class SystemLaunchAtLoginService: LaunchAtLoginProviding {
    var status: LaunchAtLoginStatus {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered:
            return .notRegistered
        case .notFound:
            return .unavailable
        @unknown default:
            return .notRegistered
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else {
            if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                try SMAppService.mainApp.unregister()
            }
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
