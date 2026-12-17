import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, describe, it } from 'node:test';
import {
  APPCAST_CACHE_CONTROL,
  loadLatestAppcast,
  selectLatestAppcastAsset,
  validateSparkleAppcast,
  writeStaticAppcast,
} from './appcast.ts';
import { clearReleaseCache, type GitHubRelease } from './releases.ts';

const originalFetch = globalThis.fetch;
const originalWarn = console.warn;

const VALID_APPCAST_XML =
  '\uFEFF<?xml version="1.0" standalone="yes"?>\r\n' +
  '<!-- Signed by Sparkle -->\r\n' +
  '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">\r\n' +
  '  <channel>\r\n' +
  '    <title>Quake II on Mac</title>\r\n' +
  '    <item>\r\n' +
  '      <title>1.0.0</title>\r\n' +
  '      <sparkle:version>100</sparkle:version>\r\n' +
  '      <sparkle:shortVersionString>1.0.0</sparkle:shortVersionString>\r\n' +
  '      <description><![CDATA[<h2>Quake II 1.0.0</h2><p>Initial release.</p>]]></description>\r\n' +
  '      <enclosure\r\n' +
  '        url="https://github.com/jdrly/onmac-io/releases/download/quake2-v1.0.0/Quake-II-1.0.0.dmg"\r\n' +
  '        length="12345678"\r\n' +
  '        type="application/octet-stream"\r\n' +
  '        sparkle:edSignature="dGVzdHNpZ25hdHVyZQ=="/>\r\n' +
  '    </item>\r\n' +
  '  </channel>\r\n' +
  '</rss>\r\n';

const VALID_APPCAST_BYTES = new TextEncoder().encode(VALID_APPCAST_XML);

function makeRelease(overrides: Partial<GitHubRelease> & { tag_name: string }): GitHubRelease {
  const { tag_name, ...rest } = overrides;
  return {
    tag_name,
    html_url: `https://github.com/jdrly/onmac-io/releases/tag/${tag_name}`,
    draft: false,
    prerelease: false,
    published_at: '2026-12-17T10:00:00Z',
    assets: [
      {
        url: `https://api.github.com/repos/jdrly/onmac-io/releases/assets/${tag_name.length}`,
        name: 'appcast.xml',
        browser_download_url: `https://github.com/jdrly/onmac-io/releases/download/${tag_name}/appcast.xml`,
      },
    ],
    ...rest,
  };
}

afterEach(() => {
  globalThis.fetch = originalFetch;
  console.warn = originalWarn;
  clearReleaseCache();
});

describe('selectLatestAppcastAsset', () => {
  it('filters drafts, prereleases, and other games and picks newest by published_at', () => {
    const releases: GitHubRelease[] = [
      makeRelease({ tag_name: 'quake1-v2.0.0', published_at: '2026-12-20T10:00:00Z' }),
      makeRelease({ tag_name: 'quake2-v2.0.0-rc1', prerelease: true, published_at: '2026-12-19T10:00:00Z' }),
      makeRelease({ tag_name: 'quake2-v2.0.0-draft', draft: true, published_at: '2026-12-19T12:00:00Z' }),
      makeRelease({ tag_name: 'quake2-v1.0.0', published_at: '2026-12-17T10:00:00Z' }),
      makeRelease({ tag_name: 'quake2-v1.1.0', published_at: '2026-12-18T10:00:00Z' }),
    ];

    const selected = selectLatestAppcastAsset(releases, 'quake2-v');
    assert.ok(selected);
    assert.equal(selected.release.tag_name, 'quake2-v1.1.0');
    assert.equal(selected.asset.name, 'appcast.xml');
  });

  it('returns null when no matching release or appcast asset exists', () => {
    const warnings: string[] = [];
    console.warn = (msg?: unknown) => warnings.push(String(msg));

    assert.equal(
      selectLatestAppcastAsset([makeRelease({ tag_name: 'quake1-v1.0.0' })], 'quake2-v'),
      null,
    );
    assert.equal(warnings.length, 0);

    const noAppcast = makeRelease({
      tag_name: 'quake2-v1.0.0',
      assets: [
        {
          name: 'old-appcast.xml',
          browser_download_url:
            'https://github.com/jdrly/onmac-io/releases/download/quake2-v1.0.0/old-appcast.xml',
        },
        {
          name: 'appcast.xml',
          browser_download_url: 'http://insecure.example/appcast.xml',
        },
      ],
    });
    assert.equal(selectLatestAppcastAsset([noAppcast], 'quake2-v'), null);
    assert.equal(warnings.length, 1);
  });

  it('warns and falls back to earlier published release when newest matching release lacks appcast.xml', () => {
    const warnings: string[] = [];
    console.warn = (msg?: unknown) => warnings.push(String(msg));

    const releases: GitHubRelease[] = [
      makeRelease({ tag_name: 'quake2-v1.1.0', published_at: '2026-12-18T10:00:00Z', assets: [] }),
      makeRelease({ tag_name: 'quake2-v1.0.0', published_at: '2026-12-17T10:00:00Z' }),
    ];

    const selected = selectLatestAppcastAsset(releases, 'quake2-v');
    assert.ok(selected);
    assert.equal(selected.release.tag_name, 'quake2-v1.0.0');
    assert.equal(warnings.length, 1);
    assert.match(warnings[0], /quake2-v1\.1\.0.*quake2-v1\.0\.0/);
  });
});

