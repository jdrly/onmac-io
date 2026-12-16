# Quake on Mac (Native Metal)

Native Apple Silicon (arm64) Metal port of Quake (ezQuake 3.6.6 + `q1mtl/`), with a native SwiftUI launcher (`app/`). No Wine, FEX, Rosetta, or OpenGL.

- Renderer: `q1mtl/`
- Patches: `patches/ezquake-metal/` and `patches/ezquake/`
- Launcher: `app/` (uses `../shared/kit` and `../shared/applauncher`)
- Build / test / package: `scripts/q1-metal.zsh` and `scripts/test-q1-metal-*.zsh`
- Architecture notes: `docs/q1-metal.md`
