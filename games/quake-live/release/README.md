# Quake Live Native

![Quake Live running natively at 3840x2160 on Apple Silicon](images/quake-live.jpg)

Play [Quake Live](https://store.steampowered.com/app/282440/) natively on an Apple Silicon Mac running `macOS 15.0` Sequoia or later, powered by pinned [ioquakezero](https://github.com/foressssst/ioquakezero) (`f38a5be1`) and the [renderermtl](../renderermtl/README.md) Metal 3 renderer (zero OpenGL, Vulkan, MoltenVK, Wine, or Rosetta).

> Unofficial fan project, not made, endorsed, or supported by id Software or Bethesda. Contains no retail game data.

## Requirements

- Apple Silicon Mac (`arm64`) running `macOS 15.0` or later.
- Retail copy of Quake Live on Steam and native macOS [Steam](https://store.steampowered.com/about/) for online play (`sv_pure 1`, Workshop maps, VAC) and depot downloads.
- Third-party client note: `ioquakezero` is an unofficial open-source replacement client, so joining VAC-protected servers carries some anti-cheat risk.
- About 1.5 GB of free disk space.

## Install & Play

- Download `Quake-Live-Native-1.0.1.dmg` from the [`quakelive-v1.0.1` release](https://github.com/jdrly/onmac-io/releases/tag/quakelive-v1.0.1) and drag **Quake Live Native** to `/Applications`.
- Open the app and import your retail game files from the launcher:
  - **Download via Steam:** copies `download_depot 282440 282441` and opens `steam://open/console`; once `baseq3/pak00.pk3`, `baseq3/bin.pk3`, and `web.pak` finish, the launcher validates and clones them into the app store.
  - **Existing install or folder:** imports read-only from a Wine or CrossOver Steam bottle, any Quake Live folder, `baseq3`, or `pak00.pk3` directly.
- Click **Play** for native Retina fullscreen with macOS Game Mode enabled.
- Open **Settings** to pick an FPS cap (config, 125, or 250), toggle the Performance HUD, enable **Skip launcher on startup** (hold Option while opening to reopen it), apply **Starter Config** or import an existing config (backed up first), or run **Collect logs** for redacted diagnostics.
- Updates arrive via [Sparkle](https://sparkle-project.org) from `https://quakelive.onmac.io/appcast.xml` at most once a day, offered only at next start.

## Data & License

- Configs, demos, screenshots, and Workshop maps live in `~/Library/Application Support/Quakes on Mac/games/quakelive/home`; logs in `~/Library/Logs/Quakes on Mac`.
- Port code is under GNU GPL v2 or later ([`LICENSE`](LICENSE)), `applauncher` under GNU LGPL v2.1 or later, and the shared SwiftUI launcher kit under MIT; game artwork is excluded ([`ART.md`](ART.md), [`../../../LICENSING.md`](../../../LICENSING.md)).
