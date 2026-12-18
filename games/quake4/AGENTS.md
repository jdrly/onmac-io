# Quake 4 (`games/quake4`)

Native Apple Silicon Metal 3 port of Quake 4 (pinned `openQ4` + `q4mtl/`). Run commands from `games/quake4/`.

- Renderer: `q4mtl/` (direct Metal 3 + precompiled `q4mtl.metallib`, GPL-3.0-or-later)
- Patches: `patches/openq4/` (49 ordered patches on pinned `openQ4` commit `846507f8`)
- Protocol & competitive tests: `tools/q4proto/` (`scripts/q4-proto-harness.zsh`), `tools/q4m_bench_4k.py`
- Launcher: `app/` (`zsh app/build.zsh && zsh app/test-handover.zsh`)
- Release assets & notes: `release/` (`AppIcon.icon`, `release-notes/1.0.0.md`, `ART.md`)
- Main script: `scripts/q4-metal.zsh` (`verify`, `verify-mac`, `metal-probe`, `fetch`, `deps`, `build`, `audit`, `shadercheck`, `fixture`, `smoke`, `soak`, `shot`, `arbscan`, `bundle`, `bundle-dry`)
- Real-Mac Metal 3 gate: run `zsh games/quake4/scripts/q4-metal.zsh verify-mac` on bare-metal Apple Silicon for major renderer/engine changes (fails closed on VMs/paravirtual GPUs and blocks if a game or Media Creation capture is active)
- Offline & static checks: `scripts/check-q4m-patches.zsh`, `scripts/check-q4m-shaders.zsh`, `scripts/test-q4-config.zsh`, `scripts/test-q4-native-bundle.zsh`, `scripts/release/quake4-native.zsh`
- Architecture notes: `docs/q4-metal.md`, `docs/q4-proto285.md`, `docs/q4max-wire-spec.md`
- CI: `.github/workflows/q4-metal.yml`

## Guardrails

- Zero OpenGL, zero `glmt`, zero Vulkan/MoltenVK, zero ANGLE, zero Wine, and zero Rosetta in our Metal build and `Quake 4 Native.app`.
- Never commit retail Quake 4 assets (`*.pk4`, `*.vfp`, `*.map`, `*.proc`) or anything under `work/`.
- `q4mtl/` files are GPL-3.0-or-later (matching `openQ4`). Upstream `LICENSING.md` (GPLv3 engine + DOOM 3 Additional Terms + Quake 4 SDK EULA for `src/game/`) stays intact.
