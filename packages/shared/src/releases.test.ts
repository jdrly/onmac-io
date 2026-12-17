import assert from 'node:assert/strict';
import { afterEach, describe, it } from 'node:test';
import {
  clearReleaseCache,
  hasDirectDmg,
  isHttpsUrl,
  latestDmgUrl,
  loadGitHubReleases,
  parseNextLink,
  parseReleaseNotes,
  sortReleasesDesc,
  stripTags,
  type GitHubRelease,
} from './releases.ts';

const originalFetch = globalThis.fetch;
const originalWarn = console.warn;
const originalStrictEnv = process.env.ONMAC_STRICT_RELEASES;

afterEach(() => {
  globalThis.fetch = originalFetch;
  console.warn = originalWarn;
  if (originalStrictEnv === undefined) {
    delete process.env.ONMAC_STRICT_RELEASES;
  } else {
    process.env.ONMAC_STRICT_RELEASES = originalStrictEnv;
  }
  clearReleaseCache();
});

describe('releases helpers', () => {
  it('strips HTML tags and decodes common entities', () => {
    assert.equal(stripTags('<p>Quake &amp; <strong>Native</strong> &lt;3&gt;</p>'), 'Quake & Native <3>');
  });

  it('extracts summary paragraph and strips leading h2 from release notes', () => {
    const parsed = parseReleaseNotes(
      '<h2>Quake 1.0.0</h2><p>First Apple silicon build.</p><h3>Changes</h3><ul><li>Native renderer</li></ul>',
    );
    assert.equal(parsed.summary, 'First Apple silicon build.');
    assert.equal(parsed.bodyHtml, '<h3>Changes</h3><ul><li>Native renderer</li></ul>');
  });

  it('sorts releases newest first without mutating input', () => {
    const items = [
      { id: 'old', publishedAt: new Date('2026-01-01T00:00:00Z') },
      { id: 'new', publishedAt: new Date('2026-12-01T00:00:00Z') },
    ];
    const sorted = sortReleasesDesc(items);
    assert.deepEqual(
      sorted.map((r) => r.id),
      ['new', 'old'],
    );
    assert.equal(items[0].id, 'old');
  });

  it('validates https URLs and detects direct DMG releases', () => {
    assert.equal(isHttpsUrl('https://github.com/jdrly/onmac-io/releases/download/q1/q1.dmg'), true);
    assert.equal(isHttpsUrl('javascript:alert(1)'), false);
    assert.equal(isHttpsUrl('http://example.com/a.dmg'), false);

    const direct = {
      url: 'https://github.com/jdrly/onmac-io/releases/tag/quake1-v1.0.0',
      dmgUrl: 'https://github.com/jdrly/onmac-io/releases/download/quake1-v1.0.0/Quake.dmg',
    };
    const fallback = {
      url: 'https://github.com/jdrly/onmac-io/releases/tag/quake1-v0.9.0',
      dmgUrl: 'https://github.com/jdrly/onmac-io/releases/tag/quake1-v0.9.0',
    };
    assert.equal(hasDirectDmg(direct), true);
    assert.equal(hasDirectDmg(fallback), false);
    assert.equal(latestDmgUrl([fallback, direct]), direct.dmgUrl);
    assert.equal(latestDmgUrl([fallback]), undefined);
  });
});

