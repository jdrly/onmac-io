# sites/AGENTS.md

Websites for `onmac.io` and `<game>.onmac.io`, built with Astro + React (`pnpm` workspace) and deployed to Cloudflare Pages (`onmac-<site>`).

## Layout

- `sites/hub/`: `onmac.io` (**live**). Keep copy honest ("My favorite PC games ported to macOS.") and contact links intact (`jandrly.cz` -> `https://www.jandrly.cz/en/`, `jd@jandrly.cz`, `x.com/jdrly_dev`).
- `sites/quake/`, `sites/quake1/`, `sites/quake2/`, `sites/quake3/`, `sites/quake4/`, `sites/quakelive/`: staged game pages, **hidden until launch**.
- `packages/shared/`: `@onmac/shared` reusable GitHub Releases loader and shared UI components.

## Launch gate (strict)

- Do not add `quake*` sites to `LIVE_SITES` in `.github/workflows/deploy.yml`, do not add `quake*.onmac.io` DNS records, and do not deploy `onmac-quake*` Cloudflare Pages projects until explicitly requested for launch.
- Do not modify `gw2onmac.com` or `swonmac.com` (migrated in Phase 2 after Quake launch).

## Verification

- Build affected sites with `pnpm --filter @onmac/<site> build` (or `pnpm -r build` after editing `packages/shared/`).
- Check rendered pages at desktop (`1440px`) and mobile (`390px`) with zero console errors before filing a PR.
- Keep `public/robots.txt` on hidden sites set to `Disallow: /` until launch.
