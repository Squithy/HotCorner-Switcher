import AppKit
import XCTest
@testable import HotCornerSwitcher

final class MockHotCornerStore: HotCornerStore {
    var snapshot: RawDockHotCornerSnapshot
    var applyCalls: [(HotCornerConfiguration, Bool)] = []
    var restoreCalls: [(RawDockHotCornerSnapshot, Bool)] = []
    var restartCalls = 0

    init(snapshot: RawDockHotCornerSnapshot) {
        self.snapshot = snapshot
    }

    func readSnapshot() -> RawDockHotCornerSnapshot {
        snapshot
    }

    func readConfiguration() -> HotCornerConfiguration {
        snapshot.configuration
    }

    func applyConfiguration(_ configuration: HotCornerConfiguration, restartDock: Bool) throws -> Bool {
        applyCalls.append((configuration, restartDock))
        if snapshot.configuration.isEquivalent(to: configuration) {
            return false
        }
        snapshot = RawDockHotCornerSnapshot(
            topLeft: .init(cornerValue: configuration.topLeft.normalizedActionCode, modifierValue: configuration.topLeft.modifiersRaw),
            topRight: .init(cornerValue: configuration.topRight.normalizedActionCode, modifierValue: configuration.topRight.modifiersRaw),
            bottomLeft: .init(cornerValue: configuration.bottomLeft.normalizedActionCode, modifierValue: configuration.bottomLeft.modifiersRaw),
            bottomRight: .init(cornerValue: configuration.bottomRight.normalizedActionCode, modifierValue: configuration.bottomRight.modifiersRaw),
            capturedAt: Date()
        )
        if restartDock { restartCalls += 1 }
        return true
    }

    func restoreSnapshot(_ snapshot: RawDockHotCornerSnapshot, restartDock: Bool) throws -> Bool {
        restoreCalls.append((snapshot, restartDock))
        if self.snapshot.configuration.isEquivalent(to: snapshot.configuration) {
            return false
        }
        self.snapshot = snapshot
        if restartDock { restartCalls += 1 }
        return true
    }

    func restartDock() throws {
        restartCalls += 1
    }
}

final class MockWorkspaceProvider: WorkspaceProviding {
    var onWorkspaceChange: (() -> Void)?
    var frontmost: RunningAppInfo?
    var apps: [RunningAppInfo] = []

    func currentFrontmostApp() -> RunningAppInfo? { frontmost }
    func runningUserApps() -> [RunningAppInfo] { apps }
    func icon(forBundlePath path: String?, bundleIdentifier: String?, executablePath: String?) -> NSImage { NSImage() }

    func activate(_ app: RunningAppInfo?) {
        frontmost = app
        if let app {
            apps = apps.map {
                RunningAppInfo(
                    processIdentifier: $0.processIdentifier,
                    bundleIdentifier: $0.bundleIdentifier,
                    matchIdentifier: $0.matchIdentifier,
                    localizedName: $0.localizedName,
                    bundlePath: $0.bundlePath,
                    executablePath: $0.executablePath,
                    wineExecutableName: $0.wineExecutableName,
                    isWine: $0.isWine,
                    isActive: $0.matchIdentifier == app.matchIdentifier && $0.processIdentifier == app.processIdentifier
                )
            }
        }
        onWorkspaceChange?()
    }
}

final class InMemoryPersistence: StatePersisting {
    var state: PersistedAppState

    init(state: PersistedAppState) {
        self.state = state
    }

    func load() -> PersistedAppState { state }
    func save(_ state: PersistedAppState) { self.state = state }
}

final class MockLaunchAtLoginService: LaunchAtLoginProviding {
    var status: LaunchAtLoginStatus = .notRegistered
    var shouldThrowOnUpdate = false
    var openedSettingsCount = 0

