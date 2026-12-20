import AppKit
import CoreGraphics
import Darwin
import Foundation

protocol WorkspaceProviding: AnyObject {
    var onWorkspaceChange: (() -> Void)? { get set }
    func currentFrontmostApp() -> RunningAppInfo?
    func runningUserApps() -> [RunningAppInfo]
    func icon(forBundlePath path: String?, bundleIdentifier: String?, executablePath: String?) -> NSImage
}

final class SystemWorkspaceProvider: WorkspaceProviding {
    var onWorkspaceChange: (() -> Void)?

    private let workspace = NSWorkspace.shared
    private var observers: [NSObjectProtocol] = []
    private var pollTimer: Timer?
    private var lastObservedPID: Int32?
    private var lastObservedMatchID: String?

    init() {
        let center = workspace.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]

        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.notifyIfChanged(force: true)
            }
            observers.append(token)
        }

        // Lightweight fallback poll catches unbundled Wine/CrossOver/NotProton windows
        // if macOS does not emit didActivateApplicationNotification on focus change.
        let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
            self?.notifyIfChanged(force: false)
        }
        RunLoop.main.add(timer, forMode: .common)
        self.pollTimer = timer
    }

    deinit {
        pollTimer?.invalidate()
        let center = workspace.notificationCenter
        for token in observers {
            center.removeObserver(token)
        }
    }

    private func notifyIfChanged(force: Bool) {
        let current = currentFrontmostApp()
        let pidChanged = current?.processIdentifier != lastObservedPID
        let idChanged = current?.matchIdentifier != lastObservedMatchID
        lastObservedPID = current?.processIdentifier
        lastObservedMatchID = current?.matchIdentifier

        if force || pidChanged || idChanged {
            onWorkspaceChange?()
        }
    }

    func currentFrontmostApp() -> RunningAppInfo? {
        if let frontApp = workspace.frontmostApplication,
           let info = makeInfo(from: frontApp, isActive: true) {
            return info
        }

        // Fallback: inspect frontmost standard window PID via CGWindowListCopyWindowInfo
        if let frontPID = topLevelWindowOwnerPID() {
            if let running = NSRunningApplication(processIdentifier: frontPID),
               let info = makeInfo(from: running, isActive: true) {
                return info
            }
            return makeInfoFromPID(frontPID, isActive: true)
        }

        return nil
    }

    func runningUserApps() -> [RunningAppInfo] {
        let front = currentFrontmostApp()
        let frontPID = front?.processIdentifier

        var collected: [RunningAppInfo] = []
        var seenPIDs = Set<Int32>()

        for app in workspace.runningApplications where !app.isTerminated {
            let pid = app.processIdentifier
            let isFront = (pid == frontPID)
            let info = makeInfo(from: app, isActive: isFront)
            guard let info else { continue }

            // Include all regular macOS apps, plus active or foreground Wine apps (excluding background Wine helpers)
            let includeNative = app.activationPolicy == .regular
            let includeWine = info.isWine && (!info.isWineBackground || isFront)
            guard includeNative || includeWine else { continue }

            if seenPIDs.insert(pid).inserted {
                collected.append(info)
            }
        }

        // Also scan all BSD processes for Wine/CrossOver/NotProton processes that may not appear in NSWorkspace
        for pid in listAllUserPIDs() where !seenPIDs.contains(pid) {
            let isFront = (pid == frontPID)
            guard let info = makeInfoFromPID(pid, isActive: isFront, requireWine: true) else { continue }
            if !info.isWineBackground || isFront {
                if seenPIDs.insert(pid).inserted {
                    collected.append(info)
                }
            }
        }

        if let front, !seenPIDs.contains(front.processIdentifier) {
            collected.insert(front, at: 0)
        }

        // Deduplicate by matchIdentifier while keeping active instance first
        var seenIdentifiers = Set<String>()
        let sorted = collected.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.localizedName.localizedCaseInsensitiveCompare(rhs.localizedName) == .orderedAscending
        }

        var unique: [RunningAppInfo] = []
        for item in sorted {
            if seenIdentifiers.insert(item.matchIdentifier).inserted {
                unique.append(item)
            }
        }
        return unique
    }

    func icon(forBundlePath path: String?, bundleIdentifier: String?, executablePath: String?) -> NSImage {
        if let path, FileManager.default.fileExists(atPath: path) {
            return workspace.icon(forFile: path)
        }
        if let bundleIdentifier,
           !bundleIdentifier.isEmpty,
           !bundleIdentifier.hasPrefix("wine-exe:"),
           !bundleIdentifier.hasPrefix("exec:"),
           let url = workspace.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return workspace.icon(forFile: url.path)
        }
        if let executablePath {
            let lower = executablePath.lowercased()
            if lower.contains("/notproton/"),
               let npURL = workspace.urlForApplication(withBundleIdentifier: "com.notproton.NotProton") {
                return workspace.icon(forFile: npURL.path)
            }
            if lower.contains("/crossover.app/"),
               let cxURL = workspace.urlForApplication(withBundleIdentifier: "com.codeweavers.CrossOver") {
                return workspace.icon(forFile: cxURL.path)
            }
            if lower.contains("/whisky.app/"),
               let whURL = workspace.urlForApplication(withBundleIdentifier: "com.franke.Whisky")
                ?? workspace.urlForApplication(withBundleIdentifier: "com.isaacmarovitz.Whisky") {
                return workspace.icon(forFile: whURL.path)
            }
            if FileManager.default.fileExists(atPath: executablePath) {
                return workspace.icon(forFile: executablePath)
            }
        }
        if bundleIdentifier?.hasPrefix("wine-exe:") == true {
            return NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: "Wine Application")
                ?? NSImage()
        }
        return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
            ?? NSImage()
    }

    private func makeInfo(from app: NSRunningApplication, isActive: Bool) -> RunningAppInfo? {
        let pid = app.processIdentifier
        let execPath = app.executableURL?.path ?? ProcessInspector.executablePath(for: pid)
        let args = ProcessInspector.arguments(for: pid)
        let classification = WineProcessClassifier.classify(
            processIdentifier: pid,
            bundleIdentifier: app.bundleIdentifier,
            localizedName: app.localizedName,
            executablePath: execPath,
            arguments: args
        )

        return RunningAppInfo(
            processIdentifier: pid,
            bundleIdentifier: app.bundleIdentifier,
            matchIdentifier: classification.matchIdentifier,
            localizedName: classification.displayName,
            bundlePath: app.bundleURL?.path,
            executablePath: execPath,
            wineExecutableName: classification.wineExecutableName,
            isWine: classification.isWine,
            isActive: isActive
        )
    }

    private func makeInfoFromPID(
        _ pid: Int32,
        isActive: Bool,
        requireWine: Bool = false
    ) -> RunningAppInfo? {
        guard pid > 0,
              let execPath = ProcessInspector.executablePath(for: pid) else {
            return nil
        }
        let args = ProcessInspector.arguments(for: pid)
        let classification = WineProcessClassifier.classify(
            processIdentifier: pid,
            bundleIdentifier: nil,
            localizedName: nil,
            executablePath: execPath,
            arguments: args
        )

        if requireWine && !classification.isWine {
            return nil
        }

        // Skip pure background Wine daemons when scanning BSD process table unless active
        if classification.isBackgroundHelper && !isActive {
            return nil
        }

        return RunningAppInfo(
            processIdentifier: pid,
            bundleIdentifier: nil,
            matchIdentifier: classification.matchIdentifier,
            localizedName: classification.displayName,
            bundlePath: nil,
            executablePath: execPath,
            wineExecutableName: classification.wineExecutableName,
            isWine: classification.isWine,
            isActive: isActive
        )
    }

    private func topLevelWindowOwnerPID() -> Int32? {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        for window in windowList {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32 else {
                continue
            }
            if let owner = window[kCGWindowOwnerName as String] as? String,
               owner == "Window Server" || owner == "Dock" || owner == "Control Center" {
                continue
            }
            if let bounds = window[kCGWindowBounds as String] as? [String: Any],
               let width = bounds["Width"] as? Double,
               let height = bounds["Height"] as? Double,
               width < 50 || height < 50 {
                continue
            }
            return pid
        }
        return nil
    }

    private func listAllUserPIDs() -> [Int32] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let bytes = pids.withUnsafeMutableBufferPointer { buf -> Int32 in
            proc_listallpids(buf.baseAddress, Int32(buf.count * MemoryLayout<Int32>.size))
        }
        guard bytes > 0 else { return [] }
        let actualCount = Int(bytes) / MemoryLayout<Int32>.size
        return Array(pids.prefix(actualCount)).filter { $0 > 0 }
    }
}

private extension RunningAppInfo {
    var isWineBackground: Bool {
        guard isWine else { return false }
        let classification = WineProcessClassifier.classify(
            processIdentifier: processIdentifier,
            bundleIdentifier: bundleIdentifier,
            localizedName: localizedName,
            executablePath: executablePath,
            arguments: wineExecutableName.map { [$0] } ?? []
        )
        return classification.isBackgroundHelper
    }
}

enum ProcessInspector {
    static func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    static func arguments(for pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: Int = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size else {
            return []
        }

        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else {
            return []
        }

        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        guard argc > 0, argc < 4096 else { return [] }

        var idx = MemoryLayout<Int32>.size
        while idx < size && buffer[idx] != 0 { idx += 1 }
        while idx < size && buffer[idx] == 0 { idx += 1 }

        var args: [String] = []
        args.reserveCapacity(Int(argc))
        while idx < size && args.count < Int(argc) {
            let start = idx
            while idx < size && buffer[idx] != 0 { idx += 1 }
            if let str = String(bytes: buffer[start..<idx], encoding: .utf8), !str.isEmpty {
                args.append(str)
            }
            idx += 1
        }
        return args
    }
}
