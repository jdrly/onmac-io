# AGENTS.md

Single pnpm workspace for `onmac.io` and all `<game>.onmac.io` static Astro sites deployed to Cloudflare Pages.

## Layout

- `packages/shared/` (`@onmac/shared`): shared GitHub Releases loader, SEO helpers, and cross-site footer/nav components.
- `sites/hub/` (`@onmac/hub`): root hub site at `https://onmac.io`.
- `sites/<game>/` (`@onmac/<game>`): standalone Astro static site at `https://<game>.onmac.io`.

## Adding a new `<game>.onmac.io` site

1. Create `sites/<game>/` with its own `package.json` (`@onmac/<game>`), `astro.config.mjs` (`site: 'https://<game>.onmac.io'`), layout, and theme.
2. Add the site to `SITES` and (if driven by GitHub Releases) `REPO_MAP` in `.github/workflows/deploy.yml`.
3. Create Cloudflare Pages project `onmac-<game>` (`wrangler pages project create onmac-<game> --production-branch=main --force`), attach `<game>.onmac.io` (`cf pages domains create onmac-<game> --name <game>.onmac.io`), and create its proxied CNAME (`cf dns records create -z onmac.io --body '{"type":"CNAME","name":"<game>.onmac.io","content":"onmac-<game>.pages.dev","proxied":true,"ttl":1}'`).
4. Link `<game>.onmac.io` from `sites/hub/` and link back to `https://onmac.io` in the game site's footer.

## Cloudflare tooling

- Use `wrangler` for Pages project creation and deployments (`pnpm exec wrangler pages deploy ...`).
- Use `cf` for DNS records, zone settings, and Redirect Rules on `onmac.io`.
