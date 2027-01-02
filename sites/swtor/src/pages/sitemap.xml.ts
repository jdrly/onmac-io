import type { APIRoute } from 'astro';
import { createSitemapResponse } from '@onmac/shared';
import { getReleases } from '../releases';

export const GET: APIRoute = async ({ site }) => {
  const { latest, candidate } = await getReleases();
  return createSitemapResponse(site, (candidate ?? latest)?.publishedAt);
};