describe('loadGitHubReleases', () => {
  it('filters drafts, prereleases, and tag prefixes while memoizing repo fetches', async () => {
    let calls = 0;
    const payload: GitHubRelease[] = [
      {
        tag_name: 'quake1-v1.0.0',
        html_url: 'https://github.com/jdrly/onmac-io/releases/tag/quake1-v1.0.0',
        draft: false,
        prerelease: false,
        published_at: '2026-12-17T10:00:00Z',
        body_html: '<p>Initial launch.</p><ul><li>Native renderer</li></ul>',
        assets: [
          {
            name: 'Quake-1.0.0.dmg',
            browser_download_url:
              'https://github.com/jdrly/onmac-io/releases/download/quake1-v1.0.0/Quake-1.0.0.dmg',
          },
        ],
      },
      {
        tag_name: 'quake1-v1.1.0-rc1',
        html_url: 'https://github.com/jdrly/onmac-io/releases/tag/quake1-v1.1.0-rc1',
        draft: false,
        prerelease: true,
        published_at: '2026-12-18T10:00:00Z',
        body_html: '',
        assets: [],
      },
      {
        tag_name: 'quake2-v1.0.0',
        html_url: 'https://github.com/jdrly/onmac-io/releases/tag/quake2-v1.0.0',
        draft: false,
        prerelease: false,
        published_at: '2026-12-17T11:00:00Z',
        body_html: '<p>Stroggos launch.</p>',
        assets: [],
      },
    ];

    globalThis.fetch = (async () => {
      calls += 1;
      return new Response(JSON.stringify(payload), { status: 200 });
    }) as typeof fetch;

    const [q1, q2] = await Promise.all([
      loadGitHubReleases({
        repo: 'jdrly/onmac-io',
        name: 'Quake on Mac',
        app: 'quake1',
        appShort: 'Q1',
        tagPrefix: 'quake1-v',
        token: '',
      }),
      loadGitHubReleases({
        repo: 'jdrly/onmac-io',
        name: 'Quake II on Mac',
        app: 'quake2',
        appShort: 'Q2',
        tagPrefix: 'quake2-v',
        token: '',
      }),
    ]);

    assert.equal(calls, 1);
    assert.equal(q1.length, 1);
    assert.equal(q1[0].id, 'quake1-1.0.0');
    assert.equal(q1[0].version, '1.0.0');
    assert.equal(
      q1[0].dmgUrl,
      'https://github.com/jdrly/onmac-io/releases/download/quake1-v1.0.0/Quake-1.0.0.dmg',
    );
    assert.equal(q2.length, 1);
    assert.equal(q2[0].dmgUrl, 'https://github.com/jdrly/onmac-io/releases/tag/quake2-v1.0.0');
  });

  it('returns empty array on 404, 403, and 429 responses without token', async () => {
    const warnings: string[] = [];
    console.warn = (msg?: unknown) => warnings.push(String(msg));
    for (const status of [404, 403, 429]) {
      clearReleaseCache();
      globalThis.fetch = (async () => new Response('', { status })) as typeof fetch;
      const result = await loadGitHubReleases({
        repo: 'jdrly/onmac-io',
        name: 'Quake on Mac',
        tagPrefix: 'quake1-v',
        token: '',
      });
      assert.deepEqual(result, []);
    }
    assert.deepEqual(warnings, []);
  });

  it('warns on 403 and 429 when token is set, and stays silent on 404', async () => {
    const warnings: string[] = [];
    console.warn = (msg?: unknown) => warnings.push(String(msg));

    for (const status of [403, 429]) {
      clearReleaseCache();
      globalThis.fetch = (async () =>
        new Response('', {
          status,
          headers: { 'x-ratelimit-remaining': '0', 'retry-after': '60' },
        })) as typeof fetch;
      const result = await loadGitHubReleases({
        repo: 'jdrly/onmac-io',
        name: 'Quake on Mac',
        tagPrefix: 'quake1-v',
        token: 'ghs_test_token',
      });
      assert.deepEqual(result, []);
    }

    assert.equal(warnings.length, 2);
    assert.match(warnings[0], /HTTP 403.*x-ratelimit-remaining=0.*retry-after=60/);
    assert.match(warnings[1], /HTTP 429.*Coming soon/);

    clearReleaseCache();
    globalThis.fetch = (async () => new Response('', { status: 404 })) as typeof fetch;
    const notFound = await loadGitHubReleases({
      repo: 'jdrly/onmac-io',
      name: 'Quake on Mac',
      tagPrefix: 'quake1-v',
      token: 'ghs_test_token',
    });
    assert.deepEqual(notFound, []);
    assert.equal(warnings.length, 2);
  });

  it('throws on 403 and 429 when token is set and strictRateLimit is enabled', async () => {
    for (const status of [403, 429]) {
      clearReleaseCache();
      globalThis.fetch = (async () => new Response('', { status })) as typeof fetch;
      await assert.rejects(
        () =>
          loadGitHubReleases({
            repo: 'jdrly/onmac-io',
            name: 'Quake on Mac',
            tagPrefix: 'quake1-v',
            token: 'ghs_test_token',
            strictRateLimit: true,
          }),
        new RegExp(`HTTP ${status}`),
      );
    }

    clearReleaseCache();
    process.env.ONMAC_STRICT_RELEASES = '1';
    globalThis.fetch = (async () => new Response('', { status: 429 })) as typeof fetch;
    await assert.rejects(
      () =>
        loadGitHubReleases({
          repo: 'jdrly/onmac-io',
          name: 'Quake on Mac',
          tagPrefix: 'quake1-v',
          token: 'ghs_test_token',
        }),
      /HTTP 429/,
    );
  });

  it('rejects invalid repository identifiers', async () => {
    await assert.rejects(
      () =>
        loadGitHubReleases({
          repo: 'invalid/repo/extra',
          name: 'Quake',
          token: '',
        }),
      /Invalid GitHub repository format/,
    );
  });

  it('paginates across GitHub Link rel=next headers and ignores off-origin links', async () => {
    assert.equal(
      parseNextLink(
        '<https://api.github.com/repositories/42/releases?per_page=100&page=2>; rel="next", <https://api.github.com/repositories/42/releases?per_page=100&page=3>; rel="last"',
      ),
      'https://api.github.com/repositories/42/releases?per_page=100&page=2',
    );
    assert.equal(
      parseNextLink('<https://evil.example/releases?page=2>; rel="next"'),
      null,
    );

    const requestedUrls: string[] = [];
    const page1: GitHubRelease[] = [
      {
        tag_name: 'quake1-v1.0.0',
        html_url: 'https://github.com/jdrly/onmac-io/releases/tag/quake1-v1.0.0',
        draft: false,
        prerelease: false,
        published_at: '2026-12-18T10:00:00Z',
        body_html: '<p>Q1 release.</p>',
        assets: [],
      },
    ];
    const page2: GitHubRelease[] = [
      {
        tag_name: 'quake2-v1.0.0',
        html_url: 'https://github.com/jdrly/onmac-io/releases/tag/quake2-v1.0.0',
        draft: false,
        prerelease: false,
        published_at: '2026-12-17T10:00:00Z',
        body_html: '<p>Q2 release.</p>',
        assets: [],
      },
    ];

    globalThis.fetch = (async (input) => {
      const url = String(input);
      requestedUrls.push(url);
      if (requestedUrls.length === 1) {
        return new Response(JSON.stringify(page1), {
          status: 200,
          headers: {
            link: '<https://api.github.com/repositories/42/releases?per_page=100&page=2>; rel="next"',
          },
        });
      }
      return new Response(JSON.stringify(page2), {
        status: 200,
        headers: {
          link: '<https://evil.example/releases?page=3>; rel="next"',
        },
      });
    }) as typeof fetch;

    const q2 = await loadGitHubReleases({
      repo: 'jdrly/onmac-io',
      name: 'Quake II on Mac',
      tagPrefix: 'quake2-v',
      token: 'ghs_test_token',
    });

    assert.deepEqual(requestedUrls, [
      'https://api.github.com/repos/jdrly/onmac-io/releases?per_page=100',
      'https://api.github.com/repositories/42/releases?per_page=100&page=2',
    ]);
    assert.equal(q2.length, 1);
    assert.equal(q2[0].version, '1.0.0');
  });

  it('refuses redirected releases responses outside api.github.com', async () => {
    globalThis.fetch = (async () => {
      const res = new Response('[]', { status: 200 });
      Object.defineProperty(res, 'redirected', { value: true });
      Object.defineProperty(res, 'url', { value: 'http://evil.example/releases' });
      return res;
    }) as typeof fetch;

    await assert.rejects(
      () =>
        loadGitHubReleases({
          repo: 'jdrly/onmac-io',
          name: 'Quake II on Mac',
          tagPrefix: 'quake2-v',
          token: 'ghs_test_token',
        }),
      /Refusing redirected GitHub releases response/,
    );
  });
});