describe('validateSparkleAppcast', () => {
  it('accepts signed Sparkle XML with BOM, CRLF, comments mentioning CDATA, and CDATA release notes', () => {
    assert.doesNotThrow(() => validateSparkleAppcast(VALID_APPCAST_BYTES));

    const commentWithCdataToken = new TextEncoder().encode(
      '<?xml version="1.0"?><!-- see <![CDATA[ docs --><rss version="2.0"><channel><item><description><![CDATA[<!-- note -->]]></description><enclosure url="https://github.com/a.dmg" sparkle:edSignature="AAAA"/></item></channel></rss>',
    );
    assert.doesNotThrow(() => validateSparkleAppcast(commentWithCdataToken));
  });

  it('rejects empty, HTML, DTD/XXE, truncated, unsigned, and non-HTTPS payloads', () => {
    const cases: Array<[string, Uint8Array, RegExp]> = [
      ['empty', new Uint8Array(), /empty/],
      ['invalid utf-8', new Uint8Array([0xff, 0xfe]), /UTF-8/],
      ['HTML page', new TextEncoder().encode('<!DOCTYPE html><html><body>404</body></html>'), /DOCTYPE/],
      [
        'DOCTYPE smuggled between comment-wrapped CDATA tokens',
        new TextEncoder().encode(
          '<!-- <![CDATA[ --><!DOCTYPE rss [<!ENTITY x SYSTEM "file:///etc/passwd">]><!-- ]]> --><rss version="2.0"><channel><item><enclosure url="https://a.example/x.dmg" sparkle:edSignature="AAAA"/></item></channel></rss>',
        ),
        /DOCTYPE|ENTITY/,
      ],
      [
        'XXE entity',
        new TextEncoder().encode(
          '<?xml version="1.0"?><!ENTITY xxe SYSTEM "file:///etc/passwd"><rss><channel><item><enclosure url="https://a.example/x.dmg" sparkle:edSignature="AAAA"/></item></channel></rss>',
        ),
        /DOCTYPE|ENTITY/,
      ],
      [
        'truncated xml',
        new TextEncoder().encode(
          '<?xml version="1.0"?><rss version="2.0"><channel><item><enclosure url="https://a.example/x.dmg" sparkle:edSignature="AAAA"/></item></channel>',
        ),
        /<rss>/,
      ],
      [
        'unclosed CDATA',
        new TextEncoder().encode(
          '<?xml version="1.0"?><rss version="2.0"><channel><item><description><![CDATA[broken</description><enclosure url="https://a.example/x.dmg" sparkle:edSignature="AAAA"/></item></channel></rss>',
        ),
        /CDATA/,
      ],
      [
        'missing enclosure',
        new TextEncoder().encode(
          '<?xml version="1.0"?><rss version="2.0"><channel><item><title>1.0.0</title></item></channel></rss>',
        ),
        /<enclosure>/,
      ],
      [
        'http enclosure url',
        new TextEncoder().encode(
          '<?xml version="1.0"?><rss version="2.0"><channel><item><enclosure url="http://github.com/a.dmg" sparkle:edSignature="AAAA"/></item></channel></rss>',
        ),
        /https url/,
      ],
      [
        'missing signature',
        new TextEncoder().encode(
          '<?xml version="1.0"?><rss version="2.0"><channel><item><enclosure url="https://github.com/a.dmg"/></item></channel></rss>',
        ),
        /edSignature/,
      ],
    ];

    for (const [label, payload, pattern] of cases) {
      assert.throws(() => validateSparkleAppcast(payload), pattern, `expected rejection for ${label}`);
    }
  });
});

