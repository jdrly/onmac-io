import {
  AUTHOR_EMAIL,
  AUTHOR_NAME,
  AUTHOR_WEBSITE_URL,
  AUTHOR_X_URL,
  GITHUB_PROFILE_URL,
  type QuakeFaqItem,
  type QuakeGame,
} from './quake-catalog.ts';
import { hasDirectDmg, type ReleaseItem } from './releases.ts';

export interface BreadcrumbItem {
  name: string;
  url: string;
}

export interface StructuredDataInput {
  siteName: string;
  siteDescription: string;
  siteUrl: string;
  apps?: Array<{ game: QuakeGame; latest?: ReleaseItem }>;
  faq?: QuakeFaqItem[];
  breadcrumbs?: BreadcrumbItem[];
}

export function buildStructuredData({
  siteName,
  siteDescription,
  siteUrl,
  apps = [],
  faq = [],
  breadcrumbs = [],
}: StructuredDataInput): Record<string, unknown> {
  const home = new URL('/', siteUrl).href;
  const author = { '@id': `${home}#author` };

  const graph: Record<string, unknown>[] = [
    {
      '@type': 'WebSite',
      '@id': `${home}#website`,
      url: home,
      name: siteName,
      description: siteDescription,
      inLanguage: 'en',
      publisher: author,
    },
    {
      '@type': 'Person',
      '@id': `${home}#author`,
      name: AUTHOR_NAME,
      url: AUTHOR_WEBSITE_URL,
      email: `mailto:${AUTHOR_EMAIL}`,
      sameAs: [AUTHOR_WEBSITE_URL, GITHUB_PROFILE_URL, AUTHOR_X_URL],
    },
    ...apps.map(({ game, latest }) => ({
      '@type': 'SoftwareApplication',
      '@id': `${home}#${game.id}`,
      name: game.name,
      url: `${game.url}/`,
      description: `${game.tagline} ${game.description}`,
      applicationCategory: 'GameApplication',
      applicationSubCategory: 'First-Person Shooter',
      operatingSystem: `${game.operatingSystem}, ${game.processorRequirements}`,
      processorRequirements: game.processorRequirements,
      softwareRequirements: game.requirements,
      featureList: game.features.map((f) => `${f.title}: ${f.body}`),
      isAccessibleForFree: true,
      offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
      author,
      sameAs: [`https://github.com/${game.repo}`],
      ...(latest && {
        softwareVersion: latest.version,
        datePublished: latest.publishedAt.toISOString(),
        releaseNotes: latest.url,
        ...(hasDirectDmg(latest) && { downloadUrl: latest.dmgUrl }),
      }),
    })),
  ];

  if (breadcrumbs.length > 0) {
    graph.push({
      '@type': 'BreadcrumbList',
      '@id': `${home}#breadcrumb`,
      itemListElement: breadcrumbs.map((crumb, index) => ({
        '@type': 'ListItem',
        position: index + 1,
        name: crumb.name,
        item: new URL(crumb.url, home).href,
      })),
    });
  }

  if (faq.length > 0) {
    graph.push({
      '@type': 'FAQPage',
      '@id': `${home}#faq`,
      mainEntity: faq.map((item) => ({
        '@type': 'Question',
        name: item.q,
        acceptedAnswer: {
          '@type': 'Answer',
          text: item.a.join('\n\n'),
        },
      })),
    });
  }

  return { '@context': 'https://schema.org', '@graph': graph };
}

export function serializeStructuredData(input: StructuredDataInput): string {
  return JSON.stringify(buildStructuredData(input)).replace(/</g, '\\u003c');
}