    func setEnabled(_ enabled: Bool) throws {
        if shouldThrowOnUpdate {
            throw NSError(domain: "LaunchAtLoginTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Approval failed"])
        }
        status = enabled ? .enabled : .notRegistered
    }

    func openLoginItemsSettings() {
        openedSettingsCount += 1
    }
}

@MainActor
final class HotCornerSwitcherTests: XCTestCase {
    private func makeBaselineSnapshot() -> RawDockHotCornerSnapshot {
        RawDockHotCornerSnapshot(
            topLeft: .init(cornerValue: HotCornerAction.missionControl.rawValue, modifierValue: 0),
            topRight: .init(cornerValue: nil, modifierValue: nil),
            bottomLeft: .init(cornerValue: HotCornerAction.desktop.rawValue, modifierValue: HotCornerModifiers.command.rawValue),
            bottomRight: .init(cornerValue: HotCornerAction.quickNote.rawValue, modifierValue: 0),
            capturedAt: Date(timeIntervalSince1970: 1_000)
        )
    }

    func testActiveWindowSwitchAppliesProfileAndRestoresOriginalSnapshot() {
        let initialSnapshot = makeBaselineSnapshot()
        let dock = MockHotCornerStore(snapshot: initialSnapshot)
        let workspace = MockWorkspaceProvider()

        let finder = RunningAppInfo(processIdentifier: 10, bundleIdentifier: "com.apple.finder", localizedName: "Finder", isActive: true)
        let game = RunningAppInfo(processIdentifier: 20, bundleIdentifier: "com.example.game", localizedName: "Game", isActive: false)
        workspace.apps = [finder, game]
        workspace.frontmost = finder

        let gamingProfile = HotCornerProfile(name: "Off", configuration: .allDisabled)
        var settings = AppSettings()
        settings.switchDebounceMilliseconds = 0
        settings.restoreMode = .restoreSnapshot

        let persistence = InMemoryPersistence(state: PersistedAppState(
            profiles: [gamingProfile],
            watchedApps: [WatchedApp(bundleIdentifier: "com.example.game", displayName: "Game", profileID: gamingProfile.id)],
            settings: settings,
            pendingOriginalSnapshot: nil
        ))

        let vm = SwitcherViewModel(dockStore: dock, workspace: workspace, persistence: persistence)

        XCTAssertNil(vm.activeProfileID)
        XCTAssertNil(vm.originalSnapshot)
        XCTAssertEqual(vm.currentSystemCorners, initialSnapshot.configuration)

        workspace.activate(game)
        XCTAssertEqual(vm.activeProfileID, gamingProfile.id)
        XCTAssertNotNil(vm.originalSnapshot)
        XCTAssertEqual(vm.currentSystemCorners, .allDisabled)
        XCTAssertEqual(dock.restartCalls, 1)

        workspace.activate(finder)
        XCTAssertNil(vm.activeProfileID)
        XCTAssertNil(vm.originalSnapshot)
        XCTAssertEqual(dock.snapshot, initialSnapshot)
        XCTAssertEqual(vm.currentSystemCorners, initialSnapshot.configuration)
        XCTAssertEqual(dock.restartCalls, 2)
    }

