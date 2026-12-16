# Quake II (`games/quake2`)

Native Apple Silicon Metal port of Quake II (Q2PRO + `q2mtl/`). Run commands from `games/quake2/`.

- Renderer: `q2mtl/`
- Patches: `patches/q2pro-metal/`
- HUD assets: `assets/q2-hud/` (`scripts/gen-q2-hud.py`)
- Launcher: `app/` (`zsh app/build.zsh && zsh app/test-handover.zsh`)
- Main script: `scripts/q2-metal.zsh`
- Offline tests: `scripts/test-q2-metal-{source,bundle,validator}.zsh`, `scripts/check-q2m-shaders.zsh`
- Architecture notes: `docs/q2-metal.md`
- CI: `.github/workflows/q2-metal.yml`
