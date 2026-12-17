# Cloudflare for onmac.io

## Before launch

All records below are proxied CNAMEs. The seven Pages projects use the production branch `main`.

| Host | Target | Expected response at / |
| --- | --- | --- |
| `onmac.io` | `onmac-hub.pages.dev` | 200 |
| `www.onmac.io` | `onmac.io` | 301 to the HTTPS apex, preserving path and query |
| `quake.onmac.io` | `onmac-quake.pages.dev` | 302 to Access when signed out |
| `quake1.onmac.io` through `quake4.onmac.io` | corresponding `onmac-quake1.pages.dev` through `onmac-quake4.pages.dev` | same |
| `quakelive.onmac.io` | `onmac-quakelive.pages.dev` | same |

The zone uses Full (strict), Always Use HTTPS, Automatic HTTPS Rewrites, minimum TLS 1.2, TLS 1.3, Brotli and HTTP/3. The Single Redirect rule is **Redirect www to onmac.io**.

### Private previews

Open [quake.onmac.io](https://quake.onmac.io/) or any of the five game hosts and enter the One-time PIN sent to `jd@jandrly.cz`. Two self-hosted Access applications each have one Allow policy for that exact address and only the One-time PIN identity provider. Sessions last 24 hours.

- **OnMac Quake previews** covers all paths on the six Quake custom hosts.
- **OnMac Quake Pages** covers the six direct `onmac-quake*.pages.dev` hosts and each project's wildcard for deployment hashes and branch aliases. Keep this application at launch.

The response header Transform Rule **Keep Quake previews out of search** sets `X-Robots-Tag: noindex, nofollow` on all paths of the six custom hosts. Keep `User-agent: *` and `Disallow: /` in each Quake site's `public/robots.txt` until launch. Neither crawler setting provides access control.

Run `bash scripts/cloudflare-check.sh` with authenticated `cf` (1.1.0), jq and curl 7.84+ with DNS-over-HTTPS support. This read-only **prelaunch** check uses Cloudflare's public resolver to avoid local negative DNS caches. It checks zone settings, DNS, Pages deployments, the www rule, Access policies and signed-out redirects, noindex on the root and robots path, and R2 configuration and preflights. Jan should also verify sign-in and the protected content.

### Public media

The R2 bucket `onmac-media` serves public objects over HTTPS at `media.onmac.io`. Upload only public files. CORS allows GET and HEAD from `https://onmac.io` and `https://*.onmac.io` with Range requests. The empty root returns 404 because it has no index object. For the five gameplay videos, use R2 instead of the 25 MiB Pages file limit. Verify each uploaded key with `curl -I -H 'Origin: https://quake.onmac.io' https://media.onmac.io/KEY` and expect 200 with a matching allow-origin header.

## Deploy an approved preview

Before each approved deployment, record the previous production deployment for rollback and run the prelaunch check. Stop if Access fails. Both routes update the custom domain and Pages URL. Push and release deploys remain gated by `LIVE_SITES = ['hub']`. Manual runs bypass that gate. Choose a single site, since `all` also redeploys the hub.

From the repo root, use Actions → Deploy → Run workflow on main or run

```sh
gh workflow run deploy.yml --ref main -f site=quake1
```

Alternatively, from a clean approved checkout with pnpm and authenticated Wrangler, run

```sh
site=quake1
pnpm install --frozen-lockfile &&
  pnpm --filter "@onmac/$site" build &&
  pnpm exec wrangler pages deploy "sites/$site/dist" --project-name="onmac-$site" --branch=main
```

Confirm the production commit in Pages, repeat the prelaunch check and inspect the signed-in pages at 1440 px and 390 px.

## Launch after Jan approves

1. Verify all six previews and record the working deployment IDs. Keep the header and both Access applications enabled during rollout.
2. In each of the six `sites/quake*/public/robots.txt` files replace `Disallow: /` with `Allow: /`. In `.github/workflows/deploy.yml` set `const LIVE_SITES = ALL_SITES;`. Merge together. Check the Deploy matrix for all six sites and manually dispatch any missed builds.
3. Confirm the new deployments and robots files. Disable the Quake response header rule, then remove only **OnMac Quake previews**. Keep **OnMac Quake Pages** enabled. Leave the CNAMEs and www rule in place.
4. From a signed-out client verify each Quake root returns 200 with the right content, no login, no noindex header or meta tag, and a crawlable `/robots.txt`. Recheck apex 200 and www 301. The prelaunch script should now reject public Quake pages.
5. To roll back, recreate **OnMac Quake previews** with the six exact hosts and PIN policy above and restore the header first. Roll Pages back to the recorded deployments, revert the robots and workflow changes, then repeat the prelaunch check. For a full withdrawal restore the redirect deployments and remove the six Quake CNAMEs.