    func testSwitchingDirectlyBetweenTwoWatchedAppsPreservesTrueOriginalSnapshot() {
        let initialSnapshot = makeBaselineSnapshot()
        let dock = MockHotCornerStore(snapshot: initialSnapshot)
        let workspace = MockWorkspaceProvider()

        let finder = RunningAppInfo(processIdentifier: 10, bundleIdentifier: "com.apple.finder", localizedName: "Finder", isActive: true)
        let appA = RunningAppInfo(processIdentifier: 20, bundleIdentifier: "com.example.a", localizedName: "App A", isActive: false)
        let appB = RunningAppInfo(processIdentifier: 30, bundleIdentifier: "com.example.b", localizedName: "App B", isActive: false)
        workspace.apps = [finder, appA, appB]
        workspace.frontmost = finder

        let profileA = HotCornerProfile(name: "A", configuration: .allDisabled)
        let profileB = HotCornerProfile(
            name: "B",
            configuration: HotCornerConfiguration(
                topLeft: CornerSpec(action: .lockScreen, modifiers: .option),
                topRight: .disabled,
                bottomLeft: .disabled,
                bottomRight: .disabled
            )
        )

        var settings = AppSettings()
        settings.switchDebounceMilliseconds = 0
        settings.restoreMode = .restoreSnapshot

        let persistence = InMemoryPersistence(state: PersistedAppState(
            profiles: [profileA, profileB],
            watchedApps: [
                WatchedApp(bundleIdentifier: "com.example.a", displayName: "App A", profileID: profileA.id),
                WatchedApp(bundleIdentifier: "com.example.b", displayName: "App B", profileID: profileB.id)
            ],
            settings: settings,
            pendingOriginalSnapshot: nil
        ))

        let vm = SwitcherViewModel(dockStore: dock, workspace: workspace, persistence: persistence)

        workspace.activate(appA)
        XCTAssertEqual(vm.activeProfileID, profileA.id)
        XCTAssertEqual(vm.originalSnapshot?.configuration, initialSnapshot.configuration)

        workspace.activate(appB)
        XCTAssertEqual(vm.activeProfileID, profileB.id)
        XCTAssertEqual(vm.originalSnapshot?.configuration, initialSnapshot.configuration)
        XCTAssertEqual(vm.currentSystemCorners, profileB.configuration)

        workspace.activate(finder)
        XCTAssertNil(vm.activeProfileID)
        XCTAssertEqual(vm.currentSystemCorners, initialSnapshot.configuration)
    }

    func testCustomFallbackModeAppliesChosenFallbackInsteadOfSnapshot() {
        let initialSnapshot = makeBaselineSnapshot()
        let dock = MockHotCornerStore(snapshot: initialSnapshot)
        let workspace = MockWorkspaceProvider()

        let safari = RunningAppInfo(processIdentifier: 10, bundleIdentifier: "com.apple.Safari", localizedName: "Safari", isActive: false)
        let game = RunningAppInfo(processIdentifier: 20, bundleIdentifier: "com.example.game", localizedName: "Game", isActive: true)
        workspace.apps = [safari, game]
        workspace.frontmost = game

        let gameProfile = HotCornerProfile(name: "Off", configuration: .allDisabled)
        let fallback = HotCornerConfiguration(
            topLeft: CornerSpec(action: .launchpad),
            topRight: CornerSpec(action: .notificationCenter),
            bottomLeft: .disabled,
            bottomRight: .disabled
        )

        var settings = AppSettings()
        settings.switchDebounceMilliseconds = 0
        settings.restoreMode = .customFallback
        settings.customFallbackConfiguration = fallback

        let persistence = InMemoryPersistence(state: PersistedAppState(
            profiles: [gameProfile],
            watchedApps: [WatchedApp(bundleIdentifier: "com.example.game", displayName: "Game", profileID: gameProfile.id)],
            settings: settings,
            pendingOriginalSnapshot: nil
        ))

        let vm = SwitcherViewModel(dockStore: dock, workspace: workspace, persistence: persistence)
        XCTAssertEqual(vm.currentSystemCorners, .allDisabled)

        workspace.activate(safari)
        XCTAssertNil(vm.activeProfileID)
        XCTAssertEqual(vm.currentSystemCorners, fallback)
    }

