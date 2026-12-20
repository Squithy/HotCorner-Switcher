import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var viewModel: SwitcherViewModel?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            viewModel?.handleAppWillTerminate()
        }
    }
}

@main
struct HotCornerSwitcherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel: SwitcherViewModel

    init() {
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if isRunningTests {
            let vm = SwitcherViewModel(
                dockStore: NoOpHotCornerStore(),
                workspace: NoOpWorkspaceProvider(),
                persistence: EphemeralPersistenceService(),
                launchAtLogin: NoOpLaunchAtLoginService()
            )
            _viewModel = StateObject(wrappedValue: vm)
        } else {
            let vm = SwitcherViewModel()
            _viewModel = StateObject(wrappedValue: vm)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(viewModel: viewModel)
                .onAppear {
                    appDelegate.viewModel = viewModel
                }
        } label: {
            Image(systemName: viewModel.menuBarSymbolName)
                .accessibilityLabel("Hot Corner Switcher")
        }
        .menuBarExtraStyle(.window)

        Window("Hot Corner Switcher", id: "settings") {
            SettingsWindowView(viewModel: viewModel)
                .onAppear {
                    appDelegate.viewModel = viewModel
                }
        }
        .defaultSize(width: 820, height: 580)
    }
}

private final class NoOpHotCornerStore: HotCornerStore {
    func readSnapshot() -> RawDockHotCornerSnapshot {
        RawDockHotCornerSnapshot(
            topLeft: .init(cornerValue: 1, modifierValue: 0),
            topRight: .init(cornerValue: 1, modifierValue: 0),
            bottomLeft: .init(cornerValue: 1, modifierValue: 0),
            bottomRight: .init(cornerValue: 1, modifierValue: 0),
            capturedAt: Date()
        )
    }
    func readConfiguration() -> HotCornerConfiguration { .allDisabled }
    func applyConfiguration(_ configuration: HotCornerConfiguration, restartDock: Bool) throws -> Bool { false }
    func restoreSnapshot(_ snapshot: RawDockHotCornerSnapshot, restartDock: Bool) throws -> Bool { false }
    func restartDock() throws {}
}

private final class NoOpWorkspaceProvider: WorkspaceProviding {
    var onWorkspaceChange: (() -> Void)?
    func currentFrontmostApp() -> RunningAppInfo? { nil }
    func runningUserApps() -> [RunningAppInfo] { [] }
    func icon(forBundlePath path: String?, bundleIdentifier: String?, executablePath: String?) -> NSImage { NSImage() }
}

private final class EphemeralPersistenceService: StatePersisting {
    private var state = PersistedAppState.defaultState()
    func load() -> PersistedAppState { state }
    func save(_ state: PersistedAppState) { self.state = state }
}

private final class NoOpLaunchAtLoginService: LaunchAtLoginProviding {
    var status: LaunchAtLoginStatus { .notRegistered }
    func setEnabled(_ enabled: Bool) throws {}
    func openLoginItemsSettings() {}
}
