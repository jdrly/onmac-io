# Quake on Mac (`games/quake`)

Native Apple Silicon (arm64) Metal ports for Q1, Q2, Q3, and QL. All scripts locate their root relative to themselves (`games/quake/`), so run commands with `cd games/quake`.

## Per-game entrypoints

| Game | Renderer | Patches | Swift Launcher | Main Script | Offline Tests |
|---|---|---|---|---|---|
| **Q1** | `q1mtl/` | `patches/ezquake-metal/` + `patches/ezquake/{0003..0005}` | `app/games/q1native/` | `scripts/q1-metal.zsh` | `test-q1-metal-{source,shaders,bundle,ab,verify}.zsh` |
| **Q2** | `q2mtl/` | `patches/q2pro-metal/` | `app/games/q2native/` | `scripts/q2-metal.zsh` | `test-q2-metal-{source,bundle,validator}.zsh`, `check-q2m-shaders.zsh` |
| **Q3** | `q3mtl/` | `patches/quake3e/` | `app/games/q3native/` | `scripts/q3-native.zsh` | `test-q3-native-{source,bundle}.zsh`, `check-q3mtl-drift.zsh` |
| **QL** | `renderermtl/` | `patches/ioquakezero/` | `app/games/firststart/` | `scripts/ql-native.zsh` | `test-ql-native-{source,bundle}.zsh` |

## Shared components

- `app/kit/`: shared SwiftUI onboarding/window kit (compiled into each game's `FirstStart` binary).
- `glmt/`: minimal standalone LGPL-2.1 helpers only (`host/applauncher.c`, `host/applauncher_handover.h`, `tools/flipread.py`, `LICENSE`) — no OpenGL-to-Metal renderer.
- `scripts/release-native.zsh`, `scripts/release/`, `app/scripts/`: Sparkle 2.10.0 packaging, signing, and appcast checks.
- Detailed per-game docs: `docs/games/{q1-metal,q2-metal,q3-native,ql-native}.md`.

## GitHub Actions

Workflows live at repo root (`.github/workflows/{q1-metal,q2-metal,q3-native,ql-native}.yml`) with `working-directory: games/quake` and path filters scoped to each game.
