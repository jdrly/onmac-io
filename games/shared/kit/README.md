# Launcher Kit

Shared Swift 6 / SwiftUI launcher kit targeting Apple Silicon macOS 15.0+, compiled directly into each port's `app/FirstStart` binary across `games/{quake,quake2,quake3,quake4,quake-live}`.

## Layout

| Path | Purpose |
|---|---|
| `tokens.json` | Design token variables across themes (`ql`, `q4`, `q1`, `q2`, `pack`), radii, and font names. |
| `Sources/Tokens.swift` | Generated from `tokens.json` via `scripts/tokens.py swift`. |
| `Sources/Theme.swift` | Environment `Theme`, font registration (`Kit.registerFonts()`), typography, and icons. |
| `Sources/Controls.swift` | Shared button, switch, segmented control, progress, step, and menu controls. |
| `Sources/Rows.swift` | Panel and row layouts for settings, steps, choices, disclosures, and updates. |
| `Sources/Window.swift` | `LauncherWindow`, `GameStage`, and headless PNG rendering support. |
| `Sources/Backend.swift` | Process helpers and async `BackendRunner` with process-group cancellation. |
| `Sources/AppPlace.swift` | Launch location checks (translocated, disk image, temporary folder) for standalone launchers. |
| `Sources/LauncherProfile.swift` | Profile, sRGB palette, artwork, link types, and 1100x700 shell metrics. |
| `Sources/QuakeProfiles.swift` | Quake presets (`q1`, `q2`, `q3`, `ql`, `q4`) and pack verification state. |
| `Sources/LauncherShell.swift` | Shared 1100x700 dark-only SwiftUI shell, full-bleed artwork scrims, navigation state, Escape focus restoration, modals, notices, and preview-only Prototype Director. |
| `Sources/LauncherStage.swift` | Game-agnostic left-stage views (status, heading, segmented control, source cards, Steam command box, file checks, progress, session readout, action bar, footer). |
| `Sources/LauncherDrawer.swift` | Right-side drawer chrome (512x676, Reduce Transparency support), cards, section headers, switch style, and uniform button width measurement. |
| `Sources/LauncherSettings.swift` | Data-driven Settings drawer with equal-width tabs, uniform action buttons, toggles, menus, and value rows. |
| `Sources/LauncherCommunity.swift` | Community drawer rendering per-game Discord and website links. |
| `Sources/LauncherLegal.swift` | Legal drawer, nested License reader, and bundle `Licenses/` loader. |
| `Sources/LauncherReleases.swift`, `Sources/LauncherReleaseClient.swift` | Patch notes drawer, Markdown block parser, and cached read-only GitHub Releases client. |
| `Sources/LauncherUpdates.swift` | Sparkle updater shared by all five game apps: the `--check-updates` probe, the update marker and the update offer. Needs Sparkle, so it is not in the standalone kit. |
| `Sources/LauncherSteam.swift` | Opens Steam and Finder folders, watches download folders and holds byte progress for the game apps. Not in the standalone kit. |
| `Sources/Gallery.swift` | Component gallery view for visual verification. |
| `Lifecycle/LauncherSession.swift` | Swift wrapper for launcher/game session handoff. |
| `launcher-sources.list` | Ordered list of shipping `Launcher*.swift` files included by per-game `app/build.zsh` scripts. |
| `standalone-base-sources.list` | Base files that a standalone launcher compiles before `launcher-sources.list`. |
| `tools/` | Standalone Swift 6 harnesses for preview rendering, cancellation, release history, and session tests (`-D LAUNCHER_PREVIEW` where applicable). |
| `Resources/Fonts/` | Bundled `BarlowCondensed-Bold.ttf` display font and SIL OFL 1.1 license. |
| `scripts/tokens.py` | Generates and verifies `Sources/Tokens.swift` from `tokens.json`. |
| `scripts/pack-kit.zsh` | Builds and checks the standalone kit archive. |
| `render.zsh`, `test-cancel.zsh`, `test-backend-runner.zsh`, `test-releases.zsh` | macOS Swift 6 warnings-as-errors build, render, cancellation, process runner, and release drawer tests. |

## Standalone launchers

Compile the files in `Sources/` named by `standalone-base-sources.list` and `launcher-sources.list` in the same Swift module as your app. Supply your own `LauncherProfile`. See [the standalone consumer](tools/StandaloneConsumer.swift) for a minimal shell with a pinned `LauncherSegmentedControl`. Give the control two or three options with unique IDs. Left and right arrows skip disabled options. Each disabled reason appears as help and an accessibility hint.

Set `ONMAC_KIT_RESOURCES` to override the resource directory. The kit falls back to `QUAKE_KIT_RESOURCES` and then the app bundle.

`try await BackendRunner.run(executableURL:arguments:environment:timeout:onLine:)` runs a binary directly. Pass a shell URL and the script path as the first argument to run a script. Omit the environment to inherit it. The synchronous `onLine` callback runs serially on a background queue, including the last unterminated line. Keep it short so stdout can continue draining. Launch failures throw. The result contains the last 16 KiB of stderr decoded as UTF-8 and an outcome of `.exited(code)`, `.signalled(signal)`, `.timedOut` or `.cancelled`. A timeout or task cancellation sends TERM to the process group and escalates to KILL after one second if needed. Completion waits for exit and both pipes to close.

## Standalone releases

A `kit-v1.0.0` tag produces `onmac-kit-1.0.0.tar.xz` and its `.sha256` sidecar. Manual runs of Launcher Kit Release default to a dry run. Publishing requires a kit tag. Verify the archive with `shasum -a 256 -c onmac-kit-1.0.0.tar.xz.sha256`, extract it, then run `shasum -a 256 -c MANIFEST.sha256` inside the extracted directory. `VERSION` records the tag and commit on separate lines.

The archive contains just the listed Swift sources, the two lists, tokens and generator, license, version, manifest, and Barlow Condensed with its OFL notice. Update the release allowlist in `scripts/pack-kit.zsh` when changing the standalone source lists.

## Commands

```bash
python3 games/shared/kit/scripts/tokens.py check
```

On Linux with Bash and the Swift 6 toolchain on `PATH`, run the backend, release history, session and app location tests with `bash games/shared/kit/test-linux-core.sh`. Set `SWIFTC` to select a compiler and `CC` to override its bundled Clang.

On Apple Silicon macOS with Xcode:

```bash
zsh games/shared/kit/render.zsh
zsh games/shared/kit/test-cancel.zsh
zsh games/shared/kit/test-backend-runner.zsh
zsh games/shared/kit/test-releases.zsh
zsh games/shared/kit/scripts/pack-kit.zsh kit-v0.0.0-dev work/kit
```

After updating `tokens.json`:

```bash
python3 games/shared/kit/scripts/tokens.py swift
python3 games/shared/kit/scripts/tokens.py check
```

## Licensing

- Source code and tooling: MIT License ([`LICENSE`](LICENSE)), Copyright (c) 2026 Jan Drlý.
- Bundled font (`Resources/Fonts/BarlowCondensed-Bold.ttf`): SIL OFL 1.1 ([`Resources/Fonts/BarlowCondensed-OFL.txt`](Resources/Fonts/BarlowCondensed-OFL.txt)).
- Full monorepo licensing: [`../../../LICENSING.md`](../../../LICENSING.md).
