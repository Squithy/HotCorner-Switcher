import AppKit
import Foundation

enum DockServiceError: LocalizedError {
    case syncFailed
    case dockRestartFailed(String)

    var errorDescription: String? {
        switch self {
        case .syncFailed:
            return "Failed to synchronize com.apple.dock preferences."
        case .dockRestartFailed(let detail):
            return "Updated preferences, but failed to restart Dock: \(detail)"
        }
    }
}

protocol HotCornerStore {
    func readSnapshot() -> RawDockHotCornerSnapshot
    func readConfiguration() -> HotCornerConfiguration
    func applyConfiguration(_ configuration: HotCornerConfiguration, restartDock: Bool) throws -> Bool
    func restoreSnapshot(_ snapshot: RawDockHotCornerSnapshot, restartDock: Bool) throws -> Bool
    func restartDock() throws
}

final class SystemDockHotCornerService: HotCornerStore {
    private let dockDomain = "com.apple.dock" as CFString

    func readSnapshot() -> RawDockHotCornerSnapshot {
        CFPreferencesAppSynchronize(dockDomain)

        func readRawCorner(_ position: HotCornerPosition) -> RawDockHotCornerSnapshot.RawCorner {
            let corner = readInt(forKey: position.cornerKey)
            let modifier = readInt(forKey: position.modifierKey)
            return RawDockHotCornerSnapshot.RawCorner(cornerValue: corner, modifierValue: modifier)
        }

        return RawDockHotCornerSnapshot(
            topLeft: readRawCorner(.topLeft),
            topRight: readRawCorner(.topRight),
            bottomLeft: readRawCorner(.bottomLeft),
            bottomRight: readRawCorner(.bottomRight),
            capturedAt: Date()
        )
    }

    func readConfiguration() -> HotCornerConfiguration {
        readSnapshot().configuration
    }

    @discardableResult
    func applyConfiguration(_ configuration: HotCornerConfiguration, restartDock: Bool) throws -> Bool {
        let current = readConfiguration()
        if current.isEquivalent(to: configuration) {
            return false
        }

        for position in HotCornerPosition.allCases {
            let spec = configuration[position]
            let code = spec.normalizedActionCode
            let mod = spec.isDisabled ? 0 : (spec.modifiersRaw & HotCornerModifiers.knownMask)

            CFPreferencesSetAppValue(position.cornerKey as CFString, NSNumber(value: code), dockDomain)
            CFPreferencesSetAppValue(position.modifierKey as CFString, NSNumber(value: mod), dockDomain)
        }

        guard CFPreferencesAppSynchronize(dockDomain) else {
            throw DockServiceError.syncFailed
        }

        if restartDock {
            try self.restartDock()
        }
        return true
    }

    @discardableResult
    func restoreSnapshot(_ snapshot: RawDockHotCornerSnapshot, restartDock: Bool) throws -> Bool {
        let current = readConfiguration()
        let targetConfig = snapshot.configuration
        if current.isEquivalent(to: targetConfig) {
            return false
        }

        for position in HotCornerPosition.allCases {
            let raw = snapshot[position]
            if let cornerValue = raw.cornerValue {
                CFPreferencesSetAppValue(position.cornerKey as CFString, NSNumber(value: cornerValue), dockDomain)
            } else {
                CFPreferencesSetAppValue(position.cornerKey as CFString, nil, dockDomain)
            }

            if let modifierValue = raw.modifierValue {
                CFPreferencesSetAppValue(position.modifierKey as CFString, NSNumber(value: modifierValue), dockDomain)
            } else {
                CFPreferencesSetAppValue(position.modifierKey as CFString, nil, dockDomain)
            }
        }

        guard CFPreferencesAppSynchronize(dockDomain) else {
            throw DockServiceError.syncFailed
        }

        if restartDock {
            try self.restartDock()
        }
        return true
    }

    func restartDock() throws {
        // Terminating the Dock causes launchd to immediately respawn it and reload wvous-* keys.
        let dockApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        if !dockApps.isEmpty {
            let terminated = dockApps.allSatisfy { $0.terminate() }
            if terminated {
                return
            }
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        let pipe = Pipe()
        process.standardError = pipe

        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let msg = String(data: data, encoding: .utf8) ?? "exit code \(process.terminationStatus)"
                throw DockServiceError.dockRestartFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } catch let error as DockServiceError {
            throw error
        } catch {
            throw DockServiceError.dockRestartFailed(error.localizedDescription)
        }
    }

    private func readInt(forKey key: String) -> Int? {
        guard let value = CFPreferencesCopyAppValue(key as CFString, dockDomain) else {
            return nil
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let str = value as? String, let intVal = Int(str) {
            return intVal
        }
        return nil
    }
}
