import { buildStructuredData, hasDirectDmg, type ReleaseItem } from '@onmac/shared';
import {
  DESCRIPTION,
  IMAGE_ALT,
  PAGE_TITLE,
  RELEASES_URL,
  REPO_URL,
  SITE_NAME,
  SITE_URL,
  faq,
  features,
  requirements,
} from './data.ts';

export function gw2StructuredData(latest?: ReleaseItem): string {
  const home = `${SITE_URL}/`;
  const author = { '@id': `${home}#author` };
  const app = { '@id': `${home}#app` };
  const base = buildStructuredData({
    siteName: SITE_NAME,
    pageTitle: PAGE_TITLE,
    siteDescription: DESCRIPTION,
    siteUrl: SITE_URL,
    imageAlt: IMAGE_ALT,
    dateModified: latest?.publishedAt,
    faq,
  });
  const graph = (base['@graph'] as Record<string, unknown>[]).map((node) =>
    node['@type'] === 'WebPage' ? { ...node, about: app, mainEntity: app } : node,
  );
  graph.push({
    '@type': 'SoftwareApplication',
    ...app,
    name: SITE_NAME,
    url: home,
    description: DESCRIPTION,
    image: `${home}icon-512.png`,
    screenshot: `${home}art/launcher-1922.webp`,
    applicationCategory: 'GameApplication',
    applicationSubCategory: 'MMORPG',
    operatingSystem: 'macOS 26.5 or later',
    processorRequirements: 'Apple silicon (arm64)',
    storageRequirements: '78 GB',
    softwareRequirements: requirements.map(({ text }) => text).join(', '),
    featureList: features.map(({ title, text }) => `${title}: ${text}`),
    isAccessibleForFree: true,
    offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
    author,
    publisher: author,
    softwareHelp: `${REPO_URL}/issues`,
    sameAs: [REPO_URL],
    downloadUrl: latest && hasDirectDmg(latest) ? latest.dmgUrl : `${RELEASES_URL}/latest`,
    ...(latest && {
      softwareVersion: latest.version,
      datePublished: latest.publishedAt.toISOString(),
      releaseNotes: latest.url,
    }),
  });
  return JSON.stringify({ ...base, '@graph': graph }).replace(/</g, '\\u003c');
}
