import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsWindowView: View {
    @ObservedObject var viewModel: SwitcherViewModel

    enum Tab: String, CaseIterable, Identifiable {
        case live = "Live & Running"
        case profiles = "Profiles"
        case apps = "Watched Apps"
        case restore = "Restore & Behavior"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .live: return "display"
            case .profiles: return "square.grid.2x2"
            case .apps: return "app.badge.checkmark"
            case .restore: return "arrow.uturn.backward.circle"
            }
        }
    }

    @State private var selectedTab: Tab = .live

    var body: some View {
        NavigationSplitView {
            List(Tab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 185, ideal: 205)
            .safeAreaInset(edge: .bottom) {
                sidebarFooter
            }
        } detail: {
            Group {
                switch selectedTab {
                case .live:
                    LiveStatusAndAppsView(viewModel: viewModel)
                case .profiles:
                    ProfilesEditorView(viewModel: viewModel)
                case .apps:
                    WatchedAppsView(viewModel: viewModel)
                case .restore:
                    RestoreAndBehaviorView(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 780, minHeight: 540)
        .onAppear {
            viewModel.refreshSystemCorners()
            viewModel.refreshWorkspaceSnapshot()
            viewModel.refreshLaunchAtLoginStatus()
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(viewModel.statusSummary)
                    .font(.caption)
                    .lineLimit(1)
                Spacer()
            }
            Toggle("Monitoring Active", isOn: Binding(
                get: { viewModel.settings.isMonitoringEnabled },
                set: { viewModel.setMonitoringEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(12)
    }

    private var statusColor: Color {
        if !viewModel.settings.isMonitoringEnabled { return .secondary }
        if viewModel.activeProfile != nil { return .green }
        return .blue
    }
}

// MARK: - Tab 1: Live Status & Running Apps

private struct LiveStatusAndAppsView: View {
    @ObservedObject var viewModel: SwitcherViewModel
    @State private var searchText = ""

    private var filteredApps: [RunningAppInfo] {
        let base = viewModel.runningApps
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return base
        }
        return base.filter {
            $0.localizedName.localizedCaseInsensitiveContains(searchText)
                || $0.matchIdentifier.localizedCaseInsensitiveContains(searchText)
                || ($0.wineExecutableName?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("System Hot Corners (com.apple.dock)")
                                    .font(.headline)
                                Text("Live values currently configured on macOS.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                viewModel.refreshSystemCorners()
                            } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }
                            Button {
                                viewModel.restartDockNow()
                            } label: {
                                Label("Reload Dock", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }

                        HotCornerGridView(
                            configuration: .constant(viewModel.currentSystemCorners),
                            isEditable: false,
                            compact: false
                        )

                        if let snapshot = viewModel.originalSnapshot {
                            HStack(spacing: 8) {
                                Image(systemName: "camera.circle.fill")
                                    .foregroundStyle(.orange)
                                Text("Pre-switch snapshot captured at \(snapshot.capturedAt.formatted(date: .omitted, time: .shortened)) and ready to restore.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Restore Snapshot Now") {
                                    viewModel.restoreOriginalNow()
                                }
                                .controlSize(.small)
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(6)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Running Applications (\(filteredApps.count))")
                                    .font(.headline)
                                Text("Includes native macOS apps and running Wine / CrossOver / NotProton executables.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                viewModel.refreshWorkspaceSnapshot()
                            } label: {
                                Label("Refresh Apps", systemImage: "arrow.clockwise")
                            }
                        }

                        TextField("Search running apps, .exe names, or bundle ID…", text: $searchText)
                            .textFieldStyle(.roundedBorder)

                        if filteredApps.isEmpty {
                            Text("No matching running applications.")
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 12)
                        } else {
                            LazyVStack(spacing: 6) {
                                ForEach(filteredApps) { app in
                                    RunningAppRow(app: app, viewModel: viewModel)
                                }
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .padding(20)
        }
        .navigationTitle("Live & Running")
    }
}

private struct RunningAppRow: View {
    let app: RunningAppInfo
    @ObservedObject var viewModel: SwitcherViewModel

    var body: some View {
        let watched = viewModel.watchedApp(forRunningApp: app)
        let assignedProfile = watched.flatMap { entry in
            viewModel.profiles.first(where: { $0.id == entry.profileID })
        }

        HStack(spacing: 10) {
            Image(nsImage: viewModel.appIcon(
                for: app.bundlePath,
                bundleIdentifier: app.bundleIdentifier,
                executablePath: app.executablePath
            ))
            .resizable()
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.localizedName)
                        .fontWeight(.medium)

                    if app.isActive {
                        Text("Active")
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.green.opacity(0.2)))
                            .foregroundStyle(.green)
                    }

                    if app.isWine {
                        Text("Wine")
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.purple.opacity(0.18)))
                            .foregroundStyle(.purple)
                    }

                    if viewModel.isSelfApp(app.matchIdentifier) {
                        Text("This App")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(app.matchIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let assignedProfile, let watched {
                Text(watched.isEnabled ? assignedProfile.name : "\(assignedProfile.name) (Paused)")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
            } else if app.isWine && viewModel.settings.wineRuleEnabled {
                Text("Global Wine Rule")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.purple.opacity(0.14)))
                    .foregroundStyle(.purple)
            }

            if !viewModel.isSelfApp(app.matchIdentifier) {
                Menu {
                    ForEach(viewModel.profiles) { profile in
                        Button {
                            viewModel.addWatchedApp(fromRunningApp: app, profileID: profile.id)
                        } label: {
                            HStack {
                                Text(profile.name)
                                if watched?.profileID == profile.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }

                    if let watched {
                        Divider()
                        Button("Remove from List", role: .destructive) {
                            viewModel.removeWatchedApp(id: watched.id)
                        }
                    }
                } label: {
                    Text(watched == nil ? "Add to Profile" : "Change Profile")
                }
                .menuStyle(.borderedButton)
                .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
    }
}

// MARK: - Tab 2: Profiles Editor

private struct ProfilesEditorView: View {
    @ObservedObject var viewModel: SwitcherViewModel
    @State private var selectedProfileID: UUID?

    private var selectedProfileIndex: Int? {
        if let selectedProfileID,
           let idx = viewModel.profiles.firstIndex(where: { $0.id == selectedProfileID }) {
            return idx
        }
        return viewModel.profiles.isEmpty ? nil : 0
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selectedProfileID) {
                    ForEach(viewModel.profiles) { profile in
                        HStack(spacing: 8) {
                            Image(systemName: profile.iconName)
                                .foregroundStyle(Color.accentColor)
                            Text(profile.name)
                                .lineLimit(1)
                            Spacer()
                            if viewModel.activeProfileID == profile.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .help("Currently active")
                            }
                        }
                        .tag(profile.id)
                    }
                }

                Divider()
                HStack(spacing: 6) {
                    Button {
                        let created = viewModel.addProfile(name: "Profile \(viewModel.profiles.count + 1)")
                        selectedProfileID = created.id
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("New Profile")

                    Button {
                        if let idx = selectedProfileIndex {
                            let copy = viewModel.duplicateProfile(viewModel.profiles[idx])
                            selectedProfileID = copy.id
                        }
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .disabled(selectedProfileIndex == nil)
                    .help("Duplicate Profile")

                    Button {
                        if let idx = selectedProfileIndex {
                            let idToDelete = viewModel.profiles[idx].id
                            viewModel.deleteProfile(id: idToDelete)
                            selectedProfileID = viewModel.profiles.first?.id
                        }
                    } label: {
                        Image(systemName: "minus")
                    }
                    .disabled(viewModel.profiles.count <= 1 || selectedProfileIndex == nil)
                    .help("Delete Profile")

                    Spacer()
                }
                .padding(8)
            }
            .frame(minWidth: 200, idealWidth: 220, maxWidth: 260)

            if let idx = selectedProfileIndex {
                profileDetail(profile: viewModel.profiles[idx])
            } else {
                Text("Select or create a profile.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Profiles")
        .onAppear {
            if selectedProfileID == nil {
                selectedProfileID = viewModel.profiles.first?.id
            }
        }
    }

    private func profileDetail(profile: HotCornerProfile) -> some View {
        let profileBinding = Binding<HotCornerProfile>(
            get: {
                viewModel.profiles.first(where: { $0.id == profile.id }) ?? profile
            },
            set: { updated in
                viewModel.updateProfile(updated)
            }
        )

        let assignedApps = viewModel.watchedApps.filter { $0.profileID == profile.id }

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Picker("Icon", selection: profileBinding.iconName) {
                        ForEach(HotCornerProfile.availableIcons, id: \.self) { icon in
                            Image(systemName: icon).tag(icon)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 64)

                    TextField("Profile Name", text: profileBinding.name)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3)

                    Spacer()

                    Button("Apply Now") {
                        viewModel.applyProfileNow(profileBinding.wrappedValue)
                    }
                    .help("Temporarily test this profile on macOS now")
                }

                HStack(spacing: 8) {
                    Button("Disable All 4 Corners") {
                        var copy = profileBinding.wrappedValue
                        copy.configuration = .allDisabled
                        profileBinding.wrappedValue = copy
                    }
                    Button("Import Current System Corners") {
                        viewModel.refreshSystemCorners()
                        var copy = profileBinding.wrappedValue
                        copy.configuration = viewModel.currentSystemCorners
                        profileBinding.wrappedValue = copy
                    }
                }
                .controlSize(.small)

                HotCornerGridView(
                    configuration: profileBinding.configuration,
                    isEditable: true
                )

                GroupBox("Apps Using This Profile (\(assignedApps.count))") {
                    if assignedApps.isEmpty {
                        Text("No apps assigned yet. Add apps in \"Live & Running\" or \"Watched Apps\".")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(assignedApps) { app in
                                HStack {
                                    Image(nsImage: viewModel.appIcon(for: app.bundlePath, bundleIdentifier: app.bundleIdentifier))
                                        .resizable()
                                        .frame(width: 20, height: 20)
                                    Text(app.displayName)
                                    Text("(\(app.bundleIdentifier))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                            }
                        }
                        .padding(6)
                    }
                }
            }
            .padding(20)
        }
    }
}

// MARK: - Tab 3: Watched Apps

private struct WatchedAppsView: View {
    @ObservedObject var viewModel: SwitcherViewModel
    @State private var showingExePrompt = false
    @State private var exeNameInput = ""

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Watched Applications")
                            .font(.headline)
                        Text("Supports native .app bundles as well as Wine, CrossOver, and NotProton .exe applications.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Menu {
                        let candidates = viewModel.runningApps.filter { app in
                            !viewModel.isSelfApp(app.matchIdentifier)
                        }
                        if candidates.isEmpty {
                            Text("No running apps available")
                        } else {
                            ForEach(candidates) { app in
                                Button(app.isWine ? "\(app.localizedName) [Wine]" : app.localizedName) {
                                    if let defaultProfile = viewModel.profiles.first {
                                        viewModel.addWatchedApp(fromRunningApp: app, profileID: defaultProfile.id)
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("Add Running App", systemImage: "plus.app")
                    }

                    Button {
                        showingExePrompt = true
                    } label: {
                        Label("Add .exe Name…", systemImage: "terminal")
                    }
                    .popover(isPresented: $showingExePrompt, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Add Windows / Wine Executable")
                                .font(.headline)
                            Text("Enter the .exe filename (e.g. eldenring.exe):")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("game.exe", text: $exeNameInput)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 240)
                            HStack {
                                Spacer()
                                Button("Cancel") {
                                    exeNameInput = ""
                                    showingExePrompt = false
                                }
                                Button("Add") {
                                    if let defaultProfile = viewModel.profiles.first,
                                       viewModel.addWatchedWineExecutable(exeName: exeNameInput, profileID: defaultProfile.id) {
                                        exeNameInput = ""
                                        showingExePrompt = false
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(exeNameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .padding(14)
                    }

                    Button {
                        chooseAppOrExe()
                    } label: {
                        Label("Choose .app / .exe…", systemImage: "folder")
                    }
                }

                GroupBox {
                    HStack(spacing: 12) {
                        Toggle(isOn: Binding(
                            get: { viewModel.settings.wineRuleEnabled },
                            set: { viewModel.setWineRuleEnabled($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("All Wine / CrossOver / NotProton Applications")
                                        .fontWeight(.medium)
                                    Text("Global Rule")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.purple.opacity(0.16)))
                                        .foregroundStyle(.purple)
                                }
                                Text("Applies automatically whenever any Windows app running via Wine, CrossOver, NotProton, or Whisky is the active window. Individual rules below take priority.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.checkbox)

                        Spacer()

                        Picker("Wine Profile", selection: Binding(
                            get: { viewModel.effectiveWineProfileID ?? UUID() },
                            set: { viewModel.setWineProfileID($0) }
                        )) {
                            ForEach(viewModel.profiles) { profile in
                                Text(profile.name).tag(profile.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                        .disabled(!viewModel.settings.wineRuleEnabled)
                    }
                    .padding(4)
                }
            }
            .padding(16)

            Divider()

            if viewModel.watchedApps.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "app.dashed")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No Individual Watched Applications Yet")
                        .font(.headline)
                    Text("Add a running app, pick a .app or .exe file, type a .exe name, or enable the global Wine rule above.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                List {
                    ForEach(viewModel.watchedApps) { entry in
                        WatchedAppRow(entry: entry, viewModel: viewModel)
                    }
                }
            }
        }
        .navigationTitle("Watched Apps")
    }

    private func chooseAppOrExe() {
        let panel = NSOpenPanel()
        var types: [UTType] = [.applicationBundle]
        if let exeType = UTType(filenameExtension: "exe") {
            types.append(exeType)
        }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add App"

        if panel.runModal() == .OK, let defaultProfile = viewModel.profiles.first {
            for url in panel.urls {
                _ = viewModel.addWatchedApp(fromAppBundleURL: url, profileID: defaultProfile.id)
            }
        }
    }
}

private struct WatchedAppRow: View {
    let entry: WatchedApp
    @ObservedObject var viewModel: SwitcherViewModel

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { entry.isEnabled },
                set: { enabled in
                    var updated = entry
                    updated.isEnabled = enabled
                    viewModel.updateWatchedApp(updated)
                }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)

            Image(nsImage: viewModel.appIcon(for: entry.bundlePath, bundleIdentifier: entry.bundleIdentifier))
                .resizable()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .fontWeight(.medium)
                        .foregroundStyle(entry.isEnabled ? .primary : .secondary)
                    if entry.isWineApp {
                        Text("Wine")
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.purple.opacity(0.18)))
                            .foregroundStyle(.purple)
                    }
                }
                Text(entry.bundleIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("Profile", selection: Binding(
                get: { entry.profileID },
                set: { newProfileID in
                    var updated = entry
                    updated.profileID = newProfileID
                    viewModel.updateWatchedApp(updated)
                }
            )) {
                ForEach(viewModel.profiles) { profile in
                    Text(profile.name).tag(profile.id)
                }
            }
            .labelsHidden()
            .frame(width: 200)

            Button(role: .destructive) {
                viewModel.removeWatchedApp(id: entry.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove \(entry.displayName)")
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Tab 4: Restore & Behavior

private struct RestoreAndBehaviorView: View {
    @ObservedObject var viewModel: SwitcherViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GroupBox("When Leaving a Watched App") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("Restore Mode", selection: Binding(
                            get: { viewModel.settings.restoreMode },
                            set: { viewModel.updateRestoreMode($0) }
                        )) {
                            ForEach(RestoreMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.radioGroup)

                        Text(viewModel.settings.restoreMode.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if viewModel.settings.restoreMode == .customFallback {
                            Divider()
                            HStack {
                                Text("Custom Fallback Hot Corners")
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                Spacer()
                                Button("Copy Current System Corners") {
                                    viewModel.refreshSystemCorners()
                                    viewModel.updateCustomFallback(viewModel.currentSystemCorners)
                                }
                                .controlSize(.small)
                            }

                            HotCornerGridView(
                                configuration: Binding(
                                    get: { viewModel.settings.customFallbackConfiguration },
                                    set: { viewModel.updateCustomFallback($0) }
                                ),
                                isEditable: true
                            )
                        } else if let snapshot = viewModel.originalSnapshot {
                            Divider()
                            Text("Currently Held Pre-Switch Snapshot")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            HotCornerGridView(
                                configuration: .constant(snapshot.configuration),
                                isEditable: false,
                                compact: true
                            )
                        }
                    }
                    .padding(8)
                }

                GroupBox("System & Dock Behavior") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Start automatically at login (on reboot)", isOn: Binding(
                            get: { viewModel.launchAtLoginStatus.isEnabled },
                            set: { viewModel.setLaunchAtLogin($0) }
                        ))
                        HStack(spacing: 8) {
                            Text(viewModel.launchAtLoginStatus.descriptionText)
                                .font(.caption)
                                .foregroundStyle(viewModel.launchAtLoginStatus == .requiresApproval ? .orange : .secondary)
                            Spacer()
                            if viewModel.launchAtLoginStatus == .requiresApproval || viewModel.launchAtLoginStatus == .unavailable {
                                Button("Open Login Items…") {
                                    viewModel.openLoginItemsSettings()
                                }
                                .controlSize(.small)
                            }
                        }

                        Divider()

                        Toggle("Automatically restart Dock when Hot Corners change", isOn: $viewModel.settings.restartDockOnChange)
                        Text("macOS caches Hot Corner preferences inside the Dock process. Relaunching Dock takes ~0.1s and is only triggered when corner values actually change.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Divider()

                        Toggle("Restore / revert Hot Corners when quitting app", isOn: $viewModel.settings.restoreOnQuit)

                        Divider()

                        HStack {
                            Text("Active-window switch debounce:")
                            Slider(
                                value: Binding(
                                    get: { Double(viewModel.settings.switchDebounceMilliseconds) },
                                    set: { viewModel.settings.switchDebounceMilliseconds = Int($0) }
                                ),
                                in: 0...500,
                                step: 50
                            )
                            Text("\(viewModel.settings.switchDebounceMilliseconds) ms")
                                .font(.caption.monospacedDigit())
                                .frame(width: 56, alignment: .trailing)
                        }
                        Text("Prevents unnecessary Dock reloads while rapidly cycling through windows with ⌘Tab.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                }

                GroupBox("Recent Activity Log") {
                    if viewModel.activityLog.isEmpty {
                        Text("No switching activity recorded yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(8)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(viewModel.activityLog.prefix(20)) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Text(entry.message)
                                        .font(.caption)
                                        .foregroundStyle(entry.kind == .warning ? .red : .primary)
                                    Spacer()
                                }
                            }
                        }
                        .padding(8)
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("Restore & Behavior")
    }
}
