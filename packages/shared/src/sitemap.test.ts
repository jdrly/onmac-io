import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { createSitemapResponse } from './sitemap.ts';

describe('sitemap response', () => {
  it('renders valid XML with explicit lastmod and XML Content-Type', async () => {
    const fixedDate = new Date('2026-12-17T12:00:00.000Z');
    const res = createSitemapResponse(new URL('https://quake1.onmac.io'), fixedDate);
    assert.equal(res.headers.get('Content-Type'), 'application/xml; charset=utf-8');
    const xml = await res.text();
    assert.match(xml, /^<\?xml version="1\.0" encoding="UTF-8"\?>/);
    assert.match(xml, /<urlset xmlns="http:\/\/www\.sitemaps\.org\/schemas\/sitemap\/0\.9">/);
    assert.match(xml, /<loc>https:\/\/quake1\.onmac\.io\/<\/loc>/);
    assert.match(xml, /<lastmod>2026-12-17T12:00:00\.000Z<\/lastmod>/);
  });

  it('falls back to onmac.io and current UTC timestamp when site or date is missing or invalid', async () => {
    const res = createSitemapResponse(undefined, new Date('invalid'));
    const xml = await res.text();
    assert.match(xml, /<loc>https:\/\/onmac\.io\/<\/loc>/);
    assert.match(xml, /<lastmod>\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z<\/lastmod>/);
  });
});
