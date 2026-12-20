import AppKit
import Combine
import Foundation

@MainActor
final class SwitcherViewModel: ObservableObject {
    @Published private(set) var currentSystemCorners: HotCornerConfiguration
    @Published private(set) var originalSnapshot: RawDockHotCornerSnapshot?
    @Published private(set) var activeProfileID: UUID?
    @Published private(set) var activeMatchedApp: WatchedApp?
    @Published private(set) var activeMatchLabel: String?
    @Published private(set) var frontmostApp: RunningAppInfo?
    @Published private(set) var runningApps: [RunningAppInfo] = []
    @Published private(set) var activityLog: [ActivityLogEntry] = []
    @Published private(set) var launchAtLoginStatus: LaunchAtLoginStatus
    @Published var lastError: String?

    @Published var profiles: [HotCornerProfile] {
        didSet { persistState() }
    }

    @Published var watchedApps: [WatchedApp] {
        didSet { persistState() }
    }

    @Published var settings: AppSettings {
        didSet { persistState() }
    }

    private let dockStore: HotCornerStore
    private let workspace: WorkspaceProviding
    private let persistence: StatePersisting
    private let launchAtLogin: LaunchAtLoginProviding
    private let selfBundleIdentifier: String
    private var debounceTask: Task<Void, Never>?
    private var isBootstrapping = true

