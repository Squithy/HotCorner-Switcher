import Foundation

struct WineClassification: Equatable {
    let isWine: Bool
    let isBackgroundHelper: Bool
    let wineExecutableName: String?
    let matchIdentifier: String
    let displayName: String
}

enum WineProcessClassifier {
    private static let wineLoaderBasenames: Set<String> = [
        "wine",
        "wine64",
        "wine-preloader",
        "wine64-preloader",
        "wineloader",
        "wineloader64",
        "wineserver",
        "fex",
        "fexinterpreter"
    ]

    private static let wineRuntimePathMarkers: [String] = [
        "/notproton/",
        "/crossover.app/contents/sharedsupport/",
        "/whisky.app/",
        "/wineskin",
        "/kegworks",
        "/lib/wine/",
        "/lib64/wine/",
        "apple_gptk",
        "game-porting-toolkit",
        "wine/bin/"
    ]

    /// Native macOS launcher/storefront apps that host or launch Wine apps,
    /// but whose own UI windows should remain normal macOS apps.
    private static let nativeHostManagerBundleIDs: Set<String> = [
        "com.codeweavers.crossover",
        "com.notproton.notproton",
        "com.valvesoftware.steam",
        "com.franke.whisky",
        "com.isaacmarovitz.whisky"
    ]

    private static let wineWrapperExes: Set<String> = [
        "winewrapper.exe",
        "start.exe",
        "cmd.exe",
        "wineboot.exe",
        "conhost.exe"
    ]

    private static let backgroundHelperExes: Set<String> = [
        "services.exe",
        "winedevice.exe",
        "plugplay.exe",
        "svchost.exe",
        "rpcss.exe",
        "winemenubuilder.exe",
        "wineboot.exe",
        "conhost.exe",
        "tabtip.exe",
        "winedbg.exe",
        "explorer.exe",
        "steamwebhelper.exe"
    ]

    static func wineMatchIdentifier(forExeName exeName: String) -> String {
        let cleaned = basename(of: exeName).lowercased()
        return "wine-exe:\(cleaned)"
    }

    static func classify(
        processIdentifier: Int32,
        bundleIdentifier: String?,
        localizedName: String?,
        executablePath: String?,
        arguments: [String]
    ) -> WineClassification {
        let lowerBundle = bundleIdentifier?.lowercased()
        let execBasename = executablePath.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() } ?? ""
        let lowerExecPath = executablePath?.lowercased() ?? ""

        let isNativeHostManager = lowerBundle.map { nativeHostManagerBundleIDs.contains($0) } ?? false
        let isWineBundle = lowerBundle.map {
            $0.hasPrefix("com.codeweavers.crossover.")
                || $0.hasPrefix("com.wineskin.")
                || $0.hasPrefix("org.winehq.")
                || $0.hasPrefix("com.kegworks.")
        } ?? false

        let hasWineLoaderBinary = wineLoaderBasenames.contains(execBasename)
        let hasWineRuntimePath = wineRuntimePathMarkers.contains { lowerExecPath.contains($0) }
        let extractedExe = extractExeName(from: arguments, localizedName: localizedName)

        let isWine: Bool
        if isNativeHostManager {
            isWine = false
        } else {
            isWine = isWineBundle || hasWineLoaderBinary || hasWineRuntimePath || extractedExe != nil
        }

        let isBackgroundHelper: Bool = {
            if execBasename == "wineserver" {
                return true
            }
            if let exe = extractedExe?.lowercased(), backgroundHelperExes.contains(exe) {
                return true
            }
            return false
        }()

        let matchIdentifier: String
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            matchIdentifier = bundleIdentifier
        } else if let exe = extractedExe {
            matchIdentifier = wineMatchIdentifier(forExeName: exe)
        } else if !execBasename.isEmpty {
            matchIdentifier = "exec:\(execBasename)"
        } else {
            matchIdentifier = "pid:\(processIdentifier)"
        }

        let displayName: String = {
            if let exe = extractedExe {
                if let loc = localizedName,
                   !loc.isEmpty,
                   !wineLoaderBasenames.contains(loc.lowercased()),
                   loc.lowercased() != exe.lowercased() {
                    return "\(loc) (\(exe))"
                }
                return exe
            }
            if let loc = localizedName, !loc.isEmpty {
                return loc
            }
            if !execBasename.isEmpty {
                return execBasename
            }
            return bundleIdentifier ?? "Unknown Process"
        }()

        return WineClassification(
            isWine: isWine,
            isBackgroundHelper: isBackgroundHelper,
            wineExecutableName: extractedExe,
            matchIdentifier: matchIdentifier,
            displayName: displayName
        )
    }

    static func extractExeName(from arguments: [String], localizedName: String?) -> String? {
        var candidates: [String] = []

        for rawArg in arguments {
            let trimmed = rawArg.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n\r"))
            guard !trimmed.isEmpty else { continue }

            // Handle "--flag=C:\path\app.exe" as well as direct paths
            let parts = trimmed.split(separator: "=", maxSplits: 1).map(String.init)
            let pathPart = parts.count == 2 && parts[1].lowercased().hasSuffix(".exe") ? parts[1] : trimmed

            if pathPart.lowercased().hasSuffix(".exe") {
                let name = basename(of: pathPart)
                if !name.isEmpty {
                    candidates.append(name)
                }
            }
        }

        if let primary = candidates.first(where: { !wineWrapperExes.contains($0.lowercased()) }) {
            return primary
        }
        if let first = candidates.first {
            return first
        }
        if let localizedName, localizedName.lowercased().hasSuffix(".exe") {
            return basename(of: localizedName)
        }
        return nil
    }

    private static func basename(of path: String) -> String {
        let components = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return components.last.map(String.init) ?? path
    }
}
