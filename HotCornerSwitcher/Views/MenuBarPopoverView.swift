import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: SwitcherViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            Divider()
            activeAppSection
            cornersSection

            if let error = viewModel.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            footerActions
        }
        .padding(14)
        .frame(width: 350)
        .onAppear {
            viewModel.refreshSystemCorners()
            viewModel.refreshWorkspaceSnapshot()
        }
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(systemName: viewModel.menuBarSymbolName)
                .font(.title3)
                .foregroundStyle(viewModel.settings.isMonitoringEnabled ? Color.accentColor : Color.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text("Hot Corner Switcher")
                    .font(.headline)
                Text(viewModel.statusSummary)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(viewModel.activeProfile != nil ? Color.accentColor : Color.secondary)
            }

            Spacer()

            Toggle("Monitor", isOn: Binding(
                get: { viewModel.settings.isMonitoringEnabled },
                set: { viewModel.setMonitoringEnabled($0) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .help("Pause or resume automatic Hot Corner switching")
        }
    }

    private var activeAppSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ACTIVE WINDOW")
                .font(.caption2)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)

            if let front = viewModel.frontmostApp {
                HStack(spacing: 10) {
                    Image(nsImage: viewModel.appIcon(
                        for: front.bundlePath,
                        bundleIdentifier: front.bundleIdentifier,
                        executablePath: front.executablePath
                    ))
                    .resizable()
                    .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(front.localizedName)
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .lineLimit(1)
                            if front.isWine {
                                Text("Wine")
                                    .font(.caption2)
                                    .fontWeight(.semibold)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.purple.opacity(0.18)))
                                    .foregroundStyle(.purple)
                            }
                        }
                        Text(front.matchIdentifier)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if !viewModel.isSelfApp(front.matchIdentifier) {
                        quickAssignMenu(for: front)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            } else {
                Text("No active application detected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func quickAssignMenu(for app: RunningAppInfo) -> some View {
        let existing = viewModel.watchedApp(forRunningApp: app)
        let coveredByGlobalWine = (existing == nil && app.isWine && viewModel.settings.wineRuleEnabled)
        Menu {
            ForEach(viewModel.profiles) { profile in
                Button {
                    viewModel.addWatchedApp(fromRunningApp: app, profileID: profile.id)
                } label: {
                    HStack {
                        Text(profile.name)
                        if existing?.profileID == profile.id && existing?.isEnabled == true {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }

            if let existing {
                Divider()
                Button("Remove from Watched Apps", role: .destructive) {
                    viewModel.removeWatchedApp(id: existing.id)
                }
            }
        } label: {
            Text(existing?.isEnabled == true ? "Watched" : (coveredByGlobalWine ? "Wine Rule" : "Add App"))
                .font(.caption)
        }
        .menuStyle(.borderedButton)
        .fixedSize()
    }

    private var cornersSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("CURRENT HOT CORNERS")
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                if viewModel.originalSnapshot != nil {
                    Text("Snapshot Saved")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

            HotCornerGridView(
                configuration: .constant(viewModel.currentSystemCorners),
                isEditable: false,
                compact: true
            )
        }
    }

    private var footerActions: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    viewModel.refreshSystemCorners()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }

                if viewModel.originalSnapshot != nil || viewModel.activeProfileID != nil {
                    Button {
                        viewModel.restoreOriginalNow()
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .controlSize(.small)

            HStack {
                Button {
                    openWindow(id: "settings")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Settings & Profiles…", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.borderedProminent)

                Spacer()

                Button("Quit") {
                    viewModel.handleAppWillTerminate()
                    NSApp.terminate(nil)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.regular)
        }
    }
}
