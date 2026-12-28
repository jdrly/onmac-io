# Quake II Native for macOS

Play classic 1997 [Quake II](https://store.steampowered.com/app/2320/) natively on Apple Silicon Macs running `macOS 15.0+` with [Q2PRO](https://github.com/q2pro/q2pro) and a built-in Metal 3 renderer (`q2mtl`). No OpenGL, Vulkan, Wine, or Rosetta required.

## Requirements

- Apple Silicon (`arm64`) Mac running `macOS 15.0` (Sequoia) or later.
- Your own Quake II game files (macOS Steam, existing folder, or CD copy), or the free 1998 id Software demo. No retail game data is bundled.

## Install & Play

- Download `Quake-II-Native-1.0.0.dmg` from [quake2.onmac.io](https://quake2.onmac.io) or [GitHub Releases](https://github.com/jdrly/onmac-io/releases), drag **Quake II Native** to `/Applications`, and open it.
- Choose a game source in the launcher:
  - **macOS Steam**: copies `download_depot 2320 2321`, opens the Steam console, and imports `baseq2` automatically (about 4 GB download, about 6 GB on disk; the remaster is skipped).
  - **Folder**: select any folder containing `baseq2` (or `baseq2` itself).
  - **Free Demo**: downloads and verifies id Software's 1998 3-map demo.
- Click **Play**. Fresh profiles apply the **Starter** preset (4x MSAA, raw mouse input, 110 FOV, bright-green opponents, HTTP downloads); the app defaults to a 240 fps cap. Hold **Option** on launch to reopen the setup window if skipped.
- Start a local deathmatch with 1-8 bots under **Multiplayer > Start Server**, or browse online servers via **Server Browser > browse q2servers.com**.

## Data, Logs & Updates

- Game data and configs: `~/Library/Application Support/Quakes on Mac/games/quake2-metal/`.
- Logs: `~/Library/Logs/Quakes on Mac/`. Use **Collect Logs** in the launcher to create a local redacted diagnostic ZIP.
- Signed builds check for updates automatically via Sparkle (`https://quake2.onmac.io/appcast.xml`).

## License & Source

- Source code and issue tracker: [github.com/jdrly/onmac-io](https://github.com/jdrly/onmac-io).
- Code is licensed under GPL-2.0-or-later ([LICENSE](../LICENSE)); bundled third-party notices are in `Contents/Resources/Licenses`. Artwork is excluded from code licenses (see [ART.md](ART.md)).
- Unofficial fan project, not made, endorsed, or supported by id Software LLC or Bethesda Softworks LLC.
