import { getCollection } from 'astro:content';
import { hasDirectDmg, latestDmgUrl, sortReleasesDesc, type ReleaseItem } from '@onmac/shared';
import { RELEASES_URL, SITE_DOMAIN } from './data';

function isNewer(candidate: string, stable: string): boolean {
  const a = candidate.split('-')[0].split('.').map(Number);
  const b = stable.split('.').map(Number);
  for (let i = 0; i < Math.max(a.length, b.length); i += 1) {
    const difference = (a[i] ?? 0) - (b[i] ?? 0);
    if (difference) return difference > 0;
  }
  return false;
}

const withCurrentDomain = (text: string) => text.replaceAll('swonmac.com', SITE_DOMAIN);

export async function getReleases() {
  const all: ReleaseItem[] = sortReleasesDesc(
    (await getCollection('releases')).map(({ id, data }) => ({
      id,
      ...data,
      summary: withCurrentDomain(data.summary),
      bodyHtml: withCurrentDomain(data.bodyHtml),
    })),
  );
  const releases = all.filter((release) => !release.prerelease);
  const newest = all.find((release) => release.prerelease && hasDirectDmg(release));
  const latest = releases.at(0);
  const candidate = newest && (!latest || isNewer(newest.version, latest.version)) ? newest : undefined;
  return {
    releases,
    latest,
    candidate,
    modified: all.at(0)?.publishedAt,
    downloadUrl: latestDmgUrl(releases) ?? `${RELEASES_URL}/latest`,
  };
}

export const withHeadingLevel = (html: string, level: number) =>
  html.replace(/<(\/?)h[1-6]\b/g, `<$1h${level}`);

export const formatShortDate = (date: Date) =>
  date.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' });
