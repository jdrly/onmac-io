# Quake on Mac (Native Metal)

Native Apple Silicon (arm64) Metal ports for Quake, Quake II, Quake III Arena, and Quake Live.
No Wine, no FEX, no Rosetta, no Apple OpenGL, and no Vulkan translation layers.

| Game | Renderer | Patches | Swift Launcher | Build / Test Script |
|---|---|---|---|---|
| Quake | `q1mtl/` | `patches/ezquake-metal/` + `patches/ezquake/` | `app/games/q1native/` | `scripts/q1-metal.zsh` |
| Quake II | `q2mtl/` | `patches/q2pro-metal/` | `app/games/q2native/` | `scripts/q2-metal.zsh` |
| Quake III Arena | `q3mtl/` | `patches/quake3e/` | `app/games/q3native/` | `scripts/q3-native.zsh` |
| Quake Live | `renderermtl/` | `patches/ioquakezero/` | `app/games/firststart/` | `scripts/ql-native.zsh` |

Shared components:
- `app/kit/` — shared SwiftUI onboarding & window kit
- `glmt/` — minimal standalone LGPL-2.1 helpers only (`host/applauncher.c`, `host/applauncher_handover.h`, `tools/flipread.py`, `LICENSE`)
- `scripts/release-native.zsh` & `scripts/release/` — Sparkle 2.10.0 packaging, signing, and appcast tooling

See `docs/games/` for per-game architecture notes, `LICENSE` (GPL-2.0), `glmt/LICENSE` (LGPL-2.1), and `ART.md` for artwork notices.