describe('loadLatestAppcast', () => {
  it('downloads exact unmodified bytes via GitHub API redirect without leaking token', async () => {
    const seenHeaders: Array<{ url: string; auth: string | null; accept: string | null }> = [];
    const page1 = [makeRelease({ tag_name: 'quake1-v1.0.0', published_at: '2026-12-18T10:00:00Z' })];
    const page2 = [
      makeRelease({
        tag_name: 'quake2-v1.0.0',
        published_at: '2026-12-17T10:00:00Z',
        assets: [
          {
            url: 'https://api.github.com/repos/jdrly/onmac-io/releases/assets/999',
            name: 'appcast.xml',
            browser_download_url:
              'https://github.com/jdrly/onmac-io/releases/download/quake2-v1.0.0/appcast.xml',
          },
        ],
      }),
    ];

    globalThis.fetch = (async (input, init) => {
      const url = String(input);
      const headers = new Headers(init?.headers);
      seenHeaders.push({
        url,
        auth: headers.get('authorization'),
        accept: headers.get('accept'),
      });

      if (url === 'https://api.github.com/repos/jdrly/onmac-io/releases?per_page=100') {
        return new Response(JSON.stringify(page1), {
          status: 200,
          headers: {
            link: '<https://api.github.com/repositories/42/releases?per_page=100&page=2>; rel="next"',
          },
        });
      }
      if (url === 'https://api.github.com/repositories/42/releases?per_page=100&page=2') {
        return new Response(JSON.stringify(page2), { status: 200 });
      }
      if (url === 'https://api.github.com/repos/jdrly/onmac-io/releases/assets/999') {
        return new Response(null, {
          status: 302,
          headers: {
            location: 'https://objects.githubusercontent.com/github-production-release-asset/appcast.xml?sig=1',
          },
        });
      }
      if (
        url ===
        'https://objects.githubusercontent.com/github-production-release-asset/appcast.xml?sig=1'
      ) {
        return new Response(VALID_APPCAST_BYTES, { status: 200 });
      }
      throw new Error(`Unexpected fetch URL: ${url}`);
    }) as typeof fetch;

    const result = await loadLatestAppcast({
      repo: 'jdrly/onmac-io',
      tagPrefix: 'quake2-v',
      token: 'ghs_secret_token',
    });

    assert.ok(result);
    assert.equal(result.tagName, 'quake2-v1.0.0');
    assert.deepEqual(result.bytes, VALID_APPCAST_BYTES);

    const apiAssetCall = seenHeaders.find((c) => c.url.includes('/releases/assets/999'));
    assert.equal(apiAssetCall?.auth, 'Bearer ghs_secret_token');
    assert.equal(apiAssetCall?.accept, 'application/octet-stream');

    const cdnCall = seenHeaders.find((c) => c.url.startsWith('https://objects.githubusercontent.com/'));
    assert.equal(cdnCall?.auth, null);
  });

  it('returns null when no matching release exists', async () => {
    globalThis.fetch = (async () => new Response('[]', { status: 200 })) as typeof fetch;

    const result = await loadLatestAppcast({
      repo: 'jdrly/onmac-io',
      tagPrefix: 'quake2-v',
      token: '',
    });
    assert.equal(result, null);
  });

  it('refuses HTTP downgrade redirects and throws on non-XML asset responses', async () => {
    globalThis.fetch = (async (input) => {
      const url = String(input);
      if (url.includes('/releases?')) {
        return new Response(JSON.stringify([makeRelease({ tag_name: 'quake2-v1.0.0' })]), {
          status: 200,
        });
      }
      return new Response(null, {
        status: 302,
        headers: { location: 'http://objects.githubusercontent.com/appcast.xml' },
      });
    }) as typeof fetch;

    await assert.rejects(
      () => loadLatestAppcast({ repo: 'jdrly/onmac-io', tagPrefix: 'quake2-v', token: '' }),
      /non-HTTPS redirect/,
    );

    clearReleaseCache();
    globalThis.fetch = (async (input) => {
      const url = String(input);
      if (url.includes('/releases?')) {
        return new Response(JSON.stringify([makeRelease({ tag_name: 'quake2-v1.0.0' })]), {
          status: 200,
        });
      }
      return new Response('<html><body>Bad Gateway</body></html>', { status: 200 });
    }) as typeof fetch;

    await assert.rejects(
      () => loadLatestAppcast({ repo: 'jdrly/onmac-io', tagPrefix: 'quake2-v', token: '' }),
      /Invalid Sparkle appcast/,
    );
  });
});