    func testPausingMonitoringRestoresOriginalCorners() {
        let initialSnapshot = makeBaselineSnapshot()
        let dock = MockHotCornerStore(snapshot: initialSnapshot)
        let workspace = MockWorkspaceProvider()

        let game = RunningAppInfo(processIdentifier: 20, bundleIdentifier: "com.example.game", localizedName: "Game", isActive: true)
        workspace.apps = [game]
        workspace.frontmost = game

        let gameProfile = HotCornerProfile(name: "Off", configuration: .allDisabled)
        var settings = AppSettings()
        settings.switchDebounceMilliseconds = 0

        let persistence = InMemoryPersistence(state: PersistedAppState(
            profiles: [gameProfile],
            watchedApps: [WatchedApp(bundleIdentifier: "com.example.game", displayName: "Game", profileID: gameProfile.id)],
            settings: settings,
            pendingOriginalSnapshot: nil
        ))

        let vm = SwitcherViewModel(dockStore: dock, workspace: workspace, persistence: persistence)
        XCTAssertEqual(vm.currentSystemCorners, .allDisabled)

        vm.setMonitoringEnabled(false)
        XCTAssertNil(vm.activeProfileID)
        XCTAssertEqual(vm.currentSystemCorners, initialSnapshot.configuration)

        vm.setMonitoringEnabled(true)
        XCTAssertEqual(vm.activeProfileID, gameProfile.id)
        XCTAssertEqual(vm.currentSystemCorners, .allDisabled)
    }

    func testCornerSpecEquivalenceTreatsZeroAndOneAsDisabled() {
        let zero = CornerSpec(actionCode: 0, modifiersRaw: HotCornerModifiers.command.rawValue)
        let one = CornerSpec(actionCode: 1, modifiersRaw: 0)
        XCTAssertTrue(zero.isEquivalent(to: one))
        XCTAssertTrue(zero.isDisabled)
    }

    // MARK: - Wine / CrossOver / NotProton Tests

    func testWineProcessClassifierDetectsNotProtonAndCrossOverExecutables() {
        let notProtonGame = WineProcessClassifier.classify(
            processIdentifier: 501,
            bundleIdentifier: nil,
            localizedName: "wine64-preloader",
            executablePath: "/Users/test/Library/Application Support/notproton/runners/crossover-26.3/lib/wine/x86_64-unix/wine64-preloader",
            arguments: [
                "Z:\\Users\\test\\Library\\Application Support\\Steam\\steamapps\\common\\Elden Ring\\Game\\eldenring.exe",
                "-windowed"
            ]
        )

        XCTAssertTrue(notProtonGame.isWine)
        XCTAssertFalse(notProtonGame.isBackgroundHelper)
        XCTAssertEqual(notProtonGame.wineExecutableName, "eldenring.exe")
        XCTAssertEqual(notProtonGame.matchIdentifier, "wine-exe:eldenring.exe")
        XCTAssertEqual(notProtonGame.displayName, "eldenring.exe")

        // Native Steam / NotProton / CrossOver manager apps should NOT be misclassified as Wine games
        let steamUI = WineProcessClassifier.classify(
            processIdentifier: 502,
            bundleIdentifier: "com.valvesoftware.steam",
            localizedName: "Steam",
            executablePath: "/Applications/Steam.app/Contents/MacOS/steam_osx",
            arguments: ["/Applications/Steam.app/Contents/MacOS/steam_osx"]
        )
        XCTAssertFalse(steamUI.isWine)
        XCTAssertEqual(steamUI.matchIdentifier, "com.valvesoftware.steam")

        // Background Wine daemon should be flagged as background helper
        let services = WineProcessClassifier.classify(
            processIdentifier: 503,
            bundleIdentifier: nil,
            localizedName: nil,
            executablePath: "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin/wineloader",
            arguments: ["C:\\windows\\system32\\services.exe"]
        )
        XCTAssertTrue(services.isWine)
        XCTAssertTrue(services.isBackgroundHelper)
    }

