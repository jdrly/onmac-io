# onmac.io

Native Apple Silicon Metal ports for classic PC games, a shared SwiftUI launcher kit, and the [onmac.io](https://onmac.io) Astro websites.

## Ports

All five [Quake on Mac](https://quake.onmac.io/) ports run natively on Apple Silicon (`arm64`) with direct Metal 3 renderers and zero OpenGL, Vulkan, MoltenVK, Wine, or Rosetta translation layers.

| Game | Upstream Engine | Renderer | Minimum OS | License | Website | Docs |
|---|---|---|---|---|---|---|
| Quake | `ezQuake 3.6.9` | `q1mtl` (Metal 3) | macOS 15.0+ | GPL-2.0-or-later | [quake1.onmac.io](https://quake1.onmac.io/) | [`games/quake/README.md`](games/quake/README.md) |
| Quake II | `Q2PRO` | `q2mtl` (Metal 3) | macOS 15.0+ | GPL-2.0-or-later | [quake2.onmac.io](https://quake2.onmac.io/) | [`games/quake2/README.md`](games/quake2/README.md) |
| Quake III Arena | `Quake3e` | `q3mtl` (Metal 3) | macOS 15.0+ | GPL-2.0-or-later | [quake3.onmac.io](https://quake3.onmac.io/) | [`games/quake3/README.md`](games/quake3/README.md) |
| Quake 4 | `openQ4` | `q4mtl` (Metal 3) | macOS 15.0+ | GPL-3.0-or-later | [quake4.onmac.io](https://quake4.onmac.io/) | [`games/quake4/README.md`](games/quake4/README.md) |
| Quake Live | `ioquakezero` | `renderermtl` (Metal 3) | macOS 15.0+ | GPL-2.0-or-later | [quakelive.onmac.io](https://quakelive.onmac.io/) | [`games/quake-live/README.md`](games/quake-live/README.md) |

## Repository Layout

```text
games/
  shared/      Shared SwiftUI launcher kit (MIT), applauncher (LGPL-2.1), build/release scripts (GPL-2.0)
  quake/       Quake native Metal port (ezQuake 3.6.9 + q1mtl + SwiftUI launcher)
  quake2/      Quake II native Metal port (Q2PRO + q2mtl + HUD assets + SwiftUI launcher)
  quake3/      Quake III Arena native Metal port (Quake3e + q3mtl + Q3VM tests + SwiftUI launcher)
  quake4/      Quake 4 native Metal 3 port (openQ4 + q4mtl + q4proto tests + SwiftUI launcher)
  quake-live/  Quake Live native Metal port (ioquakezero + renderermtl + SwiftUI launcher)
packages/
  shared/      Shared Astro GitHub Releases loader and reusable UI components (@onmac/shared)
sites/
  hub/         onmac.io index site
  quake/       Quake series landing site
  quake1..4/   Per-game Astro sites (quake1, quake2, quake3, quake4)
  quakelive/   Quake Live Astro site
```

## Quick Start

Websites (Node.js >= 22.22.0, `pnpm`):

```bash
pnpm install
pnpm dev:hub
pnpm -r build
pnpm check
pnpm test
```

Shared launcher infrastructure and per-game ports:
- Shared kit, C app launcher, and release scripts: [`games/shared/README.md`](games/shared/README.md)
- Website workspace details: [`sites/README.md`](sites/README.md)
- Per-game build and data import instructions: see each game's `README.md` in the table above.

## Contributing

Read [`CONTRIBUTING.md`](CONTRIBUTING.md) before opening an issue or pull request. All commits, PR titles, issue titles, and branches follow Conventional Commits.

## Licensing

Unofficial fan project containing no retail game data. Players must provide their own legal copy of each game. See [`LICENSING.md`](LICENSING.md) for the full breakdown, third-party notices, and trademark disclaimers.

| Path | License | Notice |
|---|---|---|
| `games/quake/`, `games/quake2/`, `games/quake3/`, `games/quake-live/`, `games/shared/scripts/` | GPL-2.0-or-later | Per-directory `LICENSE` |
| `games/quake4/` | GPL-3.0-or-later + DOOM 3 Additional Terms (`src/game/` under Quake 4 SDK EULA) | [`games/quake4/LICENSE`](games/quake4/LICENSE) |
| `games/shared/applauncher/` | LGPL-2.1-or-later | [`games/shared/applauncher/LICENSE`](games/shared/applauncher/LICENSE) |
| `games/shared/kit/`, `sites/*/src/`, `packages/shared/` | MIT (excludes SIL OFL 1.1 fonts and brand/artwork assets) | Per-directory `LICENSE` |
| Brand, site artwork, icons, and per-game artwork | All Rights Reserved / third-party fan art (excluded from code licenses) | [`LICENSING.md`](LICENSING.md) and per-game `ART.md` |
