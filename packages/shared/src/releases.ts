export interface GitHubReleaseAsset {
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
  } = options;

  const headers: Record<string, string> = { Accept: 'application/vnd.github.html+json' };
  if (token) headers.Authorization = `Bearer ${token}`;

  const res = await fetch(`https://api.github.com/repos/${repo}/releases?per_page=100`, {
    headers,
  });
  // Private or not-yet-created repo: render "Coming soon" rather than failing the build.
  if (res.status === 404 || res.status === 403) return [];
  if (!res.ok) throw new Error(`GitHub releases of ${repo}: ${res.status} ${res.statusText}`);

  const releases = (await res.json()) as GitHubRelease[];

  return releases
    .filter((r) => !r.draft && !r.prerelease)
    .filter((r) => (!tagPrefix ? true : r.tag_name.startsWith(tagPrefix)))
    .map((r) => {
      const version = tagPrefix
        ? r.tag_name.slice(tagPrefix.length).replace(/^v/, '')
        : r.tag_name.replace(/^v/, '');
      const dmg = r.assets.find((a) => a.name.endsWith(assetSuffix));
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
