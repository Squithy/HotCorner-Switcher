import Foundation

enum HotCornerPosition: String, CaseIterable, Codable, Identifiable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }

    var shortLabel: String {
        switch self {
        case .topLeft: return "TL"
        case .topRight: return "TR"
        case .bottomLeft: return "BL"
        case .bottomRight: return "BR"
        }
    }

    var cornerKey: String {
        switch self {
        case .topLeft: return "wvous-tl-corner"
        case .topRight: return "wvous-tr-corner"
        case .bottomLeft: return "wvous-bl-corner"
        case .bottomRight: return "wvous-br-corner"
        }
    }

    var modifierKey: String {
        switch self {
        case .topLeft: return "wvous-tl-modifier"
        case .topRight: return "wvous-tr-modifier"
        case .bottomLeft: return "wvous-bl-modifier"
        case .bottomRight: return "wvous-br-modifier"
        }
    }
}

enum HotCornerAction: Int, CaseIterable, Codable, Identifiable {
    case disabled = 1
    case missionControl = 2
    case applicationWindows = 3
    case desktop = 4
    case startScreenSaver = 5
    case disableScreenSaver = 6
    case dashboard = 7
    case putDisplayToSleep = 10
    case launchpad = 11
    case notificationCenter = 12
    case lockScreen = 13
    case quickNote = 14

    var id: Int { rawValue }

    /// Actions commonly selectable in modern macOS System Settings
    static var selectableCases: [HotCornerAction] {
        [
            .disabled,
            .missionControl,
            .applicationWindows,
            .desktop,
            .notificationCenter,
            .launchpad,
            .quickNote,
            .startScreenSaver,
            .disableScreenSaver,
            .putDisplayToSleep,
            .lockScreen
        ]
    }

    var displayName: String {
        switch self {
        case .disabled: return "Disabled (-)"
        case .missionControl: return "Mission Control"
        case .applicationWindows: return "Application Windows"
        case .desktop: return "Desktop"
        case .startScreenSaver: return "Start Screen Saver"
        case .disableScreenSaver: return "Disable Screen Saver"
        case .dashboard: return "Dashboard (Legacy)"
        case .putDisplayToSleep: return "Put Display to Sleep"
        case .launchpad: return "Launchpad"
        case .notificationCenter: return "Notification Center"
        case .lockScreen: return "Lock Screen"
        case .quickNote: return "Quick Note"
        }
    }

    var symbolName: String {
        switch self {
        case .disabled: return "minus.circle"
        case .missionControl: return "squares.leading.rectangle"
        case .applicationWindows: return "macwindow.on.rectangle"
        case .desktop: return "menubar.dock.rectangle"
        case .startScreenSaver: return "sparkles.tv"
        case .disableScreenSaver: return "tv.slash"
        case .dashboard: return "gauge.with.dots.needle.33percent"
        case .putDisplayToSleep: return "moon.zzz"
        case .launchpad: return "square.grid.3x3"
        case .notificationCenter: return "bell.badge"
        case .lockScreen: return "lock.display"
        case .quickNote: return "note.text"
        }
    }
}

struct HotCornerModifiers: OptionSet, Codable, Hashable {
    let rawValue: Int

    static let shift   = HotCornerModifiers(rawValue: 131_072) // 1 << 17
    static let control = HotCornerModifiers(rawValue: 262_144) // 1 << 18
    static let option  = HotCornerModifiers(rawValue: 524_288) // 1 << 19
    static let command = HotCornerModifiers(rawValue: 1_048_576) // 1 << 20

    static let knownMask: Int = 131_072 | 262_144 | 524_288 | 1_048_576

    var symbols: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option) { result += "⌥" }
        if contains(.shift) { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }

    var displayText: String {
        symbols.isEmpty ? "None" : symbols
    }
}

