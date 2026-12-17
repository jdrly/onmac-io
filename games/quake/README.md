# Quake on Mac (Native Metal)

Native Apple Silicon (arm64) Metal port of Quake (ezQuake 3.6.6 + `q1mtl/`), with a native SwiftUI launcher (`app/`). No Wine, FEX, Rosetta, or OpenGL.

- Renderer: `q1mtl/`
- Patches: `patches/ezquake-metal/` and `patches/ezquake/`
- Launcher: `app/` (uses `../shared/kit` and `../shared/applauncher`)
- Build / test / package: `scripts/q1-metal.zsh` and `scripts/test-q1-metal-*.zsh`
- Architecture notes: `docs/q1-metal.md`

## Licensing

The game port code in `games/quake/` (`q1mtl/`, engine patches, scripts, and per-game launcher integration) is licensed under the GNU General Public License, version 2 or later ([`LICENSE`](LICENSE)).

- Shared app launcher (`../shared/applauncher/`): GNU Lesser General Public License, version 2.1 or later ([`../shared/applauncher/LICENSE`](../shared/applauncher/LICENSE)).
- Shared SwiftUI launcher kit (`../shared/kit/`): MIT License ([`../shared/kit/LICENSE`](../shared/kit/LICENSE)).
- Artwork, app icons, and reference Steam assets are excluded from the code licenses; see [`ART.md`](ART.md).
- Third-party licenses for bundled components (ezQuake, NVIDIA FXAA 3.11, SDL2, Sparkle, Barlow Condensed, applauncher, and static dependencies) are included in `Contents/Resources/Licenses` inside the built app.

See [`../../LICENSING.md`](../../LICENSING.md) for full monorepo licensing and trademark disclaimers.
