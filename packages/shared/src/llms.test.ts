import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import {
  createHubLlmsResponse,
  htmlToMarkdown,
  renderHubLlms,
  renderQuakeGameLlms,
  renderQuakeHubLlms,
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
      assert.match(md, /https:\/\/gw2onmac\.com\//);
      assert.match(md, /https:\/\/swonmac\.com\/#swtor/);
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
