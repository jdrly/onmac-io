# AGENTS.md

Unified monorepo for `onmac.io`: native macOS Metal game ports (`games/`) and `<game>.onmac.io` Astro websites deployed to Cloudflare Pages (`sites/`).

## Layout

- `games/quake/`: native Apple Silicon Metal ports for **Quake (Q1)**, **Quake II (Q2)**, **Quake III Arena (Q3)**, and **Quake Live (QL)** — zero Wine, FEX, Rosetta, or OpenGL translation layers. See `games/quake/AGENTS.md`.
- `packages/shared/` (`@onmac/shared`): shared GitHub Releases loader (supports `tagPrefix` for monorepo releases), Quake catalog metadata, and reusable Astro components (`ReleasesSection.astro`, `FaqSection.astro`, `StructuredData.astro`, `QuakeGameShell.astro`).
- `sites/hub/` (`@onmac/hub`): root hub site at `https://onmac.io` (`onmac-hub`).
- `sites/quake/` (`@onmac/quake`) & `sites/quake1/`..`sites/quakelive/`: Quake landing portals (currently gated off in `.github/workflows/deploy.yml` behind `LIVE_SITES = ['hub']` until launch).

## Shared drivers stay external

Do not merge `FEX`, `wine`, `dxmt`, `mullion`, `d9mt`, or `glmt` into this repo; keep them as separate repos consumed via pinned artifacts (`prebuilt.lock`).

## Release tag prefixes

Releases in `jdrly/onmac-io` use tag prefixes so each game ships independently:
- `quake1-v*` → rebuilds `quake1`, `quake`, `hub`
- `quake2-v*` → rebuilds `quake2`, `quake`, `hub`
- `quake3-v*` → rebuilds `quake3`, `quake`, `hub`
- `quake4-v*` → rebuilds `quake4`, `quake`, `hub`
- `quakelive-v*` → rebuilds `quakelive`, `quake`, `hub`

## Cloudflare tooling

- Use `wrangler` for Pages project creation (`wrangler pages project create onmac-<site> --production-branch=main --force` once) and deploys (`pnpm exec wrangler pages deploy ...`).
- Use `cf` for DNS records, zone settings, and Redirect Rules on `onmac.io` (note `cf pages domains create` does not auto-create the DNS CNAME; add it with `cf dns records create -z onmac.io`).
