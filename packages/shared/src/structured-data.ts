import {
  AUTHOR_EMAIL,
  AUTHOR_NAME,
  AUTHOR_WEBSITE_URL,
  AUTHOR_X_URL,
  GITHUB_PROFILE_URL,
  type QuakeFaqItem,
  type QuakeFeature,
} from './quake-catalog.ts';
import { hasDirectDmg, type ReleaseItem } from './releases.ts';

export interface BreadcrumbItem {
  name: string;
  url: string;
}

export interface StandaloneGame {
  id: string;
  name: string;
  url: string;
  repo: string;
  tagline: string;
  description: string;
  minMacOS: string;
  processorRequirements: string;
  requirements: string;
  features: QuakeFeature[];
  keywords: string;
  applicationSubCategory?: string;
  licensePath?: string;
  licenseUrl?: string;
  softwareVersion?: string;
  downloadUrl?: string;
}

export interface StructuredDataApp {
  game: StandaloneGame;
  latest?: ReleaseItem;
  screenshot?: string;
}

export interface StructuredDataListItem {
  name: string;
  url: string;
  description?: string;
}

export interface StructuredDataInput {
  siteName: string;
  siteDescription: string;
  siteUrl: string;
  pageTitle?: string;
  pageType?: 'WebPage' | 'CollectionPage';
  imageAlt?: string;
  dateModified?: Date | string;
  apps?: StructuredDataApp[];
  itemList?: StructuredDataListItem[];
  itemListName?: string;
  faq?: QuakeFaqItem[];
  breadcrumbs?: BreadcrumbItem[];
}

export function gameHomeUrl(game: Pick<StandaloneGame, 'url'>): string {
  return `${game.url.replace(/\/+$/, '')}/`;
}

function resolveLicenseUrl({ repo, licensePath, licenseUrl }: StandaloneGame): string | undefined {
  return licenseUrl ?? (licensePath && `https://github.com/${repo}/blob/main/${licensePath}`);
}

function formatOperatingSystem(game: StandaloneGame): string {
  const version = game.minMacOS.includes('.') ? game.minMacOS : `${game.minMacOS}.0`;
  return `macOS ${version} or later`;
}

function formatDateModified(value: Date | string | undefined): string | undefined {
  if (!value) return undefined;
  if (value instanceof Date) {
    return Number.isNaN(value.getTime()) ? undefined : value.toISOString();
  }
  const trimmed = value.trim();
  return trimmed || undefined;
}

export function buildStructuredData({
  siteName,
  siteDescription,
  siteUrl,
  pageTitle,
  pageType = 'WebPage',
  imageAlt,
  dateModified,
  apps = [],
  itemList = [],
  itemListName,
  faq = [],
  breadcrumbs = [],
}: StructuredDataInput): Record<string, unknown> {
  const home = new URL('/', siteUrl).href;
  const author = { '@id': `${home}#author` };
  const ogImageUrl = new URL('/og.png', home).href;
  const resolvedDateModified = formatDateModified(dateModified);
  const hasExplicitItems = itemList.length > 0;
  const hasAppList = !hasExplicitItems && pageType === 'CollectionPage' && apps.length > 0;
  const hasItemList = hasExplicitItems || hasAppList;

  const mainEntityRef = hasItemList
    ? { '@id': `${home}#itemlist` }
    : apps.length === 1
      ? { '@id': `${home}#${apps[0].game.id}` }
      : undefined;

  const primaryImage: Record<string, unknown> = {
    '@type': 'ImageObject',
    '@id': `${home}#primaryimage`,
    url: ogImageUrl,
    contentUrl: ogImageUrl,
    width: 1200,
    height: 630,
    ...(imageAlt && { caption: imageAlt }),
  };

  const webPageNode: Record<string, unknown> = {
    '@type': pageType,
    '@id': `${home}#webpage`,
    url: home,
    name: pageTitle ?? siteName,
    description: siteDescription,
    inLanguage: 'en',
    isPartOf: { '@id': `${home}#website` },
    primaryImageOfPage: primaryImage,
    ...(mainEntityRef && { about: mainEntityRef, mainEntity: mainEntityRef }),
    ...(breadcrumbs.length > 0 && { breadcrumb: { '@id': `${home}#breadcrumb` } }),
    ...(resolvedDateModified && { dateModified: resolvedDateModified }),
  };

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
    webPageNode,
    ...apps.map(({ game, latest, screenshot }) => {
      const gameHome = gameHomeUrl(game);
      const license = resolveLicenseUrl(game);
      const softwareVersion = game.softwareVersion ?? latest?.version;
      const downloadUrl =
        game.downloadUrl ?? (latest && hasDirectDmg(latest) ? latest.dmgUrl : undefined);
      const gameOgImage = new URL('/og.png', gameHome).href;
      const screenshotUrl = screenshot ? new URL(screenshot, gameHome).href : gameOgImage;
      return {
        '@type': 'SoftwareApplication',
        '@id': `${home}#${game.id}`,
        name: game.name,
        url: gameHome,
        description: `${game.tagline} ${game.description}`,
        image: gameOgImage,
        screenshot: screenshotUrl,
        applicationCategory: 'GameApplication',
        applicationSubCategory: game.applicationSubCategory ?? 'First-Person Shooter',
        operatingSystem: formatOperatingSystem(game),
        processorRequirements: game.processorRequirements,
        softwareRequirements: game.requirements,
        featureList: game.features.map((f) => `${f.title}: ${f.body}`),
        keywords: game.keywords,
        isAccessibleForFree: true,
        offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
        author,
        creator: author,
        publisher: author,
        softwareHelp: `https://github.com/${game.repo}/issues`,
        ...(license && { license }),
        sameAs: [`https://github.com/${game.repo}`],
        ...(softwareVersion && { softwareVersion }),
        ...(latest && {
          datePublished: latest.publishedAt.toISOString(),
          releaseNotes: latest.url,
        }),
        ...(downloadUrl && { downloadUrl }),
      };
    }),
  ];

  if (hasExplicitItems) {
    graph.push({
      '@type': 'ItemList',
      '@id': `${home}#itemlist`,
      name: itemListName ?? siteName,
      numberOfItems: itemList.length,
      itemListElement: itemList.map((entry, index) => ({
        '@type': 'ListItem',
        position: index + 1,
        name: entry.name,
        url: new URL(entry.url, home).href,
        ...(entry.description && { description: entry.description }),
      })),
    });
  } else if (hasAppList) {
    graph.push({
      '@type': 'ItemList',
      '@id': `${home}#itemlist`,
      name: itemListName ?? siteName,
      numberOfItems: apps.length,
      itemListElement: apps.map(({ game }, index) => ({
        '@type': 'ListItem',
        position: index + 1,
        name: game.name,
        url: gameHomeUrl(game),
        item: { '@id': `${home}#${game.id}` },
      })),
    });
  }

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