struct CornerSpec: Codable, Equatable, Hashable {
    /// Raw `wvous-*-corner` integer stored in com.apple.dock.
    /// Note: macOS treats missing or 0/1 as disabled; canonical disabled value is 1.
    var actionCode: Int
    var modifiersRaw: Int

    init(actionCode: Int = HotCornerAction.disabled.rawValue, modifiersRaw: Int = 0) {
        self.actionCode = actionCode
        self.modifiersRaw = modifiersRaw
    }

    init(action: HotCornerAction, modifiers: HotCornerModifiers = []) {
        self.actionCode = action.rawValue
        self.modifiersRaw = modifiers.rawValue
    }

    static let disabled = CornerSpec(action: .disabled, modifiers: [])

    var knownAction: HotCornerAction? {
        if actionCode == 0 { return .disabled }
        return HotCornerAction(rawValue: actionCode)
    }

    var normalizedActionCode: Int {
        actionCode == 0 ? HotCornerAction.disabled.rawValue : actionCode
    }

    var isDisabled: Bool {
        normalizedActionCode == HotCornerAction.disabled.rawValue
    }

    var modifiers: HotCornerModifiers {
        get { HotCornerModifiers(rawValue: modifiersRaw & HotCornerModifiers.knownMask) }
        set { modifiersRaw = newValue.rawValue }
    }

    var displayTitle: String {
        let base = knownAction?.displayName ?? "Custom (\(actionCode))"
        if isDisabled || modifiers.symbols.isEmpty {
            return base
        }
        return "\(modifiers.symbols) \(base)"
    }

    var symbolName: String {
        knownAction?.symbolName ?? "questionmark.circle"
    }

    /// Compares semantic equality (treating 0 and 1 as disabled, ignoring modifiers when disabled)
    func isEquivalent(to other: CornerSpec) -> Bool {
        let lhsCode = normalizedActionCode
        let rhsCode = other.normalizedActionCode
        if lhsCode != rhsCode { return false }
        if lhsCode == HotCornerAction.disabled.rawValue {
            return true
        }
        return (modifiersRaw & HotCornerModifiers.knownMask) == (other.modifiersRaw & HotCornerModifiers.knownMask)
    }
}

struct HotCornerConfiguration: Codable, Equatable {
    var topLeft: CornerSpec
    var topRight: CornerSpec
    var bottomLeft: CornerSpec
    var bottomRight: CornerSpec

    init(
        topLeft: CornerSpec = .disabled,
        topRight: CornerSpec = .disabled,
        bottomLeft: CornerSpec = .disabled,
        bottomRight: CornerSpec = .disabled
    ) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
    }

    static let allDisabled = HotCornerConfiguration()

    subscript(position: HotCornerPosition) -> CornerSpec {
        get {
            switch position {
            case .topLeft: return topLeft
            case .topRight: return topRight
            case .bottomLeft: return bottomLeft
            case .bottomRight: return bottomRight
            }
        }
        set {
            switch position {
            case .topLeft: topLeft = newValue
            case .topRight: topRight = newValue
            case .bottomLeft: bottomLeft = newValue
            case .bottomRight: bottomRight = newValue
            }
        }
    }

    func isEquivalent(to other: HotCornerConfiguration) -> Bool {
        topLeft.isEquivalent(to: other.topLeft)
            && topRight.isEquivalent(to: other.topRight)
            && bottomLeft.isEquivalent(to: other.bottomLeft)
            && bottomRight.isEquivalent(to: other.bottomRight)
    }
}

/// Preserves exact raw `com.apple.dock` key values (including `nil` for absent keys)
/// so restoring original Hot Corners returns the plist to its exact prior state.
struct RawDockHotCornerSnapshot: Codable, Equatable {
    struct RawCorner: Codable, Equatable {
        var cornerValue: Int?
        var modifierValue: Int?

        var asCornerSpec: CornerSpec {
            CornerSpec(
                actionCode: cornerValue ?? HotCornerAction.disabled.rawValue,
                modifiersRaw: modifierValue ?? 0
            )
        }
    }

