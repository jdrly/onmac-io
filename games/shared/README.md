# `games/shared`

Shared Apple Silicon macOS 15.0+ infrastructure used by `games/{quake,quake2,quake3,quake4,quake-live}`:

- `applauncher/`: standalone C launcher (`applauncher.c`, enables macOS Game Mode), handover/session headers (`applauncher_handover.h`, `applauncher_session.h`), flip-trace reader (`flipread.py`), lifecycle recovery scripts, and tests (`test-session.zsh`, `test-recovery.zsh`, `test-profiles.zsh`, `tests/transfer.py`).
- `kit/`: shared SwiftUI launcher shell, design tokens, drawers, and preview/test tools compiled into each game's `FirstStart` binary. See [`kit/README.md`](kit/README.md).
- `scripts/`: shared build, bundle verification, Sparkle (2.10.0), and release scripts (`common.zsh`, `platform.zsh`, `release-native.zsh`, `sparkle.zsh`, `entitlements.plist`, `check-bundle.zsh`, `check-appcast.swift`, `testcopy.zsh`) and their Linux and macOS checks (`test-scripts.zsh`).
- `.cache/` (gitignored): shared Sparkle download cache across all games.

## Verification

```bash
python3 games/shared/kit/scripts/tokens.py check
zsh games/shared/applauncher/test-session.zsh
zsh games/shared/applauncher/test-recovery.zsh
zsh games/shared/applauncher/test-profiles.zsh
python3 games/shared/applauncher/tests/transfer.py
zsh games/shared/scripts/test-scripts.zsh
```

On Apple Silicon macOS with Xcode:

```bash
zsh games/shared/kit/render.zsh
zsh games/shared/kit/test-cancel.zsh
zsh games/shared/kit/test-releases.zsh
```

## Licensing

See [`../../LICENSING.md`](../../LICENSING.md) for full monorepo licensing details:

- `scripts/`: GPL-2.0-or-later ([`LICENSE`](LICENSE)).
- `applauncher/`: LGPL-2.1-or-later ([`applauncher/LICENSE`](applauncher/LICENSE)).
- `kit/`: MIT ([`kit/LICENSE`](kit/LICENSE)), excluding bundled font `kit/Resources/Fonts/BarlowCondensed-Bold.ttf` under SIL OFL 1.1 ([`kit/Resources/Fonts/BarlowCondensed-OFL.txt`](kit/Resources/Fonts/BarlowCondensed-OFL.txt)).
