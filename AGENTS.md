# AGENTS.md

Unified monorepo for `onmac.io`: native macOS Metal game ports (`games/`) and `<game>.onmac.io` Astro websites deployed to Cloudflare Pages (`sites/`).

## Layout

```text
games/
  shared/      Shared SwiftUI kit, applauncher (LGPL-2.1), common/platform/release/Sparkle scripts
  quake/       Quake 1 native Metal port (q1mtl + ezQuake patches + SwiftUI launcher)
  quake2/      Quake II native Metal port (q2mtl + Q2PRO patches + HUD assets + SwiftUI launcher)
  quake3/      Quake III Arena native Metal port (q3mtl + Quake3e patches + Q3VM tests + SwiftUI launcher)
  quake-live/  Quake Live native Metal port (renderermtl + ioquakezero patches + SwiftUI launcher)
packages/
  shared/      Shared Astro GitHub Releases loader and reusable UI components (@onmac/shared)
sites/
  hub/         onmac.io (live)
  quake/       quake.onmac.io + quake1..quakelive.onmac.io (gated off in deploy.yml until launch)
```

Each game under `games/<game>/` has its own `AGENTS.md`, `README.md`, renderer, patches, `app/` launcher, `release/` assets, `scripts/`, and GitHub Actions workflow under `.github/workflows/`.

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
- Use `cf` for DNS records, zone settings, and Redirect Rules on `onmac.io` (`cf pages domains create` does not auto-create the DNS CNAME; add it with `cf dns records create -z onmac.io`).
