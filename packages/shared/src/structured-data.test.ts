import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { QUAKE_GAMES, QUAKE_LIST } from './quake-catalog.ts';
import type { ReleaseItem } from './releases.ts';
import { buildStructuredData, serializeStructuredData, type StandaloneGame } from './structured-data.ts';

const sampleRelease: ReleaseItem = {
  id: 'quake4-1.0.0',
  app: 'quake4',
  appShort: 'Q4',
  version: '1.0.0',
  title: 'Quake 4 on Mac 1.0.0',
  publishedAt: new Date('2026-12-17T12:00:00Z'),
  url: 'https://github.com/jdrly/onmac-io/releases/tag/quake4-v1.0.0',
  dmgUrl: 'https://github.com/jdrly/onmac-io/releases/download/quake4-v1.0.0/Quake4-1.0.0.dmg',
  summary: 'Initial native Metal 3 release.',
  bodyHtml: '<p>Native Apple silicon build.</p>',
};

describe('structured data', () => {
  it('builds linked WebPage, enriched SoftwareApplication, BreadcrumbList, and FAQPage for game sites', () => {
    const doc = buildStructuredData({
      siteName: 'Quake 4 on Mac',
      pageTitle: 'Quake 4 on Mac - Native Metal port for Apple silicon',
      siteDescription: QUAKE_GAMES.quake4.description,
      siteUrl: 'https://quake4.onmac.io',
      imageAlt: 'Quake 4 on Mac: native port for Apple silicon.',
      dateModified: sampleRelease.publishedAt,
      apps: [{ game: QUAKE_GAMES.quake4, latest: sampleRelease, screenshot: '/art/q4-day.webp' }],
      breadcrumbs: [
        { name: 'onmac.io', url: 'https://onmac.io/' },
        { name: 'Quake on Mac', url: 'https://quake.onmac.io/' },
        { name: 'Quake 4 on Mac', url: 'https://quake4.onmac.io/' },
      ],
      faq: [{ q: 'Does it include assets?', a: ['No.'] }],
    });

    const graph = doc['@graph'] as Record<string, unknown>[];
    const types = graph.map((node) => node['@type']);
    assert.deepEqual(types, [
      'WebSite',
      'Person',
      'WebPage',
      'SoftwareApplication',
      'BreadcrumbList',
      'FAQPage',
    ]);

    const page = graph.find((n) => n['@type'] === 'WebPage')!;
    assert.equal(page['@id'], 'https://quake4.onmac.io/#webpage');
    assert.deepEqual(page.isPartOf, { '@id': 'https://quake4.onmac.io/#website' });
    assert.deepEqual(page.about, { '@id': 'https://quake4.onmac.io/#quake4' });
    assert.deepEqual(page.mainEntity, { '@id': 'https://quake4.onmac.io/#quake4' });
    assert.deepEqual(page.breadcrumb, { '@id': 'https://quake4.onmac.io/#breadcrumb' });
    assert.equal(page.inLanguage, 'en');
    assert.equal(page.dateModified, '2026-12-17T12:00:00.000Z');
    assert.deepEqual(page.primaryImageOfPage, {
      '@type': 'ImageObject',
      '@id': 'https://quake4.onmac.io/#primaryimage',
      url: 'https://quake4.onmac.io/og.png',
      contentUrl: 'https://quake4.onmac.io/og.png',
      width: 1200,
      height: 630,
      caption: 'Quake 4 on Mac: native port for Apple silicon.',
    });

    const app = graph.find((n) => n['@type'] === 'SoftwareApplication')!;
    assert.equal(app.operatingSystem, 'macOS 15.0 or later');
    assert.equal(app.processorRequirements, 'Apple Silicon (arm64)');
    assert.equal(app.image, 'https://quake4.onmac.io/og.png');
    assert.equal(app.screenshot, 'https://quake4.onmac.io/art/q4-day.webp');
    assert.deepEqual(app.author, { '@id': 'https://quake4.onmac.io/#author' });
    assert.deepEqual(app.creator, { '@id': 'https://quake4.onmac.io/#author' });
    assert.deepEqual(app.publisher, { '@id': 'https://quake4.onmac.io/#author' });
    assert.equal(app.softwareHelp, 'https://github.com/jdrly/onmac-io/issues');
    assert.equal(app.license, 'https://github.com/jdrly/onmac-io/blob/main/games/quake4/LICENSE');
    assert.equal(app.keywords, QUAKE_GAMES.quake4.keywords);
    assert.equal(app.downloadUrl, sampleRelease.dmgUrl);
    assert.equal(app.releaseNotes, sampleRelease.url);

    const person = graph.find((n) => n['@type'] === 'Person')!;
    assert.equal(person.url, 'https://www.jandrly.cz/en/');
    assert.equal(person.email, 'mailto:jd@jandrly.cz');
  });

  it('builds CollectionPage and ItemList for onmac.io with only live ports and zero Quake URLs', () => {
    const doc = buildStructuredData({
      siteName: 'onmac.io',
      pageTitle: 'onmac.io - My favorite PC games ported to macOS',
      pageType: 'CollectionPage',
      siteDescription: 'Mac game ports and Metal launchers for Apple silicon by Jan Drlý.',
      siteUrl: 'https://onmac.io',
      itemListName: 'Games on Mac',
      itemList: [
        {
          name: 'Guild Wars 2',
          url: 'https://gw2.onmac.io/',
          description: 'Play through Steam or ArenaNet launcher.',
        },
        {
          name: 'Star Wars: The Old Republic',
          url: 'https://swtor.onmac.io/',
          description: 'DirectX 9 running on Metal.',
        },
        {
          name: 'Star Wars Galaxies: Legends',
          url: 'https://swonmac.com/#swgl',
          description: 'Launcher built for SWG Legends.',
        },
      ],
      breadcrumbs: [{ name: 'onmac.io', url: 'https://onmac.io/' }],
    });

    const graph = doc['@graph'] as Record<string, unknown>[];
    const page = graph.find((n) => n['@type'] === 'CollectionPage')!;
    assert.equal(page['@id'], 'https://onmac.io/#webpage');
    assert.deepEqual(page.mainEntity, { '@id': 'https://onmac.io/#itemlist' });
    assert.equal('dateModified' in page, false);

    const list = graph.find((n) => n['@type'] === 'ItemList')!;
    assert.equal(list.numberOfItems, 3);
    const items = list.itemListElement as Record<string, unknown>[];
    assert.deepEqual(
      items.map((item) => [item.position, item.name, item.url]),
      [
        [1, 'Guild Wars 2', 'https://gw2.onmac.io/'],
        [2, 'Star Wars: The Old Republic', 'https://swtor.onmac.io/'],
        [3, 'Star Wars Galaxies: Legends', 'https://swonmac.com/#swgl'],
      ],
    );
    for (const item of items) {
      assert.equal('item' in item, false);
    }
    assert.equal(
      graph.some((n) => n['@type'] === 'SoftwareApplication'),
      false,
    );

    const serialized = JSON.stringify(doc);
    assert.doesNotMatch(serialized, /quake\d*\.onmac\.io|quakelive\.onmac\.io/i);
  });

  it('builds CollectionPage and ItemList referencing all 5 Quake SoftwareApplications on Quake hub', () => {
    const doc = buildStructuredData({
      siteName: 'Quake on Mac',
      pageType: 'CollectionPage',
      siteDescription: 'Five native Metal ports for Apple silicon.',
      siteUrl: 'https://quake.onmac.io',
      itemListName: 'Quake games on Mac',
      apps: QUAKE_LIST.map((game) => ({ game })),
      breadcrumbs: [
        { name: 'onmac.io', url: 'https://onmac.io/' },
        { name: 'Quake on Mac', url: 'https://quake.onmac.io/' },
      ],
    });

    const graph = doc['@graph'] as Record<string, unknown>[];
    const apps = graph.filter((n) => n['@type'] === 'SoftwareApplication');
    assert.equal(apps.length, 5);
    assert.deepEqual(
      apps.map((a) => a.license),
      [
        'https://github.com/jdrly/onmac-io/blob/main/games/quake/LICENSE',
        'https://github.com/jdrly/onmac-io/blob/main/games/quake2/LICENSE',
        'https://github.com/jdrly/onmac-io/blob/main/games/quake3/LICENSE',
        'https://github.com/jdrly/onmac-io/blob/main/games/quake4/LICENSE',
        'https://github.com/jdrly/onmac-io/blob/main/games/quake-live/LICENSE',
      ],
    );

    const list = graph.find((n) => n['@type'] === 'ItemList')!;
    assert.equal(list.numberOfItems, 5);
    const items = list.itemListElement as Record<string, unknown>[];
    assert.deepEqual(
      items.map((entry) => entry.item),
      QUAKE_LIST.map((game) => ({ '@id': `https://quake.onmac.io/#${game.id}` })),
    );
  });

  it('describes standalone games with their own category, license, and release overrides', () => {
    const game: StandaloneGame = {
      id: 'gw2',
      name: 'GW2 on Mac',
      url: 'https://gw2.onmac.io',
      repo: 'jdrly/gw2-on-mac',
      tagline: 'Guild Wars 2 on Apple silicon.',
      description: 'A Mac launcher for Guild Wars 2.',
      minMacOS: '26.1',
      processorRequirements: 'Apple Silicon (arm64)',
      requirements: 'Apple Silicon, macOS 26.1+',
      features: [{ title: 'Metal', body: 'DirectX 11 on Metal.' }],
      keywords: 'Guild Wars 2, macOS',
      applicationSubCategory: 'MMORPG',
    };
    const appNode = (overrides: Partial<StandaloneGame>, latest?: ReleaseItem) => {
      const doc = buildStructuredData({
        siteName: 'GW2 on Mac',
        siteDescription: game.description,
        siteUrl: 'https://gw2.onmac.io',
        apps: [{ game: { ...game, ...overrides }, latest }],
      });
      const graph = doc['@graph'] as Record<string, unknown>[];
      return graph.find((n) => n['@type'] === 'SoftwareApplication')!;
    };

    const bare = appNode({});
    assert.equal(bare['@id'], 'https://gw2.onmac.io/#gw2');
    assert.equal(bare.applicationSubCategory, 'MMORPG');
    assert.equal(bare.operatingSystem, 'macOS 26.1 or later');
    for (const key of ['license', 'softwareVersion', 'downloadUrl', 'releaseNotes']) {
      assert.equal(key in bare, false);
    }

    assert.equal(
      appNode({ applicationSubCategory: undefined }).applicationSubCategory,
      'First-Person Shooter',
    );
    assert.equal(appNode({ url: 'https://gw2.onmac.io/' }).url, 'https://gw2.onmac.io/');
    assert.equal(
      appNode({ licensePath: 'LICENSE' }).license,
      'https://github.com/jdrly/gw2-on-mac/blob/main/LICENSE',
    );
    assert.equal(
      appNode({ licensePath: 'LICENSE', licenseUrl: 'https://example.com/license' }).license,
      'https://example.com/license',
    );

    const live = appNode({}, sampleRelease);
    assert.equal(live.softwareVersion, '1.0.0');
    assert.equal(live.downloadUrl, sampleRelease.dmgUrl);
    assert.equal('downloadUrl' in appNode({}, { ...sampleRelease, dmgUrl: sampleRelease.url }), false);

    const pinned = appNode(
      { softwareVersion: '0.2.4', downloadUrl: 'https://example.com/GW2.dmg' },
      sampleRelease,
    );
    assert.equal(pinned.softwareVersion, '0.2.4');
    assert.equal(pinned.downloadUrl, 'https://example.com/GW2.dmg');
  });

  it('escapes script-breaking characters in serialized JSON-LD', () => {
    const raw = serializeStructuredData({
      siteName: 'Test </script><script>',
      siteDescription: 'Desc',
      siteUrl: 'https://onmac.io',
    });
    assert.doesNotMatch(raw, /<\/script>/);
    const parsed = JSON.parse(raw);
    assert.equal(parsed['@graph'][0].name, 'Test </script><script>');
  });
});
