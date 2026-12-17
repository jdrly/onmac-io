export interface GitHubReleaseAsset {
  url?: string;
  name: string;
  browser_download_url: string;
}

export interface GitHubRelease {
  tag_name: string;
  html_url: string;
  draft: boolean;
  prerelease: boolean;
  published_at: string;
  body_html?: string;
  assets: GitHubReleaseAsset[];
}

export interface ParsedRelease {
  id: string;
  app?: string;
  appShort?: string;
  version: string;
  title: string;
  publishedAt: string;
  url: string;
  dmgUrl: string;
  summary: string;
  bodyHtml: string;
}

export interface ReleaseItem {
  id: string;
  app?: string;
  appShort?: string;
  version: string;
  title: string;
  publishedAt: Date;
  url: string;
  dmgUrl: string;
  summary: string;
  bodyHtml: string;
}

export function stripTags(html: string): string {
  return html
    .replace(/<[^>]+>/g, '')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/\s+/g, ' ')
    .trim();
}

export function parseReleaseNotes(html: string): { summary: string; bodyHtml: string } {
  let body = html.replace(/<br>\n?/g, ' ').trim();
  body = body.replace(/^<h2[^>]*>[\s\S]*?<\/h2>\s*/, '');
  const firstParagraph = body.match(/^<p>([\s\S]*?)<\/p>\s*/);
  const summary = firstParagraph ? stripTags(firstParagraph[1]) : '';
  if (firstParagraph) body = body.slice(firstParagraph[0].length);
  return { summary, bodyHtml: body };
}

export interface LoadReleasesOptions {
  /** GitHub owner/repo, e.g. "jdrly/onmac-io" or "jdrly/ql-on-mac". */
  repo: string;
  /** Human-readable game name, e.g. "Quake Live on Mac". */
  name: string;
  /** Optional app key for multi-game feeds, e.g. "quakelive". */
  app?: string;
  /** Optional short badge label for multi-game feeds, e.g. "QL". */
  appShort?: string;
  /**
   * Optional tag prefix to filter releases in a monorepo, e.g. "quakelive-v".
   * When omitted, matches all stable releases and strips a leading "v".
   */
  tagPrefix?: string;
  /** Optional asset suffix filter (defaults to ".dmg"). */
  assetSuffix?: string;
  token?: string;
  strictRateLimit?: boolean;
}

const REPO_PATTERN = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/;
const GITHUB_API_ORIGIN = 'https://api.github.com';
const MAX_RELEASE_PAGES = 20;
const releaseCache = new Map<string, Promise<GitHubRelease[]>>();

export function clearReleaseCache(): void {
  releaseCache.clear();
}

export function isHttpsUrl(url: string): boolean {
  try {
    return new URL(url).protocol === 'https:';
  } catch {
    return false;
  }
}

export function isGitHubApiUrl(url: string): boolean {
  try {
    return new URL(url).origin === GITHUB_API_ORIGIN;
  } catch {
    return false;
  }
}

export function parseNextLink(linkHeader: string | null): string | null {
  if (!linkHeader) return null;
  for (const part of linkHeader.split(',')) {
    const match = part.match(/^\s*<([^>]+)>\s*;\s*(.+)$/);
    if (!match) continue;
    const params = match[2].split(';').map((p) => p.trim());
    if (params.some((p) => /^rel\s*=\s*"?next"?$/i.test(p))) {
      return isGitHubApiUrl(match[1]) ? match[1] : null;
    }
  }
  return null;
}

export function filterPublishedReleases(
  releases: ReadonlyArray<GitHubRelease>,
  tagPrefix?: string,
): GitHubRelease[] {
  return releases.filter(
    (r) => !r.draft && !r.prerelease && (!tagPrefix || r.tag_name.startsWith(tagPrefix)),
  );
}

export function hasDirectDmg(release: Pick<ReleaseItem, 'dmgUrl' | 'url'>): boolean {
  return Boolean(release.dmgUrl && release.dmgUrl !== release.url && isHttpsUrl(release.dmgUrl));
}

export function latestDmgUrl(releases: ReadonlyArray<Pick<ReleaseItem, 'dmgUrl' | 'url'>>): string | undefined {
  return releases.find((r) => hasDirectDmg(r))?.dmgUrl;
}

