# Quake Live (`games/quake-live`)

Native Apple Silicon Metal port of Quake Live (ioquakezero + `renderermtl/`). Run commands from `games/quake-live/`.

- Renderer: `renderermtl/`
- Patches: `patches/ioquakezero/`
- Launcher: `app/` (`zsh app/build.zsh && zsh app/test-handover.zsh`)
- Main script: `scripts/ql-native.zsh`
- Offline tests: `scripts/test-ql-native-{source,bundle}.zsh`
- Architecture notes: `docs/ql-native.md`
- CI: `.github/workflows/ql-native.yml`
