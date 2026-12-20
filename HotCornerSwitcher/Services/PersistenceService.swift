import Foundation

struct PersistedAppState: Codable, Equatable {
    var profiles: [HotCornerProfile]
    var watchedApps: [WatchedApp]
    var settings: AppSettings
    var pendingOriginalSnapshot: RawDockHotCornerSnapshot?

    static func defaultState() -> PersistedAppState {
        let allDisabledProfile = HotCornerProfile(
            name: "All Corners Off (Focus / Gaming)",
            iconName: "gamecontroller",
            configuration: .allDisabled
        )
        let devProfile = HotCornerProfile(
            name: "Productivity",
            iconName: "hammer",
            configuration: HotCornerConfiguration(
                topLeft: CornerSpec(action: .missionControl),
                topRight: CornerSpec(action: .desktop),
                bottomLeft: CornerSpec(action: .disabled),
                bottomRight: CornerSpec(action: .quickNote)
            )
        )
        return PersistedAppState(
            profiles: [allDisabledProfile, devProfile],
            watchedApps: [],
            settings: AppSettings(),
            pendingOriginalSnapshot: nil
        )
    }
}

protocol StatePersisting {
    func load() -> PersistedAppState
    func save(_ state: PersistedAppState)
}

final class JSONPersistenceService: StatePersisting {
    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            let dir = appSupport.appendingPathComponent("HotCornerSwitcher", isDirectory: true)
            self.fileURL = dir.appendingPathComponent("state.json")
        }

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    func load() -> PersistedAppState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .defaultState()
        }
        do {
            let data = try Data(contentsOf: fileURL)
            return try decoder.decode(PersistedAppState.self, from: data)
        } catch {
            return .defaultState()
        }
    }

    func save(_ state: PersistedAppState) {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try encoder.encode(state)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Non-fatal persistence error; logged in memory by caller if needed.
        }
    }
}