    init(
        dockStore: HotCornerStore = SystemDockHotCornerService(),
        workspace: WorkspaceProviding = SystemWorkspaceProvider(),
        persistence: StatePersisting = JSONPersistenceService(),
        launchAtLogin: LaunchAtLoginProviding = SystemLaunchAtLoginService(),
        selfBundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.hotcornerswitcher.app"
    ) {
        self.dockStore = dockStore
        self.workspace = workspace
        self.persistence = persistence
        self.launchAtLogin = launchAtLogin
        self.selfBundleIdentifier = selfBundleIdentifier

        let loaded = persistence.load()
        var initialSettings = loaded.settings
        if initialSettings.wineProfileID == nil {
            initialSettings.wineProfileID = loaded.profiles.first?.id
        }
        self.profiles = loaded.profiles
        self.watchedApps = loaded.watchedApps
        self.settings = initialSettings
        self.originalSnapshot = loaded.pendingOriginalSnapshot
        self.currentSystemCorners = dockStore.readConfiguration()
        self.launchAtLoginStatus = launchAtLogin.status
        self.isBootstrapping = false

        refreshWorkspaceSnapshot()

        workspace.onWorkspaceChange = { [weak self] in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleWorkspaceChanged()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleWorkspaceChanged()
                }
            }
        }

        evaluateNow(reason: "Startup check")
    }

    var activeProfile: HotCornerProfile? {
        guard let activeProfileID else { return nil }
        return profiles.first(where: { $0.id == activeProfileID })
    }

    var statusSummary: String {
        if !settings.isMonitoringEnabled {
            return "Monitoring Paused"
        }
        if let profile = activeProfile {
            if let label = activeMatchLabel {
                return "\(profile.name) (\(label))"
            }
            return "Active: \(profile.name)"
        }
        switch settings.restoreMode {
        case .restoreSnapshot:
            return "System Default"
        case .customFallback:
            return "Fallback Active"
        }
    }

    var menuBarSymbolName: String {
        if !settings.isMonitoringEnabled {
            return "pause.rectangle"
        }
        if activeProfileID != nil {
            return "square.grid.2x2.fill"
        }
        return "square.grid.2x2"
    }

    var effectiveWineProfileID: UUID? {
        if let id = settings.wineProfileID, profiles.contains(where: { $0.id == id }) {
            return id
        }
        return profiles.first?.id
    }

    // MARK: - Refresh & Evaluation

    func refreshSystemCorners() {
        currentSystemCorners = dockStore.readConfiguration()
        appendLog("Refreshed live Hot Corners from com.apple.dock.", kind: .info)
    }

    func refreshWorkspaceSnapshot() {
        frontmostApp = workspace.currentFrontmostApp()
        runningApps = workspace.runningUserApps()
    }

    func handleWorkspaceChanged() {
        refreshWorkspaceSnapshot()

        guard settings.isMonitoringEnabled else { return }

        let delayMs = max(0, settings.switchDebounceMilliseconds)
        debounceTask?.cancel()

        if delayMs == 0 {
            evaluateNow(reason: "Active window changed")
            return
        }

        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
            guard !Task.isCancelled else { return }
            self?.evaluateNow(reason: "Active window changed")
        }
    }

    func evaluateNow(reason: String = "Re-evaluated") {
        lastError = nil
        refreshWorkspaceSnapshot()

        guard settings.isMonitoringEnabled else {
            revertToBaselineIfNeeded(reason: "Monitoring paused")
            return
        }

        guard let frontApp = frontmostApp else {
            revertToBaselineIfNeeded(reason: reason)
            return
        }

        // 1. Check per-app watched rules first (bundle ID or wine-exe:<name>)
        if let matchedApp = findMatchingWatchedApp(for: frontApp),
           let profile = profiles.first(where: { $0.id == matchedApp.profileID }) {
            applyProfile(profile, matchedApp: matchedApp, matchLabel: matchedApp.displayName)
            return
        }

        // 2. Fallback to global "Any Wine / CrossOver / NotProton App" rule
        if frontApp.isWine,
           settings.wineRuleEnabled,
           let wineProfileID = effectiveWineProfileID,
           let profile = profiles.first(where: { $0.id == wineProfileID }) {
            applyProfile(profile, matchedApp: nil, matchLabel: "Wine: \(frontApp.localizedName)")
            return
        }

        revertToBaselineIfNeeded(reason: "\(frontApp.localizedName) is not watched")
    }

    private func findMatchingWatchedApp(for frontApp: RunningAppInfo) -> WatchedApp? {
        var candidateKeys = [frontApp.matchIdentifier]
        if let bundleID = frontApp.bundleIdentifier {
            candidateKeys.append(bundleID)
        }
        if let exeName = frontApp.wineExecutableName {
            candidateKeys.append(WineProcessClassifier.wineMatchIdentifier(forExeName: exeName))
        }

        return watchedApps.first { entry in
            guard entry.isEnabled else { return false }
            return candidateKeys.contains {
                entry.bundleIdentifier.caseInsensitiveCompare($0) == .orderedSame
            }
        }
    }

    private func applyProfile(_ profile: HotCornerProfile, matchedApp: WatchedApp?, matchLabel: String) {
        if originalSnapshot == nil && settings.restoreMode == .restoreSnapshot {
            let snapshot = dockStore.readSnapshot()
            originalSnapshot = snapshot
            persistState()
            appendLog("Captured original Hot Corners snapshot before switching to \(profile.name).", kind: .info)
        }

        do {
            let didChange = try dockStore.applyConfiguration(
                profile.configuration,
                restartDock: settings.restartDockOnChange
            )
            let previouslyActive = activeProfileID
            let previousLabel = activeMatchLabel
            activeProfileID = profile.id
            activeMatchedApp = matchedApp
            activeMatchLabel = matchLabel
            currentSystemCorners = dockStore.readConfiguration()

            if didChange || previouslyActive != profile.id || previousLabel != matchLabel {
                appendLog(
                    "Applied profile \"\(profile.name)\" for \(matchLabel)\(didChange ? "" : " (already matching)").",
                    kind: .switched
                )
            }
        } catch {
            lastError = error.localizedDescription
            appendLog("Error applying \(profile.name): \(error.localizedDescription)", kind: .warning)
        }
    }

    private func revertToBaselineIfNeeded(reason: String) {
        switch settings.restoreMode {
        case .restoreSnapshot:
            guard let snapshot = originalSnapshot else {
                activeProfileID = nil
                activeMatchedApp = nil
                activeMatchLabel = nil
                currentSystemCorners = dockStore.readConfiguration()
                return
            }

            do {
                let didChange = try dockStore.restoreSnapshot(
                    snapshot,
                    restartDock: settings.restartDockOnChange
                )
                originalSnapshot = nil
                activeProfileID = nil
                activeMatchedApp = nil
                activeMatchLabel = nil
                persistState()
                currentSystemCorners = dockStore.readConfiguration()
                appendLog(
                    "Restored original Hot Corners (\(reason))\(didChange ? "" : " — already matching").",
                    kind: .restored
                )
            } catch {
                lastError = error.localizedDescription
                appendLog("Error restoring original Hot Corners: \(error.localizedDescription)", kind: .warning)
            }

        case .customFallback:
            let wasInProfile = activeProfileID != nil || originalSnapshot != nil
            do {
                let didChange = try dockStore.applyConfiguration(
                    settings.customFallbackConfiguration,
                    restartDock: settings.restartDockOnChange
                )
                originalSnapshot = nil
                activeProfileID = nil
                activeMatchedApp = nil
                activeMatchLabel = nil
                persistState()
                currentSystemCorners = dockStore.readConfiguration()

                if didChange || wasInProfile {
                    appendLog("Applied custom fallback Hot Corners (\(reason)).", kind: .restored)
                }
            } catch {
                lastError = error.localizedDescription
                appendLog("Error applying custom fallback: \(error.localizedDescription)", kind: .warning)
            }
        }
    }

    // MARK: - User Actions

    func setMonitoringEnabled(_ enabled: Bool) {
        settings.isMonitoringEnabled = enabled
        if enabled {
            appendLog("Resumed active-window monitoring.", kind: .info)
            evaluateNow(reason: "Monitoring resumed")
        } else {
            debounceTask?.cancel()
            appendLog("Paused active-window monitoring.", kind: .info)
            revertToBaselineIfNeeded(reason: "Monitoring paused")
        }
    }

    func setWineRuleEnabled(_ enabled: Bool) {
        settings.wineRuleEnabled = enabled
        if enabled && settings.wineProfileID == nil {
            settings.wineProfileID = profiles.first?.id
        }
        appendLog(enabled ? "Enabled global Wine / CrossOver / NotProton rule." : "Disabled global Wine rule.", kind: .info)
        evaluateNow(reason: "Global Wine rule updated")
    }

    func setWineProfileID(_ id: UUID?) {
        settings.wineProfileID = id
        evaluateNow(reason: "Global Wine profile changed")
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLoginStatus = launchAtLogin.status
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        lastError = nil
        do {
            try launchAtLogin.setEnabled(enabled)
            launchAtLoginStatus = launchAtLogin.status
            appendLog(
                enabled ? "Enabled Launch at Login (auto-start on reboot)." : "Disabled Launch at Login.",
                kind: .info
            )
        } catch {
            launchAtLoginStatus = launchAtLogin.status
            lastError = "Failed to update Launch at Login: \(error.localizedDescription)"
            appendLog("Launch at Login update failed: \(error.localizedDescription)", kind: .warning)
        }
    }

    func openLoginItemsSettings() {
        launchAtLogin.openLoginItemsSettings()
    }

    func restoreOriginalNow() {
        lastError = nil
        if let snapshot = originalSnapshot {
            do {
                try dockStore.restoreSnapshot(snapshot, restartDock: settings.restartDockOnChange)
                originalSnapshot = nil
                activeProfileID = nil
                activeMatchedApp = nil
                activeMatchLabel = nil
                persistState()
                currentSystemCorners = dockStore.readConfiguration()
                appendLog("Manually restored original Hot Corners snapshot.", kind: .restored)
            } catch {
                lastError = error.localizedDescription
                appendLog("Manual restore failed: \(error.localizedDescription)", kind: .warning)
            }
        } else if settings.restoreMode == .customFallback {
            do {
                try dockStore.applyConfiguration(
                    settings.customFallbackConfiguration,
                    restartDock: settings.restartDockOnChange
                )
                activeProfileID = nil
                activeMatchedApp = nil
                activeMatchLabel = nil
                currentSystemCorners = dockStore.readConfiguration()
                appendLog("Manually applied custom fallback Hot Corners.", kind: .restored)
            } catch {
                lastError = error.localizedDescription
                appendLog("Manual fallback failed: \(error.localizedDescription)", kind: .warning)
            }
        }
    }

    func applyProfileNow(_ profile: HotCornerProfile) {
        lastError = nil
        if originalSnapshot == nil && settings.restoreMode == .restoreSnapshot {
            originalSnapshot = dockStore.readSnapshot()
            persistState()
        }
        do {
            try dockStore.applyConfiguration(profile.configuration, restartDock: settings.restartDockOnChange)
            activeProfileID = profile.id
            activeMatchLabel = "Manual Preview"
            currentSystemCorners = dockStore.readConfiguration()
            appendLog("Manually previewed profile \"\(profile.name)\".", kind: .switched)
        } catch {
            lastError = error.localizedDescription
            appendLog("Failed to apply profile: \(error.localizedDescription)", kind: .warning)
        }
    }

    func restartDockNow() {
        lastError = nil
        do {
            try dockStore.restartDock()
            currentSystemCorners = dockStore.readConfiguration()
            appendLog("Restarted Dock manually.", kind: .info)
        } catch {
            lastError = error.localizedDescription
            appendLog("Failed to restart Dock: \(error.localizedDescription)", kind: .warning)
        }
    }

    func handleAppWillTerminate() {
        debounceTask?.cancel()
        guard settings.restoreOnQuit else { return }
        if activeProfileID != nil || originalSnapshot != nil {
            revertToBaselineIfNeeded(reason: "App quitting")
        }
    }

    // MARK: - Profile Management

    @discardableResult
    func addProfile(
        name: String = "New Profile",
        iconName: String = "rectangle.3.group",
        configuration: HotCornerConfiguration = .allDisabled
    ) -> HotCornerProfile {
        let profile = HotCornerProfile(name: name, iconName: iconName, configuration: configuration)
        profiles.append(profile)
        appendLog("Created profile \"\(name)\".", kind: .info)
        return profile
    }

    @discardableResult
    func duplicateProfile(_ profile: HotCornerProfile) -> HotCornerProfile {
        let copy = HotCornerProfile(
            name: "\(profile.name) Copy",
            iconName: profile.iconName,
            configuration: profile.configuration
        )
        profiles.append(copy)
        appendLog("Duplicated profile \"\(profile.name)\".", kind: .info)
        return copy
    }

    func updateProfile(_ updated: HotCornerProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == updated.id }) else { return }
        profiles[index] = updated
        if activeProfileID == updated.id {
            evaluateNow(reason: "Active profile edited")
        }
    }

    func deleteProfile(id: UUID) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
        let fallbackID = profiles[0].id
        for idx in watchedApps.indices where watchedApps[idx].profileID == id {
            watchedApps[idx].profileID = fallbackID
        }
        if settings.wineProfileID == id {
            settings.wineProfileID = fallbackID
        }
        evaluateNow(reason: "Profile deleted")
    }

    // MARK: - Watched App Management

    func watchedApp(for matchIdentifier: String) -> WatchedApp? {
        watchedApps.first {
            $0.bundleIdentifier.caseInsensitiveCompare(matchIdentifier) == .orderedSame
        }
    }

    func watchedApp(forRunningApp app: RunningAppInfo) -> WatchedApp? {
        if let direct = watchedApp(for: app.matchIdentifier) {
            return direct
        }
        if let bundleID = app.bundleIdentifier, let byBundle = watchedApp(for: bundleID) {
            return byBundle
        }
        if let exe = app.wineExecutableName {
            return watchedApp(for: WineProcessClassifier.wineMatchIdentifier(forExeName: exe))
        }
        return nil
    }

    func addOrAssignWatchedApp(
        bundleIdentifier: String,
        displayName: String,
        bundlePath: String?,
        profileID: UUID,
        isWineApp: Bool = false
    ) {
        if let index = watchedApps.firstIndex(where: {
            $0.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
        }) {
            watchedApps[index].profileID = profileID
            watchedApps[index].isEnabled = true
            watchedApps[index].displayName = displayName
            watchedApps[index].isWineApp = isWineApp
            if let bundlePath {
                watchedApps[index].bundlePath = bundlePath
            }
            appendLog("Updated watched app \"\(displayName)\".", kind: .info)
        } else {
            let entry = WatchedApp(
                bundleIdentifier: bundleIdentifier,
                displayName: displayName,
                bundlePath: bundlePath,
                profileID: profileID,
                isEnabled: true,
                isWineApp: isWineApp
            )
            watchedApps.append(entry)
            appendLog("Added \"\(displayName)\" to watched apps.", kind: .info)
        }
        evaluateNow(reason: "Watched apps updated")
    }

    func addWatchedApp(fromRunningApp app: RunningAppInfo, profileID: UUID) {
        addOrAssignWatchedApp(
            bundleIdentifier: app.matchIdentifier,
            displayName: app.localizedName,
            bundlePath: app.bundlePath,
            profileID: profileID,
            isWineApp: app.isWine
        )
    }

    func addWatchedWineExecutable(exeName: String, profileID: UUID) -> Bool {
        let trimmed = exeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let normalizedName = trimmed.lowercased().hasSuffix(".exe") ? trimmed : "\(trimmed).exe"
        let matchID = WineProcessClassifier.wineMatchIdentifier(forExeName: normalizedName)
        addOrAssignWatchedApp(
            bundleIdentifier: matchID,
            displayName: normalizedName,
            bundlePath: nil,
            profileID: profileID,
            isWineApp: true
        )
        return true
    }

    func addWatchedApp(fromAppBundleURL url: URL, profileID: UUID) -> Bool {
        if url.pathExtension.lowercased() == "exe" {
            let exeName = url.lastPathComponent
            let matchID = WineProcessClassifier.wineMatchIdentifier(forExeName: exeName)
            addOrAssignWatchedApp(
                bundleIdentifier: matchID,
                displayName: exeName,
                bundlePath: nil,
                profileID: profileID,
                isWineApp: true
            )
            return true
        }

        guard let bundle = Bundle(url: url),
              let bundleID = bundle.bundleIdentifier,
              !bundleID.isEmpty else {
            lastError = "Selected item is not a valid macOS .app bundle or Windows .exe executable."
            return false
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent

        addOrAssignWatchedApp(
            bundleIdentifier: bundleID,
            displayName: name,
            bundlePath: url.path,
            profileID: profileID,
            isWineApp: bundleID.lowercased().hasPrefix("com.codeweavers.crossover.")
                || bundleID.lowercased().hasPrefix("com.wineskin.")
        )
        return true
    }

    func updateWatchedApp(_ app: WatchedApp) {
        guard let index = watchedApps.firstIndex(where: { $0.id == app.id }) else { return }
        watchedApps[index] = app
        evaluateNow(reason: "Watched app updated")
    }

    func removeWatchedApp(id: UUID) {
        watchedApps.removeAll { $0.id == id }
        evaluateNow(reason: "Watched app removed")
    }

    // MARK: - Helpers

    func appIcon(for bundlePath: String?, bundleIdentifier: String?, executablePath: String? = nil) -> NSImage {
        workspace.icon(forBundlePath: bundlePath, bundleIdentifier: bundleIdentifier, executablePath: executablePath)
    }

    func updateCustomFallback(_ config: HotCornerConfiguration) {
        settings.customFallbackConfiguration = config
        if settings.restoreMode == .customFallback && activeProfileID == nil && settings.isMonitoringEnabled {
            evaluateNow(reason: "Custom fallback updated")
        }
    }

    func updateRestoreMode(_ mode: RestoreMode) {
        settings.restoreMode = mode
        evaluateNow(reason: "Restore mode changed")
    }

    private func persistState() {
        guard !isBootstrapping else { return }
        let state = PersistedAppState(
            profiles: profiles,
            watchedApps: watchedApps,
            settings: settings,
            pendingOriginalSnapshot: originalSnapshot
        )
        persistence.save(state)
    }

    private func appendLog(_ message: String, kind: ActivityLogEntry.Kind) {
        let entry = ActivityLogEntry(message: message, kind: kind)
        activityLog.insert(entry, at: 0)
        if activityLog.count > 100 {
            activityLog.removeLast(activityLog.count - 100)
        }
    }

    func isSelfApp(_ matchIdentifier: String) -> Bool {
        matchIdentifier.caseInsensitiveCompare(selfBundleIdentifier) == .orderedSame
    }
}
