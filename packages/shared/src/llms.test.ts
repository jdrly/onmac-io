import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import {
  createHubLlmsResponse,
  createStandaloneGameLlmsResponse,
  htmlToMarkdown,
  renderHubLlms,
  renderQuakeGameLlms,
  renderQuakeHubLlms,
  renderStandaloneGameLlms,
  type StandaloneGameLlmsOptions,
} from './llms.ts';
import { type QuakeId } from './quake-catalog.ts';
import type { ReleaseItem } from './releases.ts';

const sampleRelease: ReleaseItem = {
  id: 'quake1-1.0.0',
  app: 'quake1',
  appShort: 'Q1',
  version: '1.0.0',
  title: 'Quake on Mac 1.0.0',
  publishedAt: new Date('2026-12-17T12:00:00Z'),
  url: 'https://github.com/jdrly/onmac-io/releases/tag/quake1-v1.0.0',
  dmgUrl: 'https://github.com/jdrly/onmac-io/releases/download/quake1-v1.0.0/Quake-1.0.0.dmg',
  summary: 'Initial native Apple silicon release.',
  bodyHtml:
    '<h3>Native Renderer</h3><ul><li>Added <strong>native macOS</strong> backend with <code>120Hz</code> pacing</li><li>See <a href="https://onmac.io/">onmac.io</a> and <a href="javascript:alert(1)">ignored</a></li></ul>',
};

