# Cloudflare for onmac.io

## Before launch

All records below are proxied CNAMEs. The seven Pages projects use the production branch `main`.

| Host | Target | Expected response at / |
| --- | --- | --- |
| `onmac.io` | `onmac-hub.pages.dev` | 200 |
| `www.onmac.io` | `onmac.io` | 301 to the HTTPS apex, preserving path and query |
| `quake.onmac.io` | `onmac-quake.pages.dev` | 302 to the hub until a preview ships |
| `quake1.onmac.io` through `quake4.onmac.io` | corresponding `onmac-quake1.pages.dev` through `onmac-quake4.pages.dev` | same |
| `quakelive.onmac.io` | `onmac-quakelive.pages.dev` | same |

The zone uses Full (strict), Always Use HTTPS, Automatic HTTPS Rewrites, minimum TLS 1.2, TLS 1.3, Brotli and HTTP/3. The Single Redirect rule is **Redirect www to onmac.io**.

**Anyone can reach the preview URLs.** The response header Transform Rule **Keep Quake previews out of search** sets `X-Robots-Tag: noindex, nofollow` on those six custom hosts. It does not cover `pages.dev`. Keep `User-agent: *` and `Disallow: /` in each Quake site's `public/robots.txt`. The current placeholder deployments redirect even `/robots.txt` to the hub.

Run `bash scripts/cloudflare-check.sh` with authenticated `cf` (1.1.0), jq and curl 7.84+ with DNS-over-HTTPS support. This read-only **prelaunch** check uses Cloudflare's public resolver to avoid local negative DNS caches. It checks the zone, DNS, Pages bindings, redirect rule and HTTPS responses. It accepts a guarded placeholder, a 200 preview with the header and robots restriction, or an Access login redirect. A redirect alone cannot verify who can log in.

## One-time account setup

- **Access** returned `9999 access.api.error.not_enabled`. Jan can [enable Access in Zero Trust](https://developers.cloudflare.com/cloudflare-one/setup/) by choosing a team name and completing Free plan onboarding, including payment details. Then enable One-time PIN and create a self-hosted application covering all six exact Quake hostnames at every path. Allow only `jd@jandrly.cz` via One-time PIN. Verify signed-out redirects and Jan's login. Before deploying confidential content, also restrict direct Pages production and preview URLs or keep the placeholders.
- **R2** returned `10042` from `wrangler r2 bucket list`. Jan needs to activate R2 in the dashboard and complete billing setup. No bucket or media DNS was provisioned here. After activation, recheck the bucket list, create `onmac-media`, attach `media.onmac.io` for public reads and allow CORS GET/HEAD for the apex and the six site origins. Verify HEAD and CORS on an uploaded video. Keep videos above the 25 MiB Pages limit out of site builds.

## Deploy an approved preview

Get separate approval first. Both routes below **replace the production redirect** on the custom domain and Pages URL. Push and release deploys remain gated by `LIVE_SITES = ['hub']`. Manual runs bypass that gate. Choose a single site, since `all` also redeploys the hub.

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

Record the prior production deployment for rollback. Confirm the deployment succeeded in Pages, run the prelaunch check and inspect the actual content at 1440 px and 390 px. A passing placeholder check alone does not prove a deployment happened.

## Launch after Jan approves

1. Verify all six previews and record the working deployment IDs. Keep the header and any Access policy enabled during rollout.
2. In each of the six `sites/quake*/public/robots.txt` files replace `Disallow: /` with `Allow: /`. In `.github/workflows/deploy.yml` set `const LIVE_SITES = ALL_SITES;`. Merge together. Check the Deploy matrix for all six sites and manually dispatch any missed builds.
3. Confirm the new deployments and robots files. Disable the Quake response header rule, then remove any Quake-only Access application. Leave the CNAMEs and www rule in place.
4. From a signed-out client verify each Quake root returns 200 with the right content, no login, no noindex header or meta tag, and a crawlable `/robots.txt`. Recheck apex 200 and www 301. The prelaunch script should now reject public Quake pages.
5. To roll back, restore the header and any Access protection first. Roll Pages back to the recorded deployments, revert the robots and workflow changes, then repeat the prelaunch check. For a full withdrawal restore the redirect deployments and remove the six Quake CNAMEs.
