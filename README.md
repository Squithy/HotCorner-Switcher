# HotCorner-Switcher

A lightweight macOS menu bar utility that automatically switches your systems2 **Hot Corners** based on the currently active window — with built-in support for native macOS apps as well as Windows games and apps running through **Wine**, **CrossOver**, **NotProton**, and **Whisky**.

## Features

- **Menu Bar App**: Runs quietly in the macOS menu bar with no Dock icon.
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

## How It Works

1. **Active Window Detection**: Listens to `NSWorkspace` activation/launch/termination notifications and performs a lightweight `0.75s` fallback check (using `NSWorkspace`, `CGWindowListCopyWindowInfo`, `proc_pidpath`, and `sysctl(KERN_PROCARGS2)`) so unbundled Wine/CrossOver/NotProton windows are detected reliably.
2. **Hot Corner Updates**: Reads and updates `wvous-*-corner` and `wvous-*-modifier` keys in `com.apple.dock` via `CFPreferences`, then terminates the `Dock` process (which `launchd` immediately relaunches) only when the target corner configuration differs from the current system state.
3. **Persistence**: Profiles, watched apps, settings, and any active pre-switch snapshot are stored locally in:
   `~/Library/Application Support/HotCornerSwitcher/state.json`

## Notes

- Because macOS caches Hot Corner preferences in the `Dock` process, applying a new Hot Corner configuration briefly restarts the Dock (you can disable automatic Dock restarts or adjust the switch debounce in **Restore & Behavior**).
- Native launcher apps (`Steam`, `CrossOver`, `NotProton`, `Whisky`) are kept separate from the Windows `.exe` processes they launch so the global Wine rule triggers on the game/Windows app itself rather than the launcher UI.