    var topLeft: RawCorner
    var topRight: RawCorner
    var bottomLeft: RawCorner
    var bottomRight: RawCorner
    var capturedAt: Date

    subscript(position: HotCornerPosition) -> RawCorner {
        get {
            switch position {
            case .topLeft: return topLeft
            case .topRight: return topRight
            case .bottomLeft: return bottomLeft
            case .bottomRight: return bottomRight
            }
        }
        set {
            switch position {
            case .topLeft: topLeft = newValue
            case .topRight: topRight = newValue
            case .bottomLeft: bottomLeft = newValue
            case .bottomRight: bottomRight = newValue
            }
        }
    }

    var configuration: HotCornerConfiguration {
        HotCornerConfiguration(
            topLeft: topLeft.asCornerSpec,
            topRight: topRight.asCornerSpec,
            bottomLeft: bottomLeft.asCornerSpec,
            bottomRight: bottomRight.asCornerSpec
        )
    }
}

struct HotCornerProfile: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var iconName: String
    var configuration: HotCornerConfiguration

    init(
        id: UUID = UUID(),
        name: String,
        iconName: String = "rectangle.3.group",
        configuration: HotCornerConfiguration = .allDisabled
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.configuration = configuration
    }

    static let availableIcons: [String] = [
        "rectangle.3.group",
        "gamecontroller",
        "hammer",
        "paintbrush",
        "film",
        "terminal",
        "doc.text",
        "sparkles",
        "eye.slash",
        "bolt"
    ]
}

struct WatchedApp: Identifiable, Codable, Equatable {
    var id: UUID
    /// Bundle identifier for native macOS apps (e.g. "com.apple.Safari")
    /// or synthetic identifier for Wine/Windows executables (e.g. "wine-exe:game.exe").
    var bundleIdentifier: String
    var displayName: String
    var bundlePath: String?
    var profileID: UUID
    var isEnabled: Bool
    var isWineApp: Bool

    init(
        id: UUID = UUID(),
        bundleIdentifier: String,
        displayName: String,
        bundlePath: String? = nil,
        profileID: UUID,
        isEnabled: Bool = true,
        isWineApp: Bool = false
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.profileID = profileID
        self.isEnabled = isEnabled
        self.isWineApp = isWineApp
    }

    enum CodingKeys: String, CodingKey {
        case id, bundleIdentifier, displayName, bundlePath, profileID, isEnabled, isWineApp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        displayName = try c.decode(String.self, forKey: .displayName)
        bundlePath = try c.decodeIfPresent(String.self, forKey: .bundlePath)
        profileID = try c.decode(UUID.self, forKey: .profileID)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        isWineApp = try c.decodeIfPresent(Bool.self, forKey: .isWineApp) ?? bundleIdentifier.hasPrefix("wine-exe:")
    }
}

enum RestoreMode: String, CaseIterable, Codable, Identifiable {
    case restoreSnapshot
    case customFallback

    var id: String { rawValue }

    var title: String {
        switch self {
        case .restoreSnapshot:
            return "Restore Original Hot Corners"
        case .customFallback:
            return "Use Custom Fallback Settings"
        }
    }

    var subtitle: String {
        switch self {
        case .restoreSnapshot:
            return "Captures your system Hot Corners right before switching into a watched app, and restores them exactly when you leave."
        case .customFallback:
            return "Always switches Hot Corners to your chosen fallback configuration whenever no watched app is active."
        }
    }
}

struct AppSettings: Codable, Equatable {
    var isMonitoringEnabled: Bool = true
    var restoreMode: RestoreMode = .restoreSnapshot
    var customFallbackConfiguration: HotCornerConfiguration = .allDisabled
    var restartDockOnChange: Bool = true
    var restoreOnQuit: Bool = true
    var switchDebounceMilliseconds: Int = 200
    var wineRuleEnabled: Bool = false
    var wineProfileID: UUID? = nil

