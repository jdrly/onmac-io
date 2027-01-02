import { getCollection } from 'astro:content';
import { latestDmgUrl, sortReleasesDesc, type ReleaseItem } from '@onmac/shared';
import { RELEASES_URL, SITE_DOMAIN } from './data';

const withCurrentDomain = (text: string) => text.replaceAll('swonmac.com', SITE_DOMAIN);

export async function getReleases() {
  const releases: ReleaseItem[] = sortReleasesDesc(
    (await getCollection('releases'))
      .filter(({ data }) => !data.prerelease)
      .map(({ id, data }) => ({
        id,
        ...data,
        summary: withCurrentDomain(data.summary),
        bodyHtml: withCurrentDomain(data.bodyHtml),
      })),
  );
  const latest = releases.at(0);
  return {
    releases,
    latest,
    modified: latest?.publishedAt,
    downloadUrl: latestDmgUrl(releases) ?? `${RELEASES_URL}/latest`,
  };
}

export const withHeadingLevel = (html: string, level: number) =>
  html.replace(/<(\/?)h[1-6]\b/g, `<$1h${level}`);

export const formatShortDate = (date: Date) =>
  date.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' });