    func testGlobalWineRuleAndIndividualWineOverride() {
        let initialSnapshot = makeBaselineSnapshot()
        let dock = MockHotCornerStore(snapshot: initialSnapshot)
        let workspace = MockWorkspaceProvider()

        let finder = RunningAppInfo(processIdentifier: 10, bundleIdentifier: "com.apple.finder", localizedName: "Finder", isActive: true)
        let genericWineGame = RunningAppInfo(
            processIdentifier: 200,
            bundleIdentifier: nil,
            matchIdentifier: "wine-exe:witcher3.exe",
            localizedName: "witcher3.exe",
            wineExecutableName: "witcher3.exe",
            isWine: true,
            isActive: false
        )
        let customWineGame = RunningAppInfo(
            processIdentifier: 201,
            bundleIdentifier: nil,
            matchIdentifier: "wine-exe:notepad++.exe",
            localizedName: "notepad++.exe",
            wineExecutableName: "notepad++.exe",
            isWine: true,
            isActive: false
        )
        workspace.apps = [finder, genericWineGame, customWineGame]
        workspace.frontmost = finder

        let globalWineProfile = HotCornerProfile(name: "All Corners Off", configuration: .allDisabled)
        let specificWineProfile = HotCornerProfile(
            name: "Custom Wine",
            configuration: HotCornerConfiguration(
                topLeft: CornerSpec(action: .missionControl),
                topRight: .disabled,
                bottomLeft: .disabled,
                bottomRight: .disabled
            )
        )

        var settings = AppSettings()
        settings.switchDebounceMilliseconds = 0
        settings.wineRuleEnabled = true
        settings.wineProfileID = globalWineProfile.id

        let persistence = InMemoryPersistence(state: PersistedAppState(
            profiles: [globalWineProfile, specificWineProfile],
            watchedApps: [
                WatchedApp(
                    bundleIdentifier: "wine-exe:notepad++.exe",
                    displayName: "notepad++.exe",
                    profileID: specificWineProfile.id,
                    isEnabled: true,
                    isWineApp: true
                )
            ],
            settings: settings,
            pendingOriginalSnapshot: nil
        ))

        let vm = SwitcherViewModel(dockStore: dock, workspace: workspace, persistence: persistence)
        XCTAssertNil(vm.activeProfileID)

        // Switching to an unlisted Wine game uses the Global Wine Rule
        workspace.activate(genericWineGame)
        XCTAssertEqual(vm.activeProfileID, globalWineProfile.id)
        XCTAssertEqual(vm.currentSystemCorners, .allDisabled)

        // Switching to a specifically watched .exe overrides the Global Wine Rule
        workspace.activate(customWineGame)
        XCTAssertEqual(vm.activeProfileID, specificWineProfile.id)
        XCTAssertEqual(vm.currentSystemCorners, specificWineProfile.configuration)

        // Returning to Finder restores the original snapshot
        workspace.activate(finder)
        XCTAssertNil(vm.activeProfileID)
        XCTAssertEqual(vm.currentSystemCorners, initialSnapshot.configuration)
    }

    func testLaunchAtLoginToggleUpdatesStatusAndHandlesErrors() {
        let dock = MockHotCornerStore(snapshot: makeBaselineSnapshot())
        let workspace = MockWorkspaceProvider()
        let persistence = InMemoryPersistence(state: .defaultState())
        let launchAtLogin = MockLaunchAtLoginService()

        let vm = SwitcherViewModel(
            dockStore: dock,
            workspace: workspace,
            persistence: persistence,
            launchAtLogin: launchAtLogin
        )

        XCTAssertEqual(vm.launchAtLoginStatus, .notRegistered)

        vm.setLaunchAtLogin(true)
        XCTAssertEqual(vm.launchAtLoginStatus, .enabled)
        XCTAssertNil(vm.lastError)

        vm.setLaunchAtLogin(false)
        XCTAssertEqual(vm.launchAtLoginStatus, .notRegistered)

        launchAtLogin.shouldThrowOnUpdate = true
        vm.setLaunchAtLogin(true)
        XCTAssertEqual(vm.launchAtLoginStatus, .notRegistered)
        XCTAssertNotNil(vm.lastError)

        vm.openLoginItemsSettings()
        XCTAssertEqual(launchAtLogin.openedSettingsCount, 1)
    }
}
