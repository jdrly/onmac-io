# onmac.io

Monorepo for `onmac.io` and per-game `<game>.onmac.io` landing sites, built with Astro + Tailwind CSS and deployed to Cloudflare Pages.

## Structure

```text
packages/
  shared/     Shared GitHub Releases loader and common components (@onmac/shared)
sites/
  hub/        onmac.io (index of all Mac ports)
  <game>/     <game>.onmac.io (one Astro site per subdomain)
```

## Development

```bash
pnpm install
pnpm dev:hub
pnpm build
pnpm check
```

## Releases & Deployment

Each site deploys to its own Cloudflare Pages project (`onmac-<site>`) via `.github/workflows/deploy.yml`:

- **Push to `main`:** rebuilds only sites whose folder changed (or all sites if `packages/shared/**` changed).
- **GitHub Release (`repository_dispatch`):** app repos send `event_type=release` with `client_payload[repo]=$GITHUB_REPOSITORY`; the workflow maps the repo to its site(s), fetches releases via `GITHUB_TOKEN` at build time, and deploys.
- **Manual (`workflow_dispatch`):** rebuild `all` or a single site from Actions.

Required GitHub Actions secrets in `jdrly/onmac-io`:
- `CLOUDFLARE_API_TOKEN` (Cloudflare Pages: Edit)
- `CLOUDFLARE_ACCOUNT_ID`
