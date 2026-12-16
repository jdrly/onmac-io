# Quake III Arena (`games/quake3`)

Native Apple Silicon Metal port of Quake III Arena (Quake3e + `q3mtl/`). Run commands from `games/quake3/`.

- Renderer: `q3mtl/` (parity against `../quake-live/renderermtl/` checked by `scripts/check-q3mtl-drift.zsh`)
- Patches: `patches/quake3e/`
- Q3VM tests: `tests/q3vm/` (`scripts/test-q3-vm.zsh`)
- Launcher: `app/` (`zsh app/build.zsh && zsh app/test-handover.zsh`)
- Main script: `scripts/q3-native.zsh`
- Offline tests: `scripts/test-q3-native-{source,bundle}.zsh`, `scripts/check-q3mtl-drift.zsh`
- Architecture notes: `docs/q3-native.md`
- CI: `.github/workflows/q3-native.yml`
