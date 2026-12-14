<p align="center"><img src="assets/icon.svg" width="128" alt="Notchodoro icon"></p>

<h1 align="center">Notchodoro</h1>

<p align="center">A tiny macOS menu bar pomodoro timer that draws a progress ring around the MacBook notch.</p>

<p align="center">
  <img src="assets/demo.gif" width="720" alt="The ring fills around the notch from red to green, turns purple with a screen-edge glow when time's up, and the hover card offers the next step">
</p>

<p align="center"><code>brew install --cask reallyjustalan/tap/notchodoro</code></p>

<p align="center">
  <img src="assets/screenshot-log.png" width="560" alt="Settings → Log after a busy week: today 3h 48m, this week 23h 22m, a 5-day streak, a 4-week heatmap and the session list">
</p>

- **Ring**: sweeps around the notch as time passes, shifting from the phase colour (focus / short break / long break) to the theme's "finished" colour. Past time, a focus ring turns the theme's overtime colour (steady, no flashing).
- **Nothing auto-advances**: when a timer ends it keeps counting overtime (`+01:23`) until you click the next step. Ending early needs a confirm.
- **Settings** (Menu → Settings…, ⌘,):
  - **Timers**: focus and break lengths. Built-ins: Classic 25·5·15, Deep Work 50·10·30, Sprint 15·3·10.
  - **Themes**: colours, ring and alerts. Built-ins: Classic (default), Bold, Minimal, Neon, Ocean, plus classic
    palettes, each using its own signature colours: Catppuccin Mocha & Latte, Kanagawa, Tokyo Night, Dracula, Nord, Gruvbox, Solarized, Rosé Pine, Monokai, One Dark.
    Changes preview live on the real ring / screen edges. Less common options sit under *More options*.
  - **General**: sound, ring shape (around the notch / along the top edge), notch card, login.
  - **Log**: summary squares (today, this week, streak, sessions done), a 4-week heatmap, and a plain list of
    sessions; delete one from its trash button or right-click (Undo for a few seconds).

  Timers and themes are independent; switch either from the menu (**Timer ▸**, **Theme ▸**).
- **Alerts** (per theme, separately for when focus ends and when a break ends). Each is explicit:
  ring colour (switch instantly / change gradually over N s), screen edges (off / brief glow / stay lit / pulse),
  fade-in, brightness, pulse speed, and sound: which sound (the Mac's built-ins, `~/Library/Sounds`, or your own
  audio files via *Add Sound…*), volume, and repeat (once / 3 times / until you act). Long files fade out after 30 s
  unless they repeat until you act; any sound stops when you start the next step.
  Presets fill these in: Minimal, Gentle, Standard, Maximal, Flashing.
  Muted in Settings → General silences every alert. Pulse turns steady if Reduce Motion is on.
- **Community themes**: `.notchodoro-theme` files; double-click or drag one onto Settings → Themes to add it.
  Format and sharing: [themes/README.md](themes/README.md).
- **Updates**: Notchodoro checks GitHub for a new release on launch and daily (one anonymous request; turn it off in
  Settings → General). When there is one, the menu shows **Update Available**; with Homebrew, *Update Now* opens
  Terminal and runs `brew update && brew upgrade --cask notchodoro`, then reopens the app.
- **No notch?** The ring draws its own notch at the top centre, or pick *Along the top edge* in Settings → General.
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

## Themes

16 built in, and easy to share: a theme is one small `.notchodoro-theme` file
([format and how to share yours](themes/README.md)). Double-click one, or drag it onto Settings → Themes.

<p align="center"><img src="assets/themes.png" width="820" alt="All built-in themes: Classic, Bold, Minimal, Neon, Ocean, Catppuccin Mocha and Latte, Kanagawa, Tokyo Night, Dracula, Nord, Gruvbox, Solarized, Rosé Pine, Monokai, One Dark"></p>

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
To try the no-notch look on a notched Mac: `defaults write com.alan.notchodoro simulateNoNotch -bool true`.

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
  ScreenGlow.swift        screen-edge glow for Gentle / Standard / Maximal / Flashing alerts
  ThemeFiles.swift        importing / exporting .notchodoro-theme files
tools/make-demo-gif.swift renders assets/demo.gif (needs ffmpeg)
tools/make-icon.sh        renders assets/icon.svg → Resources/AppIcon.icns (needs rsvg-convert)
tools/make-theme-gallery.sh renders assets/themes.png from themes/
  StatusController.swift  menu bar title + dropdown (Timer ▸, Theme ▸, Settings…)
  SettingsWindow.swift    Settings window (SwiftUI): Timers, Themes, General, Log
  Profiles.swift          timer presets + themes (built-ins, storage, migration)
  SessionLog.swift        CSV log v2: writing, reading, deleting / restoring, v1 migration
  LogView.swift           Settings → Log: summary squares, heatmap, session list, delete + undo
  Settings.swift          UserDefaults-backed preferences
  UpdateChecker.swift     checks GitHub releases; offers brew upgrade / release page
  Sound.swift             alert sounds: library (Mac / ~/Library/Sounds / added), import, playback
```

## Dev hooks

```sh
APP=build/Notchodoro.app/Contents/MacOS/Notchodoro
$APP --snapshot-tab /tmp/snap        # render the hover card (idle/focus/break × light/dark) to PNGs and quit
$APP --settings themes               # open Settings on a tab: timers | themes | general | log
$APP --start work                    # start a session on launch: work | short | long
$APP --preview-alert work            # play the active theme's alert preview: work | break
$APP --export-themes themes          # rewrite the built-in theme files in themes/ and quit
NOTCHODORO_LOG_DIR=/tmp/x $APP       # use a scratch log folder instead of the real one
NOTCHODORO_SOUNDS_DIR=/tmp/s $APP    # use a scratch folder for added sounds
NOTCHODORO_UPDATE_URL=file:///tmp/r.json $APP  # fake "latest release" ({"tag_name":"v9.9","html_url":"…"})
```
(Glass doesn't render offscreen, so snapshot backgrounds appear plain; they're for checking layout.)
