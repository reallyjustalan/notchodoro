# Notchodoro

A tiny macOS menu bar pomodoro timer that draws a progress line around the MacBook notch.

- **Ring**: sweeps around the notch as time passes, shifting from the phase colour (focus / short break / long break) to the theme's "finished" colour. Past time, a focus ring turns the theme's overtime colour (steady, no flashing).
- **Nothing auto-advances**: when a timer ends it keeps counting overtime (`+01:23`) until you click the next step. Ending early needs a confirm.
- **Settings** (Menu → Settings…, ⌘,) has four tabs:
  - **Timers**: *timer presets* set how long sessions last (Classic 25·5·15, Deep Work 50·10·30, Sprint 15·3·10, or your own).
  - **Themes**: set how it looks and how loudly it tells you time's up: colours, ring thickness and glow, and the alert style:
    - **Minimal**: only the ring changes colour.
    - **Standard**: the screen edges glow for a few seconds.
    - **Maximal**: the edges of every screen stay softly lit until you start the next step.
    Built-ins: Bold (default), Classic, Minimal, Neon, Ocean.
  - **General**: sound, notch card, menu bar countdown, launch at login.
  - **Log**: where the log is, and what its columns mean.

  Timer presets and themes are independent: switching one never changes the other. Both can also be switched from the menu (**Timer ▸**, **Theme ▸**).
- **Log**: `~/Library/Application Support/Notchodoro/log.csv`, one row per session (see [Log format](#log-format)).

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

```sh
./release.sh 1.1 --dry-run              # check + build only
./release.sh 1.1 --notes "What changed" # bump, build, tag, GitHub Release, update Homebrew cask, verify
```

Details (and notes for AI agents) in [AGENTS.md](AGENTS.md).

## Log format

CSV, one row per session, appended when the session ends. Format v2:

```
schema,id,date,type,start,end,planned_sec,actual_sec,overtime_sec,outcome,timer_preset
2,902CEC3F-FA72-4802-BF46-20172A5E7142,2026-12-10,work,2026-12-10T17:37:08+08:00,2026-12-10T18:03:57+08:00,1500,1609,109,completed,Classic
```

| column | meaning |
|---|---|
| `schema` | format version (`2`), on every row |
| `id` | UUID; use it to de-duplicate when importing repeatedly |
| `date` | local day the session started (`YYYY-MM-DD`) |
| `type` | `work`, `short_break`, `long_break` |
| `start`, `end` | ISO-8601 with UTC offset |
| `planned_sec`, `actual_sec`, `overtime_sec` | whole seconds |
| `outcome` | `completed`, `stopped_early`, `app_quit` |
| `timer_preset` | name of the timer preset used (empty for migrated v1 rows) |

Fields containing commas or quotes are quoted per RFC 4180. v1 logs (`date,type,start,end,planned_min,…`) are converted
automatically on first launch, and the result is verified before it replaces the old file. An unrecognised log is
moved aside to `log-unmigrated-<time>.csv`, never overwritten. Testing mode isn't logged.

## Fine-tuning the ring

If the line doesn't hug your notch perfectly:

```sh
defaults write com.alan.notchodoro ringGap -float 0           # shift the line outward (pt)
defaults write com.alan.notchodoro ringOverfill -float 8      # stroke hidden under the notch (no gap)
defaults write com.alan.notchodoro notchCornerRadius -float 8 # bottom corner roundness
```

Then quit & reopen. Thickness and glow are per theme (Settings → Themes).

Testing mode (1 "minute" = 1 second):
`defaults write com.alan.notchodoro secondsPerMinute -float 1` (undo with `defaults delete com.alan.notchodoro secondsPerMinute`).
Sessions aren't written to the log while testing mode is on.

## Files

```
Sources/Notchodoro/
  main.swift              app entry (menu bar only, no Dock icon)
  AppDelegate.swift       wires everything together
  Engine.swift            state machine: idle → focus → break, overtime, cycle count
  Actions.swift           next-step actions shared by the menu and the notch card
  NotchOverlay.swift      click-through window + notch-shaped progress line
  NotchTab.swift          the hover card under the notch
  ScreenGlow.swift        screen-edge glow for Standard / Maximal alerts
  StatusController.swift  menu bar title + dropdown (Timer ▸, Theme ▸, Settings…)
  SettingsWindow.swift    Settings window (SwiftUI): Timers, Themes, General, Log
  Profiles.swift          timer presets + themes (built-ins, storage, migration)
  SessionLog.swift        CSV log v2: writing, reading, v1 migration
  Settings.swift          UserDefaults-backed preferences
  Sound.swift             end-of-session chime
```

## Dev hooks

```sh
APP=build/Notchodoro.app/Contents/MacOS/Notchodoro
$APP --snapshot-tab /tmp/snap        # render the hover card (idle/focus/break × light/dark) to PNGs and quit
$APP --settings themes               # open Settings on a tab: timers | themes | general | log
$APP --start work                    # start a session on launch: work | short | long
NOTCHODORO_LOG_DIR=/tmp/x $APP       # use a scratch log folder instead of the real one
```
(Glass doesn't render offscreen, so snapshot backgrounds appear plain; they're for checking layout.)