export async function fetchRepoReleases(
  repo: string,
  token?: string,
  strictRateLimit = false,
): Promise<GitHubRelease[]> {
  if (!REPO_PATTERN.test(repo)) {
    throw new Error(`Invalid GitHub repository format: ${repo}`);
  }

  const cacheKey = `${repo}\0${token ?? ''}\0${strictRateLimit ? '1' : '0'}`;
  const cached = releaseCache.get(cacheKey);
  if (cached) return cached;

  const request = (async (): Promise<GitHubRelease[]> => {
    const headers: Record<string, string> = { Accept: 'application/vnd.github.html+json' };
    if (token) headers.Authorization = `Bearer ${token}`;

    const collected: GitHubRelease[] = [];
    const seenUrls = new Set<string>();
    let nextUrl: string | null = `${GITHUB_API_ORIGIN}/repos/${repo}/releases?per_page=100`;

    for (let page = 0; page < MAX_RELEASE_PAGES && nextUrl; page += 1) {
      if (seenUrls.has(nextUrl)) break;
      seenUrls.add(nextUrl);

      let res: Response;
      try {
        res = await fetch(nextUrl, { headers });
      } catch (error) {
        if (!token) return collected;
        throw error;
      }

      if (res.redirected && !isGitHubApiUrl(res.url)) {
        throw new Error(`Refusing redirected GitHub releases response for ${repo}: ${res.url}`);
      }
      if (res.status === 404) return collected;
      if (res.status === 403 || res.status === 429) {
        if (token) {
          const remaining = res.headers.get('x-ratelimit-remaining');
          const retryAfter = res.headers.get('retry-after');
          const details = [
            remaining !== null ? `x-ratelimit-remaining=${remaining}` : '',
            retryAfter ? `retry-after=${retryAfter}` : '',
          ]
            .filter(Boolean)
            .join(', ');
          const suffix = details ? ` (${details})` : '';
          const message = `GitHub releases request for ${repo} returned HTTP ${res.status}${suffix} with GITHUB_TOKEN set; build would fall back to empty releases ("Coming soon")`;
          if (strictRateLimit) throw new Error(message);
          console.warn(`[onmac/shared] ${message}`);
        }
        return collected;
      }
      if (!res.ok) throw new Error(`GitHub releases of ${repo}: ${res.status} ${res.statusText}`);

      const pageItems = (await res.json()) as unknown;
      if (!Array.isArray(pageItems)) {
        throw new Error(`Unexpected GitHub releases payload for ${repo}`);
      }
      collected.push(...(pageItems as GitHubRelease[]));
      nextUrl = parseNextLink(res.headers.get('link'));
    }

    return collected;
  })();

  releaseCache.set(cacheKey, request);
  try {
    return await request;
  } catch (error) {
    releaseCache.delete(cacheKey);
    throw error;
  }
}

export async function loadGitHubReleases(options: LoadReleasesOptions): Promise<ParsedRelease[]> {
  const {
    repo,
    name,
    app,
    appShort,
    tagPrefix,
    assetSuffix = '.dmg',
    token = process.env.GITHUB_TOKEN,
    strictRateLimit = process.env.ONMAC_STRICT_RELEASES === '1' ||
      process.env.ONMAC_STRICT_RELEASES === 'true',
  } = options;

  const releases = await fetchRepoReleases(repo, token, strictRateLimit);

  return filterPublishedReleases(releases, tagPrefix)
    .filter((r) => isHttpsUrl(r.html_url))
    .map((r) => {
      const version = tagPrefix
        ? r.tag_name.slice(tagPrefix.length).replace(/^v/, '')
        : r.tag_name.replace(/^v/, '');
      const dmg = r.assets.find(
        (a) => a.name.endsWith(assetSuffix) && isHttpsUrl(a.browser_download_url),
      );
      const id = app ? `${app}-${version}` : version;
      return {
        id,
        ...(app && { app }),
        ...(appShort && { appShort }),
        version,
        title: `${name} ${version}`,
        publishedAt: r.published_at,
        url: r.html_url,
        dmgUrl: dmg?.browser_download_url ?? r.html_url,
        ...parseReleaseNotes(r.body_html ?? ''),
      };
    });
}

export function sortReleasesDesc<T extends { publishedAt: Date }>(items: T[]): T[] {
  return [...items].sort((a, b) => b.publishedAt.getTime() - a.publishedAt.getTime());
}

/** "December 11, 2026" */
export const formatDate = (d: Date) =>
  d.toLocaleDateString('en-US', { month: 'long', day: 'numeric', year: 'numeric', timeZone: 'UTC' });

/** "December 2026" */
export const formatMonth = (d: Date) =>
  d.toLocaleDateString('en-US', { month: 'long', year: 'numeric', timeZone: 'UTC' });
