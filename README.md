# onmac.io

Unified monorepo for `onmac.io`: native Apple Silicon macOS Metal game ports (`games/`), shared SwiftUI launcher infrastructure (`games/shared/`), and `onmac.io` / `<game>.onmac.io` Astro websites deployed to Cloudflare Pages (`sites/` and `packages/shared/`).

## Structure

```text
games/
  shared/      Shared SwiftUI launcher kit (MIT), applauncher (LGPL-2.1), and build/release scripts (GPL-2.0)
  quake/       Quake native Metal port (ezQuake + q1mtl + SwiftUI launcher)
  quake2/      Quake II native Metal port (Q2PRO + q2mtl + HUD assets + SwiftUI launcher)
  quake3/      Quake III Arena native Metal port (Quake3e + q3mtl + Q3VM tests + SwiftUI launcher)
  quake4/      Quake 4 native Metal 3 port (openQ4 + q4mtl + q4proto tests + SwiftUI launcher)
  quake-live/  Quake Live native Metal port (ioquakezero + renderermtl + SwiftUI launcher)
packages/
  shared/      Shared GitHub Releases loader and reusable Astro/React components (@onmac/shared)
sites/
  hub/         onmac.io (index of all Mac ports)
  <game>/      <game>.onmac.io (one Astro site per subdomain)
scripts/       Root repository helper scripts (Cloudflare checks, etc.)
media/         Video production scripts, shotlists, and capture pipeline notes
social/        Launch posts, release announcements, and social drafts
```

Each game under `games/<game>/` carries its own `README.md`, `LICENSE`, `ART.md`, Metal renderer, engine patches, SwiftUI `app/` launcher, and build/test scripts.

## Web Development

```bash
pnpm install
pnpm dev:hub
pnpm build
pnpm check
pnpm test
```

## Releases & Deployment

Each site deploys to its own Cloudflare Pages project (`onmac-<site>`) via `.github/workflows/deploy.yml`:

- **Push to `main`:** rebuilds only live sites whose folder changed (or all live sites if `packages/shared/` changed).
- **GitHub Release (`release` or `repository_dispatch`):** game release tags (`quake1-v*`, `quake2-v*`, `quake3-v*`, `quake4-v*`, `quakelive-v*`) or `event_type=release` rebuild the affected site(s) and fetch release metadata via `GITHUB_TOKEN` at build time.
- **Manual (`workflow_dispatch`):** rebuild `all` or a single site from Actions.

Required GitHub Actions secrets in `jdrly/onmac-io`:
- `CLOUDFLARE_API_TOKEN` (Cloudflare Pages: Edit)
- `CLOUDFLARE_ACCOUNT_ID`

## Licensing

Different parts of this monorepo use different licenses. See [`LICENSING.md`](LICENSING.md) for the full component table, third-party bundled notices, and trademark disclaimers:

- **Game ports (`games/quake/`, `games/quake2/`, `games/quake3/`, `games/quake-live/`) and `games/shared/scripts/`:** GNU General Public License, version 2 or later (`GPL-2.0-or-later`).
- **Quake 4 port (`games/quake4/`):** GNU General Public License, version 3 or later (`GPL-3.0-or-later`, matching upstream `openQ4` with DOOM 3 Additional Terms; game module under Quake 4 SDK EULA).
- **Shared app launcher (`games/shared/applauncher/`):** GNU Lesser General Public License, version 2.1 or later ([`games/shared/applauncher/LICENSE`](games/shared/applauncher/LICENSE)).
- **Shared SwiftUI launcher kit (`games/shared/kit/`):** MIT License ([`games/shared/kit/LICENSE`](games/shared/kit/LICENSE)), excluding bundled third-party font software under SIL OFL 1.1.
- **Website and shared package code (`sites/*/src/`, `packages/shared/`, `scripts/`):** MIT License ([`sites/LICENSE`](sites/LICENSE), [`packages/shared/LICENSE`](packages/shared/LICENSE)), excluding non-code brand/artwork assets and bundled third-party fonts.
- **Brand, artwork, OG cards, favicons, icons, media, and social copy (`o.` mark, `onmac.io` brand, `sites/*/public/art/`, `sites/*/public/og.png`, `sites/*/public/favicon*`, `sites/*/public/icon-*`, `media/`, `social/`):** All Rights Reserved (Copyright (c) 2026 Jan Drlý), explicitly excluded from MIT, GPL-2.0, and LGPL-2.1. Quake game and character artwork remains unofficial fan art or third-party material per each game's `ART.md`.
