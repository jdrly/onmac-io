# AGENTS.md

Single pnpm workspace for `onmac.io` and all `<game>.onmac.io` static Astro sites deployed to Cloudflare Pages.

## Layout

- `packages/shared/` (`@onmac/shared`): shared GitHub Releases loader (supports `tagPrefix` for monorepo releases), Quake catalog metadata, and reusable Astro components (`ReleasesSection.astro`, `FaqSection.astro`, `StructuredData.astro`, `QuakeGameShell.astro`).
- `sites/hub/` (`@onmac/hub`): root hub site at `https://onmac.io` (`onmac-hub`).
- `sites/quake/` (`@onmac/quake`): Quake series hub at `https://quake.onmac.io` (`onmac-quake`) with direct downloads and combined filterable release notes.
- `sites/quake1/`..`sites/quakelive/`: per-game portals at `https://quake1.onmac.io`..`https://quakelive.onmac.io` (`onmac-quake1`..`onmac-quakelive`), each with its own `src/styles/global.css` theme tokens and `tagPrefix` (`quake1-v`..`quakelive-v`).

## Release tag prefixes

Releases in `jdrly/onmac-io` use tag prefixes so each game ships independently:
- `quake1-v*` → rebuilds `quake1`, `quake`, `hub`
- `quake2-v*` → rebuilds `quake2`, `quake`, `hub`
- `quake3-v*` → rebuilds `quake3`, `quake`, `hub`
- `quake4-v*` → rebuilds `quake4`, `quake`, `hub`
- `quakelive-v*` → rebuilds `quakelive`, `quake`, `hub`

## Adding a new `<game>.onmac.io` site

1. Create `sites/<game>/` with its own `package.json` (`@onmac/<game>`), `astro.config.mjs` (`site: 'https://<game>.onmac.io'`), layout, and theme.
2. Add the site to `ALL_SITES`, `workflow_dispatch` options, and `TAG_PREFIX_MAP`/`REPO_MAP` in `.github/workflows/deploy.yml`.
3. Create Cloudflare Pages project `onmac-<game>` (`wrangler pages project create onmac-<game> --production-branch=main --force`), attach `<game>.onmac.io` (`cf pages domains create onmac-<game> --name <game>.onmac.io`), and create its proxied CNAME (`cf dns records create -z onmac.io --body '{"type":"CNAME","name":"<game>.onmac.io","content":"onmac-<game>.pages.dev","proxied":true,"ttl":1}'`).
4. Link `<game>.onmac.io` from `sites/hub/` and link back to `https://onmac.io` in the game site's footer.

## Cloudflare tooling

- Use `wrangler` for Pages project creation and deployments (`pnpm exec wrangler pages deploy ...`).
- Use `cf` for DNS records, zone settings, and Redirect Rules on `onmac.io`.
