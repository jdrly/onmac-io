# Quake 1 (`games/quake`)

Native Apple Silicon Metal port of Quake (ezQuake 3.6.6 + `q1mtl/`). Run commands from `games/quake/`.

- Renderer: `q1mtl/`
- Patches: `patches/ezquake-metal/` + `patches/ezquake/{0003..0005}`
- Launcher: `app/` (`zsh app/build.zsh && zsh app/test-handover.zsh`)
- Main script: `scripts/q1-metal.zsh` (`fetch`, `build`, `install`, `play`, `verify`)
- Offline tests: `scripts/test-q1-metal-{source,shaders,bundle,ab,verify}.zsh`
- Architecture notes: `docs/q1-metal.md`
- CI: `.github/workflows/q1-metal.yml`