describe('writeStaticAppcast', () => {
  it('writes exact appcast.xml when present and clean 404 Pages worker when missing', async () => {
    const dir = await mkdtemp(path.join(tmpdir(), 'onmac-appcast-'));
    try {
      await writeStaticAppcast(dir, null);

      await assert.rejects(() => stat(path.join(dir, 'appcast.xml')), /ENOENT/);
      const routes = JSON.parse(await readFile(path.join(dir, '_routes.json'), 'utf8'));
      assert.deepEqual(routes, { version: 1, include: ['/appcast.xml'], exclude: [] });

      const workerSource = await readFile(path.join(dir, '_worker.js'), 'utf8');
      const workerModule = await import(
        `data:text/javascript;base64,${Buffer.from(workerSource).toString('base64')}`
      );
      const worker = workerModule.default as {
        fetch: (req: Request, env: { ASSETS: { fetch: (req: Request) => Response } }) => Response;
      };
      const fakeEnv = {
        ASSETS: { fetch: () => new Response('static-ok', { status: 200 }) },
      };

      const notFoundGet = worker.fetch(new Request('https://quake2.onmac.io/appcast.xml'), fakeEnv);
      assert.equal(notFoundGet.status, 404);
      assert.equal(notFoundGet.headers.get('Content-Type'), 'text/plain; charset=utf-8');
      assert.equal(notFoundGet.headers.get('Cache-Control'), APPCAST_CACHE_CONTROL);
      assert.equal(await notFoundGet.text(), 'Not Found\n');

      const notFoundHead = worker.fetch(
        new Request('https://quake2.onmac.io/appcast.xml', { method: 'HEAD' }),
        fakeEnv,
      );
      assert.equal(notFoundHead.status, 404);
      assert.equal(await notFoundHead.text(), '');

      const passthrough = worker.fetch(new Request('https://quake2.onmac.io/'), fakeEnv);
      assert.equal(passthrough.status, 200);
      assert.equal(await passthrough.text(), 'static-ok');

      await writeStaticAppcast(dir, {
        bytes: VALID_APPCAST_BYTES,
        tagName: 'quake2-v1.0.0',
        publishedAt: '2026-12-17T10:00:00Z',
        assetUrl: 'https://github.com/jdrly/onmac-io/releases/download/quake2-v1.0.0/appcast.xml',
      });

      const written = new Uint8Array(await readFile(path.join(dir, 'appcast.xml')));
      assert.deepEqual(written, VALID_APPCAST_BYTES);
      await assert.rejects(() => stat(path.join(dir, '_routes.json')), /ENOENT/);
      await assert.rejects(() => stat(path.join(dir, '_worker.js')), /ENOENT/);
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  });
});