    init(
        isMonitoringEnabled: Bool = true,
        restoreMode: RestoreMode = .restoreSnapshot,
        customFallbackConfiguration: HotCornerConfiguration = .allDisabled,
        restartDockOnChange: Bool = true,
        restoreOnQuit: Bool = true,
        switchDebounceMilliseconds: Int = 200,
        wineRuleEnabled: Bool = false,
        wineProfileID: UUID? = nil
    ) {
        self.isMonitoringEnabled = isMonitoringEnabled
        self.restoreMode = restoreMode
        self.customFallbackConfiguration = customFallbackConfiguration
        self.restartDockOnChange = restartDockOnChange
        self.restoreOnQuit = restoreOnQuit
        self.switchDebounceMilliseconds = switchDebounceMilliseconds
        self.wineRuleEnabled = wineRuleEnabled
        self.wineProfileID = wineProfileID
    }

    enum CodingKeys: String, CodingKey {
        case isMonitoringEnabled
        case restoreMode
        case customFallbackConfiguration
        case restartDockOnChange
        case restoreOnQuit
        case switchDebounceMilliseconds
        case wineRuleEnabled
        case wineProfileID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isMonitoringEnabled = try c.decodeIfPresent(Bool.self, forKey: .isMonitoringEnabled) ?? true
        restoreMode = try c.decodeIfPresent(RestoreMode.self, forKey: .restoreMode) ?? .restoreSnapshot
        customFallbackConfiguration = try c.decodeIfPresent(HotCornerConfiguration.self, forKey: .customFallbackConfiguration) ?? .allDisabled
        restartDockOnChange = try c.decodeIfPresent(Bool.self, forKey: .restartDockOnChange) ?? true
        restoreOnQuit = try c.decodeIfPresent(Bool.self, forKey: .restoreOnQuit) ?? true
        switchDebounceMilliseconds = try c.decodeIfPresent(Int.self, forKey: .switchDebounceMilliseconds) ?? 200
        wineRuleEnabled = try c.decodeIfPresent(Bool.self, forKey: .wineRuleEnabled) ?? false
        wineProfileID = try c.decodeIfPresent(UUID.self, forKey: .wineProfileID)
    }
}

struct RunningAppInfo: Identifiable, Equatable, Hashable {
    var id: String { "\(matchIdentifier):\(processIdentifier)" }
    let processIdentifier: Int32
    /// Bundle ID for native apps, or "wine-exe:<lowercase_exe>" / "exec:<name>" for unbundled Wine processes.
    let matchIdentifier: String
    let bundleIdentifier: String?
    let localizedName: String
    let bundlePath: String?
    let executablePath: String?
    let wineExecutableName: String?
    let isWine: Bool
    let isActive: Bool

    init(
        processIdentifier: Int32,
        bundleIdentifier: String?,
        matchIdentifier: String? = nil,
        localizedName: String,
        bundlePath: String? = nil,
        executablePath: String? = nil,
        wineExecutableName: String? = nil,
        isWine: Bool = false,
        isActive: Bool
    ) {
        self.processIdentifier = processIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.matchIdentifier = matchIdentifier ?? bundleIdentifier ?? "pid:\(processIdentifier)"
        self.localizedName = localizedName
        self.bundlePath = bundlePath
        self.executablePath = executablePath
        self.wineExecutableName = wineExecutableName
        self.isWine = isWine
        self.isActive = isActive
    }
}

struct ActivityLogEntry: Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    let message: String
    let kind: Kind

    enum Kind: Equatable {
        case info
        case switched
        case restored
        case warning
    }

    init(id: UUID = UUID(), timestamp: Date = Date(), message: String, kind: Kind = .info) {
        self.id = id
        self.timestamp = timestamp
        self.message = message
        self.kind = kind
    }
}
