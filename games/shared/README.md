# `games/shared`

Shared native macOS infrastructure consumed by `games/{quake,quake2,quake3,quake-live}`:

- `applauncher/`: standalone LGPL-2.1 C launcher stub (`applauncher.c`, enables macOS Game Mode), Swift bridging header (`applauncher_handover.h`), frame-pacing trace verifier (`flipread.py`), and `LICENSE`.
- `kit/`: shared SwiftUI onboarding and window kit compiled into each game's `app/FirstStart` binary.
- `scripts/`: `common.zsh`, `platform.zsh`, `release-native.zsh`, `sparkle.zsh` (Sparkle 2.10.0 pin), `entitlements.plist`, `check-bundle.zsh`, `check-appcast.swift`, `testcopy.zsh`.
- `.cache/` (gitignored): shared Sparkle download cache across all games.