describe('htmlToMarkdown', () => {
  it('converts release notes HTML to clean Markdown and strips unsafe links', () => {
    const md = htmlToMarkdown(sampleRelease.bodyHtml);
    assert.match(md, /^#### Native Renderer/m);
    assert.match(md, /- Added \*\*native macOS\*\* backend with `120Hz` pacing/);
    assert.match(md, /\[onmac\.io\]\(https:\/\/onmac\.io\/\)/);
    assert.doesNotMatch(md, /javascript:/);
    assert.doesNotMatch(md, /<[a-z]+/i);
  });

  it('converts ordered lists and decodes entities', () => {
    const md = htmlToMarkdown('<ol><li>First &amp; foremost</li><li>Use &lt;autoexec&gt;</li></ol>');
    assert.equal(md, '1. First & foremost\n2. Use <autoexec>');
  });
});

describe('llms.txt generators', () => {
  it('renders hub llms.txt and llms-full.txt with all live portals', async () => {
    for (const variant of ['summary', 'full'] as const) {
      const md = renderHubLlms(variant);
      assert.match(md, /^# onmac\.io/);
      assert.match(md, /\n> .+/);
      assert.match(md, /https:\/\/quake\.onmac\.io\//);
      assert.match(md, /\[Guild Wars 2\]\(https:\/\/gw2\.onmac\.io\/\)/);
      assert.match(md, /\[Star Wars: The Old Republic\]\(https:\/\/swtor\.onmac\.io\/\)/);
      assert.match(md, /\[Star Wars Galaxies: Legends\]\(https:\/\/swonmac\.com\/#swgl\)/);
      assert.doesNotMatch(md, /gw2onmac\.com|swonmac\.com\/#swtor/);
      assert.match(md, /https:\/\/www\.jandrly\.cz\/en\//);
      assert.match(md, /jd@jandrly\.cz/);
      assert.match(md, /https:\/\/x\.com\/jdrly_dev/);
    }

    const res = createHubLlmsResponse('summary');
    assert.equal(res.headers.get('Content-Type'), 'text/markdown; charset=utf-8');
    assert.match(await res.text(), /^# onmac\.io/);
  });

  it('renders Quake hub llms.txt with dynamic release and DMG download URLs', () => {
    const modes: Record<QuakeId, string> = {
      quake1: 'Campaign + Multiplayer',
      quake2: 'Campaign + Multiplayer',
      quake3: 'Arena Multiplayer',
      quake4: 'Campaign + Multiplayer',
      quakelive: 'Online Multiplayer',
    };
    const opts = {
      siteTitle: 'Quake on Mac',
      siteDescription: 'From Quake to Quake Live, native on Apple silicon.',
      releases: [sampleRelease],
      modes,
      questions: [['Do I need Rosetta?', 'No.']] as [string, string][],
      installSteps: [['Install the app', 'Drag to Applications.']] as [string, string][],
    };

    const summary = renderQuakeHubLlms(opts, 'summary');
    assert.match(summary, /^# Quake on Mac/);
    assert.match(summary, /- macOS 15 or later/);
    assert.match(summary, /v1\.0\.0/);
    assert.match(summary, /Quake-1\.0\.0\.dmg/);
    assert.match(summary, /https:\/\/quake4\.onmac\.io\//);

    const full = renderQuakeHubLlms(opts, 'full');
    assert.match(full, /- Operating System: macOS 15 or later/);
    assert.match(full, /### Do I need Rosetta\?/);
    assert.match(full, /#### Native Renderer/);
    assert.doesNotMatch(full, /<ul>|<li>|<strong>/);
  });

  it('renders game llms.txt and llms-full.txt with catalog OS requirements and fallback preview', () => {
    const baseOpts = {
      intro: 'Quake 4, native on Apple silicon',
      offer: 'Take the fight to the Strogg.',
      modes: [['/art/q4-nexus.webp', 'Single player', 'Campaign', 'Fight the Makron.']] as [
        string,
        string,
        string,
        string,
      ][],
      resources: [['QuakeHub', 'Live servers.', 'https://quakehub.net/', 'radio']] as [
        string,
        string,
        string,
        string,
      ][],
      questions: [['Do I need to own Quake 4?', 'Yes.']] as [string, string][],
      launch: {
        version: '1.0.0',
        changes: [{ heading: 'Native renderer', notes: ['Run OpenQ4 natively on Apple silicon.'] }],
      },
      discord: { name: 'PlayQ4', url: 'https://discord.com/invite/HYfMHJXSM7', text: 'Find a duel.' },
    };

    const q4Summary = renderQuakeGameLlms({ ...baseOpts, id: 'quake4', releases: [] }, 'summary');
    assert.match(q4Summary, /macOS 15 or later/);
    assert.match(q4Summary, /Coming soon \(planned v1\.0\.0\)/);
    assert.match(q4Summary, /https:\/\/quake1\.onmac\.io\//);
    assert.doesNotMatch(q4Summary, /\[Quake 4 on Mac\]\(https:\/\/quake4\.onmac\.io\/\)/);

    const q4Full = renderQuakeGameLlms({ ...baseOpts, id: 'quake4', releases: [] }, 'full');
    assert.match(q4Full, /### Planned Quake 4 1\.0\.0 highlights/);
    assert.match(q4Full, /### Do I need to own Quake 4\?/);
    assert.match(q4Full, /### Where can I get help\?/);

    const q1Summary = renderQuakeGameLlms(
      { ...baseOpts, id: 'quake1', releases: [sampleRelease] },
      'summary',
    );
    assert.match(q1Summary, /macOS 15 or later/);
    assert.match(q1Summary, /Quake-1\.0\.0\.dmg/);
  });
});

describe('standalone game llms.txt', () => {
  const swtorRelease = (version: string, date: string, prerelease: boolean): ReleaseItem => ({
    id: version,
    version,
    title: `SWTOR on Mac ${version}`,
    publishedAt: new Date(date),
    url: `https://github.com/jdrly/swtor-on-mac/releases/tag/v${version}`,
    dmgUrl: `https://github.com/jdrly/swtor-on-mac/releases/download/v${version}/SWTOR-${version}.dmg`,
    prerelease,
    summary: `Summary of ${version}.`,
    bodyHtml: '<ul><li>Fixed <strong>frame pacing</strong></li></ul>',
  });
  const older = swtorRelease('0.1.18', '2026-12-24T00:00:00Z', false);
  const stable = swtorRelease('0.1.19', '2026-12-29T15:00:00Z', false);
  const candidate = swtorRelease('1.0.0-rc.1', '2027-01-01T22:00:00Z', true);
  const options: StandaloneGameLlmsOptions = {
    game: {
      id: 'swtor',
      name: 'SWTOR on Mac',
      url: 'https://swtor.onmac.io',
      repo: 'jdrly/swtor-on-mac',
      tagline: 'The Old Republic on Apple silicon.',
      description: 'A Mac launcher for SWTOR.',
      minMacOS: '26',
      processorRequirements: 'Apple Silicon (arm64)',
      requirements: 'Apple Silicon, macOS 26+',
      features: [{ title: 'Metal graphics', body: 'DirectX 9 on Metal.' }],
      keywords: 'SWTOR, macOS',
      applicationSubCategory: 'MMORPG',
    },
    intro: 'Play SWTOR on your Mac.',
    requirements: ['A SWTOR account'],
    engineStack: [['d9mt', 'DirectX 9 to Metal.']],
    installSteps: [
      ['Install the app', 'Drag it to Applications.'],
      ['Play', 'Sign in.'],
    ],
    questions: [['Is it official?', 'No, it is a fan project.']],
    releases: [older, candidate, stable],
    legalNotes: ['Unofficial fan project.'],
  };

  it('renders the summary with stable and newer pre-release downloads', () => {
    const md = renderStandaloneGameLlms(options, 'summary');
    assert.match(md, /^# SWTOR on Mac\n\n> Play SWTOR on your Mac\. A Mac launcher for SWTOR\.\n/);
    assert.match(md, /- Operating System: macOS 26 or later\n- A SWTOR account/);
    assert.match(md, /- \*\*d9mt\*\*: DirectX 9 to Metal\./);
    assert.match(md, /- Latest stable: v0\.1\.19 .*SWTOR-0\.1\.19\.dmg/);
    assert.match(md, /- Latest pre-release: v1\.0\.0-rc\.1 .*SWTOR-1\.0\.0-rc\.1\.dmg/);
    assert.match(md, /1\. \*\*Install the app\*\*.*\n2\. \*\*Play\*\*/);
    assert.match(md, /- \*\*Metal graphics\*\*/);
    assert.match(md, /https:\/\/swtor\.onmac\.io\/llms-full\.txt/);
    assert.match(md, /https:\/\/discord\.gg\//);
    assert.match(md, /jd@jandrly\.cz/);
    assert.doesNotMatch(md, /## FAQ|## Release History|## Legal Notes/);
  });

  it('renders the full variant with FAQ, legal notes, and sorted release history', () => {
    const md = renderStandaloneGameLlms(options, 'full');
    assert.match(md, /^# SWTOR on Mac - Full Documentation/);
    assert.match(md, /### Is it official\?\n\nNo, it is a fan project\./);
    assert.match(md, /## Legal Notes\n\n- Unofficial fan project\./);
    assert.match(md, /- Fixed \*\*frame pacing\*\*/);
    assert.deepEqual(md.match(/^### SWTOR on Mac .*$/gm), [
      '### SWTOR on Mac 1.0.0-rc.1 (Pre-release)',
      '### SWTOR on Mac 0.1.19 (Latest)',
      '### SWTOR on Mac 0.1.18',
    ]);
    assert.doesNotMatch(md, /\n{3,}/);
  });

  it('hides a pre-release that is older than the latest stable release', () => {
    const superseded = swtorRelease('0.1.19-rc.1', '2026-12-28T00:00:00Z', true);
    const md = renderStandaloneGameLlms({ ...options, releases: [superseded, stable] }, 'summary');
    assert.match(md, /- Latest stable: v0\.1\.19 /);
    assert.doesNotMatch(md, /Latest pre-release/);
  });

  it('handles pre-release-only, DMG-less, and empty release lists', () => {
    const only = renderStandaloneGameLlms({ ...options, releases: [candidate] }, 'full');
    assert.match(only, /- Latest stable: No stable release listed yet/);
    assert.match(only, /- Latest pre-release: v1\.0\.0-rc\.1/);
    assert.doesNotMatch(only, /\(Latest\)/);

    const noDmg = renderStandaloneGameLlms(
      { ...options, releases: [{ ...stable, dmgUrl: stable.url }] },
      'full',
    );
    assert.doesNotMatch(noDmg, /Download DMG|Direct DMG Download/);

    const empty = renderStandaloneGameLlms({ ...options, releases: [], legalNotes: undefined }, 'full');
    assert.match(empty, /No releases are listed yet\. Follow https:\/\/github\.com\/jdrly\/swtor-on-mac\/releases\./);
    assert.doesNotMatch(empty, /Latest pre-release|## Legal Notes/);
  });

  it('links every sister site except itself, with or without a trailing slash in the URL', () => {
    for (const url of ['https://swtor.onmac.io', 'https://swtor.onmac.io/']) {
      const md = renderStandaloneGameLlms({ ...options, game: { ...options.game, url } }, 'summary');
      assert.match(md, /\[onmac\.io\]\(https:\/\/onmac\.io\/\)/);
      assert.match(md, /\(https:\/\/quake\.onmac\.io\/\)/);
      assert.match(md, /\(https:\/\/gw2\.onmac\.io\/\)/);
      assert.match(md, /\(https:\/\/swonmac\.com\/#swgl\)/);
      assert.equal(md.match(/\(https:\/\/swtor\.onmac\.io\/\)/g)?.length, 1);
      assert.doesNotMatch(md, /onmac\.io\/\//);
    }
  });

  it('serves the requested variant as Markdown', async () => {
    for (const variant of ['summary', 'full'] as const) {
      const res = createStandaloneGameLlmsResponse(options, variant);
      assert.equal(res.headers.get('Content-Type'), 'text/markdown; charset=utf-8');
      assert.equal(await res.text(), renderStandaloneGameLlms(options, variant));
    }
  });
});
