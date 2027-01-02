import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, it } from 'node:test';
import {
  INDEX_ROBOTS_DIRECTIVE,
  NOINDEX_ROBOTS_DIRECTIVE,
  parseRobotsMeta,
  readSiteRobotsMeta,
} from './robots.ts';

describe('robots parser', () => {
  it('maps wildcard Disallow / to noindex and Allow / to full index directive', () => {
    assert.equal(parseRobotsMeta('User-agent: *\nDisallow: /\n'), NOINDEX_ROBOTS_DIRECTIVE);
    assert.equal(
      parseRobotsMeta('User-agent: *\nAllow: /\n\nSitemap: https://onmac.io/sitemap.xml\n'),
      INDEX_ROBOTS_DIRECTIVE,
    );
    assert.equal(
      parseRobotsMeta('User-agent: *\nAllow: /\n\nUser-agent: BadBot\nDisallow: /\n'),
      INDEX_ROBOTS_DIRECTIVE,
    );
    assert.equal(
      parseRobotsMeta('User-agent: *\nUser-agent: Googlebot\nDisallow: /\n'),
      NOINDEX_ROBOTS_DIRECTIVE,
    );
  });

  it('includes rich snippet directives when indexable', () => {
    assert.equal(
      INDEX_ROBOTS_DIRECTIVE,
      'index, follow, max-image-preview:large, max-snippet:-1, max-video-preview:-1',
    );
    assert.equal(NOINDEX_ROBOTS_DIRECTIVE, 'noindex, nofollow');
  });

  it('throws when site robots.txt cannot be located', () => {
    assert.throws(() => readSiteRobotsMeta('nonexistent-site'), /Could not locate public\/robots\.txt/);
  });

  it('reads a standalone site robots.txt from the workspace root', () => {
    const originalCwd = process.cwd();
    const root = mkdtempSync(join(tmpdir(), 'onmac-robots-'));
    try {
      const publicDir = join(root, 'sites', 'swtor', 'public');
      mkdirSync(publicDir, { recursive: true });
      writeFileSync(
        join(publicDir, 'robots.txt'),
        'User-agent: *\nAllow: /\n\nSitemap: https://swtor.onmac.io/sitemap.xml\n',
      );
      process.chdir(root);
      assert.equal(readSiteRobotsMeta('swtor'), INDEX_ROBOTS_DIRECTIVE);
    } finally {
      process.chdir(originalCwd);
      rmSync(root, { recursive: true, force: true });
    }
  });
});
