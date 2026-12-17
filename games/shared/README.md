# `games/shared`

Shared native macOS infrastructure consumed by `games/{quake,quake2,quake3,quake-live}`:

- `applauncher/`: standalone LGPL-2.1 C launcher stub (`applauncher.c`, enables macOS Game Mode), Swift bridging header (`applauncher_handover.h`), frame-pacing trace verifier (`flipread.py`), and `LICENSE`.
- `kit/`: shared MIT-licensed SwiftUI onboarding and window kit compiled into each game's `app/FirstStart` binary (see `kit/LICENSE` and `kit/README.md`).
- `scripts/`: GPL-2.0 shared build, bundle verification, Sparkle, and release scripts (`common.zsh`, `platform.zsh`, `release-native.zsh`, `sparkle.zsh` pinned to Sparkle 2.10.0, `entitlements.plist`, `check-bundle.zsh`, `check-appcast.swift`, `testcopy.zsh`).
- `.cache/` (gitignored): shared Sparkle download cache across all games.

## Licensing

Components under `games/shared/` use separate licenses (see [`../../LICENSING.md`](../../LICENSING.md) for the full monorepo breakdown):

- `scripts/`: GNU General Public License, version 2 or later ([`LICENSE`](LICENSE)).
- `applauncher/`: GNU Lesser General Public License, version 2.1 or later ([`applauncher/LICENSE`](applauncher/LICENSE)).
- `kit/`: MIT License ([`kit/LICENSE`](kit/LICENSE)), GPL-2.0-compatible when compiled into Quake launchers and reusable across future non-GPL macOS ports. The bundled `kit/Resources/Fonts/BarlowCondensed-Bold.ttf` typeface is licensed separately under SIL OFL 1.1 ([`kit/Resources/Fonts/BarlowCondensed-OFL.txt`](kit/Resources/Fonts/BarlowCondensed-OFL.txt)).
