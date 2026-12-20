# HotCornerSwitcher

A lightweight macOS menu bar utility that automatically switches your system **Hot Corners** based on the currently active window — with built-in support for native macOS apps as well as Windows games and apps running through **Wine**, **CrossOver**, **NotProton**, and **Whisky**.

## Features

- **Menu Bar App (`LSUIElement`)**: Runs quietly in the macOS menu bar with no Dock icon.
- **Active-Window Triggering**: Monitors frontmost window changes and applies Hot Corner profiles only while a matching app is the active window.
- **Named Profiles**: Create multiple profiles with custom actions and modifier keys (`⌘`, `⌥`, `⌃`, `⇧`) for all four corners (Top-Left, Top-Right, Bottom-Left, Bottom-Right).
- **Live System Inspection**:
  - Reads live Hot Corner actions and modifiers directly from `com.apple.dock`.
  - Lists currently running GUI applications and active Wine/Windows `.exe` processes so you can assign them to a profile in one click.
- **Wine, CrossOver & NotProton Support**:
  - **Individual `.exe` rules**: Detects unbundled Wine/CrossOver/NotProton processes (`wine64-preloader`, `wineloader`, `wine`, etc.) by inspecting process paths and arguments (`proc_pidpath` / `KERN_PROCARGS2`), or lets you add a `.exe` file or filename manually.
  - **Global Wine rule**: Optionally apply a profile automatically whenever *any* Wine-backed application is the active window (individual app/exe rules take priority).
- **Flexible Restore Behavior**:
  - **Restore Original Hot Corners**: Captures your exact `com.apple.dock` Hot Corner snapshot before switching into a profile (preserving it across direct switches between watched apps) and restores it when you leave.
  - **Custom Fallback**: Always revert to a chosen fallback Hot Corner layout whenever no watched app is active.
- **Dock Refresh & Debouncing**: Only writes to `com.apple.dock` and restarts the Dock when corner settings actually change, with a configurable switch debounce (`0–500 ms`) to prevent flickering during rapid `⌘Tab` switching.
- **Launch at Login**: Optional auto-start on reboot via macOS `SMAppService` (**Restore & Behavior → Start automatically at login**), integrated with System Settings → General → Login Items.

## Requirements

- **macOS 14.0** (Sonoma) or later
- **Xcode** (tested with Xcode 27.2 / Swift 5)
- **Non-sandboxed build**: `ENABLE_APP_SANDBOX` is disabled so the app can read/write `com.apple.dock` preferences and reload the Dock.

## Building & Running

### Option 1: Open in Xcode

1. Open `HotCornerSwitcher.xcodeproj` in Xcode.
2. Select the **HotCornerSwitcher** scheme and press **Run (`⌘R`)**.
3. Look for the 2×2 grid icon in your macOS menu bar.

### Option 2: Build from the Command Line

```bash
xcodebuild -project HotCornerSwitcher.xcodeproj \
  -scheme HotCornerSwitcher \
  -configuration Release \
  -derivedDataPath build \
  build CODE_SIGNING_ALLOWED=NO
```

Launch the built app:

```bash
open build/Build/Products/Release/HotCornerSwitcher.app
```

Or install it into `/Applications`:

```bash
cp -R build/Build/Products/Release/HotCornerSwitcher.app /Applications/
```

## Running Tests

```bash
xcodebuild -project HotCornerSwitcher.xcodeproj \
  -scheme HotCornerSwitcher \
  -configuration Debug \
  test CODE_SIGNING_ALLOWED=NO
```

The test suite (`HotCornerSwitcherTests`) covers profile switching, pre-switch snapshot preservation across consecutive app switches, custom fallback restoration, pause/resume behavior, and Wine/CrossOver/NotProton `.exe` classification.

## How It Works

1. **Active Window Detection**: Listens to `NSWorkspace` activation/launch/termination notifications and performs a lightweight `0.75s` fallback check (using `NSWorkspace`, `CGWindowListCopyWindowInfo`, `proc_pidpath`, and `sysctl(KERN_PROCARGS2)`) so unbundled Wine/CrossOver/NotProton windows are detected reliably.
2. **Hot Corner Updates**: Reads and updates `wvous-*-corner` and `wvous-*-modifier` keys in `com.apple.dock` via `CFPreferences`, then terminates the `Dock` process (which `launchd` immediately relaunches) only when the target corner configuration differs from the current system state.
3. **Persistence**: Profiles, watched apps, settings, and any active pre-switch snapshot are stored locally in:
   `~/Library/Application Support/HotCornerSwitcher/state.json`

## Project Structure

```text
HotCornerSwitcher/
├── HotCornerSwitcher.xcodeproj/
├── HotCornerSwitcher/
│   ├── HotCornerSwitcherApp.swift          # MenuBarExtra & Settings Window scenes
│   ├── Info.plist                          # LSUIElement = YES (menu bar only)
│   ├── Models/
│   │   └── HotCornerModels.swift           # Corner specs, profiles, rules, settings
│   ├── Services/
│   │   ├── AppMonitorService.swift         # NSWorkspace + process/window inspection
│   │   ├── DockHotCornerService.swift      # com.apple.dock CFPreferences & Dock reload
│   │   ├── LaunchAtLoginService.swift      # SMAppService auto-start on login/reboot
│   │   ├── PersistenceService.swift        # JSON state persistence
│   │   └── WineProcessClassifier.swift     # Wine/CrossOver/NotProton .exe detection
│   ├── ViewModels/
│   │   └── SwitcherViewModel.swift         # Switching state machine & snapshot logic
│   └── Views/
│       ├── HotCornerGridView.swift         # 2x2 interactive Hot Corner grid
│       ├── MenuBarPopoverView.swift        # Menu bar popover UI
│       └── SettingsWindowView.swift        # 4-tab configuration window
└── HotCornerSwitcherTests/
    └── HotCornerSwitcherTests.swift        # Unit tests for switching & Wine rules
```

## Notes

- Because macOS caches Hot Corner preferences in the `Dock` process, applying a new Hot Corner configuration briefly restarts the Dock (you can disable automatic Dock restarts or adjust the switch debounce in **Restore & Behavior**).
- Native launcher apps (`Steam`, `CrossOver`, `NotProton`, `Whisky`) are kept separate from the Windows `.exe` processes they launch so the global Wine rule triggers on the game/Windows app itself rather than the launcher UI.
