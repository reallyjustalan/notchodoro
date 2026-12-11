# Notchodoro

A tiny macOS menu bar pomodoro timer that draws a progress line around the MacBook notch.

- **Ring**: sweeps around the notch as time passes. Red = focus, green = short break, blue = long break, grey = idle. When a focus session runs past time the ring turns a steady purple (no flashing).
- **Nothing auto-advances**: when a timer ends it keeps counting overtime (`+01:23`) until you click the next step in the menu. Ending early is behind a confirm submenu.
- **Log**: `~/Library/Application Support/Notchodoro/log.csv` (Menu → Open Log)
  - columns: `date,type,start,end,planned_min,actual_min,overtime_min,outcome`
  - outcome: `completed`, `stopped_early`, `app_quit`
- **Sound**: Muted / Soft / Loud (Loud = full volume ×3). Menu → Settings → Sound.

## Install

```sh
brew install --cask reallyjustalan/tap/notchodoro
```

Or download `Notchodoro-<version>.zip` from [Releases](https://github.com/reallyjustalan/notchodoro/releases), unzip, and drag to Applications.

Requires macOS 13+. The app isn't notarized yet, so on first launch macOS will block it:
open **System Settings → Privacy & Security** and click **Open Anyway** (or run
`xattr -dr com.apple.quarantine /Applications/Notchodoro.app`).

## Build from source

```sh
./build.sh            # -> build/Notchodoro.app (universal: Apple Silicon + Intel)
./build.sh --install  # copies to /Applications and launches
./build.sh --release  # -> build/Notchodoro-<version>.zip + sha256 (signs/notarizes if DEVELOPER_ID/NOTARY_PROFILE are set)
```

### Releasing a new version

1. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`.
2. `./build.sh --release`
3. `gh release create v<version> build/Notchodoro-<version>.zip --title "Notchodoro <version>"`
4. In [homebrew-tap](https://github.com/reallyjustalan/homebrew-tap), update `version` and `sha256` in `Casks/notchodoro.rb`.

Needs only the Xcode Command Line Tools (Swift). No dependencies. Build cache lives in
`~/Library/Caches/notchodoro-build` (kept off the iCloud-synced Desktop).

## Fine-tuning the ring

If the line doesn't hug your notch perfectly:

```sh
defaults write com.alan.notchodoro ringGap -float 0           # shift the line outward (pt)
defaults write com.alan.notchodoro ringOverfill -float 8      # stroke hidden under the notch (no gap)
defaults write com.alan.notchodoro notchCornerRadius -float 8 # bottom corner roundness
```

Then quit & reopen. Testing mode (1 "minute" = 1 second):
`defaults write com.alan.notchodoro secondsPerMinute -float 1` (undo with `defaults delete com.alan.notchodoro secondsPerMinute`).
Sessions aren't written to the log while testing mode is on.

## Files

```
Sources/Notchodoro/
  main.swift              app entry (menu bar only, no Dock icon)
  AppDelegate.swift       wires everything together
  Engine.swift            state machine: idle → focus → break, overtime, cycle count
  NotchOverlay.swift      click-through window + notch-shaped progress line
  StatusController.swift  menu bar title + dropdown + settings
  SessionLog.swift        CSV logging + today's stats
  Settings.swift          UserDefaults-backed preferences
  Sound.swift             end-of-session chime
```

## Dev: checking the tab layout

```sh
build/Notchodoro.app/Contents/MacOS/Notchodoro --snapshot-tab /tmp/snap
```
Renders the hover tab (idle / focus / break × light / dark) to PNGs and quits. Doesn't touch the log.
(Glass doesn't render offscreen, so backgrounds appear plain — it's for checking layout.)
