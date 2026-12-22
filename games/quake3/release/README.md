# Quake III Native for macOS

Quake III Arena (and optional Quake III: Team Arena) running natively on Apple Silicon macOS with a direct Metal 3 renderer (`q3mtl`), native arm64 QVM JIT, and a SwiftUI launcher. Zero OpenGL, Vulkan/MoltenVK, Wine, or Rosetta.

![Quake III Arena on q3dm17 at 3840x2160 with 4x MSAA on Apple Silicon](images/quake3.jpg)

> Unofficial fan project. id Software and Bethesda do not make, endorse, or support it. No copyrighted game data is bundled; bring your own legal copy of Quake III Arena (and optional Team Arena).

## Requirements

- Apple Silicon Mac (`arm64`) running `macOS 15.0+` (Sequoia or later).
- A legal copy of [Quake III Arena](https://store.steampowered.com/app/2200/Quake_III_Arena/) (`baseq3/pak0.pk3` through `pak8.pk3`) from Steam or an existing install.
- Optional [Quake III: Team Arena](https://store.steampowered.com/app/2350/Quake_III_Team_Arena/) (`missionpack/pak0.pk3`, plus optional `pak1.pk3` through `pak3.pk3`).
- About 1 GB of free disk space for the app and imported game files.

## Install & Play

- Open `Quake-III-Native-1.0.1.dmg` (signed with my Developer ID and notarized by Apple) and drag **Quake III Native** to `/Applications`.
- On first launch, import your game files in the launcher:
  - **Download via macOS Steam:** copies `download_depot 2200 2201` (and optional `2350 2351` for Team Arena), opens the Steam console, validates each `.pk3`, and APFS-clones only clean retail paks for `sv_pure 1` servers.
  - **Import from Steam or folder:** detects an existing `Quake 3 Arena` Steam install or accepts any Quake III Arena folder, `baseq3` folder, or `pak0.pk3`.
- Open **Settings** in the launcher to:
  - Install popular mods (`CPMA 1.53`, `CPMA Mappack`, `OSP 1.03a`, `DeFRaG 1.91.27`) in one click or open your Mods folder.
  - Run **Import config**, apply **Starter Config** (competitive defaults keeping your binds, sensitivity, and player model), or **Sync to Mods**.
  - Set FPS cap (`125 (classic)` or `Uncapped`), toggle the Performance HUD (`Shift+F9` / `Shift+F10`), enable Skip launcher on startup (hold Option to show it again), toggle Debug logging, or export redacted diagnostics with **Collect logs**.
- Background updates check `https://quake3.onmac.io/appcast.xml` via [Sparkle](https://sparkle-project.org) at most once a day and prompt only in the launcher.

## Folders

| Folder | Contents |
|---|---|
| `~/Library/Application Support/Quake3` | Configs (`baseq3/q3config.cfg`, `autoexec.cfg`), mods, demos, and screenshots. |
| `~/Library/Application Support/Quakes on Mac/games/quake3/data` | Imported retail `baseq3/pak0.pk3`..`pak8.pk3` and optional `missionpack/`. |
| `~/Library/Logs/Quakes on Mac` | Engine and renderer logs. |

## License

- Port code is under GNU GPL v2 or later ([`LICENSE`](LICENSE)).
- Artwork provenance is documented in [`ART.md`](ART.md); third-party notices ship inside `Contents/Resources/Licenses`.
