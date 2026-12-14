# Notes for AI agents

Notchodoro is a macOS menu bar pomodoro app (Swift, no dependencies, no Xcode project).
See `README.md` for features and a file map.

## Build & run locally

```sh
./build.sh            # -> build/Notchodoro.app (universal arm64 + x86_64)
./build.sh --install  # quit running copy, install to /Applications, launch
```

Quick testing (1 "minute" = 1 second; sessions are NOT logged while this is on):
```sh
defaults write com.alan.notchodoro secondsPerMinute -float 1   # on
defaults delete com.alan.notchodoro secondsPerMinute           # off
```
Restart the app after toggling. Always turn it off when done.

Don't touch the user's real log at `~/Library/Application Support/Notchodoro/log.csv`. When testing anything
that writes to the log, point the app at a scratch folder: `NOTCHODORO_LOG_DIR=$(mktemp -d) build/Notchodoro.app/Contents/MacOS/Notchodoro`.
Update prompts: test with `NOTCHODORO_UPDATE_URL=file:///tmp/r.json` (a fake release); never run the brew update script in tests.
Added sounds likewise: `NOTCHODORO_SOUNDS_DIR=$(mktemp -d)`. Don't play audible sounds in tests without asking.
Other dev hooks (`--settings <tab>`, `--start work`, `--snapshot-tab`) are listed in README → Dev hooks.

For anything that writes settings (importing themes, switching themes, etc.), test a copy of the app with its
own bundle ID so the user's real preferences aren't touched, and delete it afterwards:
```sh
cp -R build/Notchodoro.app /tmp/NTest.app
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.alan.notchodoro.test" /tmp/NTest.app/Contents/Info.plist
codesign --force --sign - /tmp/NTest.app
# ... test ...
defaults delete com.alan.notchodoro.test; rm -rf /tmp/NTest.app ~/Library/Preferences/com.alan.notchodoro.test.plist
```
Note: `defaults write` from outside isn't picked up live; restart the app to apply it.

Log logic can be tested without the UI by compiling the model files with a small `main.swift`
(`cd Sources/Notchodoro && swiftc SessionLog.swift Engine.swift Settings.swift Profiles.swift Sound.swift /tmp/main.swift`)
and running it with `NOTCHODORO_LOG_DIR` pointing at a scratch copy of a log.

Assets: `assets/icon.svg` is the app icon source; after editing it run `tools/make-icon.sh` and commit
`Resources/AppIcon.icns`. The menu bar icon is drawn in code (`StatusController.menuBarIcon`) to match
`assets/menubar-icon.svg`. `assets/demo.gif` comes from `tools/make-demo-gif.swift`; `assets/themes.png` from `tools/make-theme-gallery.sh`
(re-run it whenever themes change). `assets/screenshot-log.png` is a real screenshot of a test copy with a simulated week.
Show the user any visual asset before pushing it.

Gotchas:
- Build only needs the Command Line Tools, which ship **without SwiftUI macro plugins**, so `@State`
  (and `@Observable`, `#Preview`) won't compile. Use `ObservableObject` + `@Published` with `@ObservedObject`,
  or `@AppStorage`.
- Timer presets and themes are separate on purpose (`Profiles.swift`). Timing must never come from a theme
  and looks must never come from a timer preset. Keep the UI wording clear about which is which.
- The theme file format (`themes/README.md`, `Theme` Codable in `Profiles.swift`) is a public contract too:
  only add optional fields; keep decoding lenient (missing/invalid → Classic's value). If built-in themes
  change, run `--export-themes themes` so the files in `themes/` match.
- Keep Settings text minimal: labels, no explanatory paragraphs. Live preview does the explaining.
- The log format is a public contract (README → Log format). Don't change columns without bumping `schema`
  and adding a migration in `SessionLog.swift`.

## Releasing a new version

Distribution: a GitHub Release on `reallyjustalan/notchodoro` holds the zip; the Homebrew cask in
`reallyjustalan/homebrew-tap` (`Casks/notchodoro.rb`) points at it by version and sha256.
Users install/upgrade with `brew install --cask reallyjustalan/tap/notchodoro` / `brew upgrade --cask notchodoro`.

**Use the script — don't do the steps by hand:**

```sh
./release.sh <version> --dry-run          # 1. check + build only, changes nothing
./release.sh <version> --notes "What changed"   # 2. publish
```

- `<version>` is `MAJOR.MINOR` or `MAJOR.MINOR.PATCH` and must be greater than the current
  `CFBundleShortVersionString` in `Resources/Info.plist`. Patch for fixes, minor for features.
- Write `--notes` as short user-facing bullet points (what changed for the user, not file names).
  Without `--notes`, GitHub auto-generates notes from commits.

What the script does, in order (it stops on the first error):
1. Preflight: `gh`/`brew` present, `gh` logged in, on `main`, in sync with `origin/main`, clean tree, version is newer.
2. Bumps `CFBundleShortVersionString` to `<version>` and increments `CFBundleVersion` in `Resources/Info.plist`.
3. `./build.sh --release` → `build/Notchodoro-<version>.zip`.
4. Commits "Release v<version>", tags `v<version>`, pushes both.
5. Creates the GitHub Release with the zip, then re-downloads it and checks the sha256.
6. Clones the tap into a temp dir, sets `version` + `sha256` in `Casks/notchodoro.rb`, commits, pushes.
7. `brew update`, `brew audit --cask --online`, and checks `brew info` shows the new version.

Before releasing:
- Commit and push all code changes first (the script refuses a dirty tree).
- Build and launch the app (`./build.sh --install`) to sanity-check the change.
- Make sure testing mode is off.

If it fails partway: fix the cause and re-run the **same** command. It detects an already
bumped + tagged version and resumes from the GitHub Release step (re-uploading the zip and
re-pointing the cask so they always match). Never delete or move a published tag.

Done when: the script prints `Released Notchodoro <version>`, and
`brew info --cask reallyjustalan/tap/notchodoro` shows the new version.

### Signing (not set up yet)
Releases are ad-hoc signed, so users must click "Open Anyway" on first launch (the cask's caveats
say so). If the owner gets an Apple Developer ID, set `DEVELOPER_ID` and `NOTARY_PROFILE`
(see the top of `build.sh`); `release.sh` then produces signed + notarized builds automatically.
Once notarized, remove the `caveats` block from the cask and the "not notarized" note from `README.md`.
