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
  version: string;
  title: string;
  publishedAt: string;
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

export async function loadGitHubReleases(options: {
  repo: string;
  name: string;
  token?: string;
}): Promise<ParsedRelease[]> {
  const { repo, name, token = process.env.GITHUB_TOKEN } = options;
  const headers: Record<string, string> = { Accept: 'application/vnd.github.html+json' };
  if (token) headers.Authorization = `Bearer ${token}`;

  const res = await fetch(`https://api.github.com/repos/${repo}/releases?per_page=100`, {
    headers,
  });
  if (res.status === 404) return [];
  if (!res.ok) throw new Error(`GitHub releases of ${repo}: ${res.status} ${res.statusText}`);

  const releases = (await res.json()) as GitHubRelease[];

  return releases
    .filter((r) => !r.draft && !r.prerelease)
    .map((r) => {
      const version = r.tag_name.replace(/^v/, '');
      const dmg = r.assets.find((a) => a.name.endsWith('.dmg'));
      return {
        id: version,
        version,
        title: `${name} ${version}`,
        publishedAt: r.published_at,
        url: r.html_url,
        dmgUrl: dmg?.browser_download_url ?? r.html_url,
        ...parseReleaseNotes(r.body_html ?? ''),
      };
    });
}
