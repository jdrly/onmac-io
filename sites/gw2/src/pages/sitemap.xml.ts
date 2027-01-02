import type { APIRoute } from 'astro';
import { createSitemapResponse } from '@onmac/shared';
import { getReleases } from '../releases.ts';

export const GET: APIRoute = async ({ site }) => {
  const [latest] = await getReleases();
  return createSitemapResponse(site, latest?.publishedAt);
};
