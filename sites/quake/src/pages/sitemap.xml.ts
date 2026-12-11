import type { APIRoute } from 'astro';
import { getCollection } from 'astro:content';
import { createSitemapResponse, sortReleasesDesc } from '@onmac/shared';

export const GET: APIRoute = async ({ site }) => {
  const entries = await getCollection('releases');
  const sorted = sortReleasesDesc(entries.map((e) => e.data));
  return createSitemapResponse(site, sorted[0]?.publishedAt);
};
