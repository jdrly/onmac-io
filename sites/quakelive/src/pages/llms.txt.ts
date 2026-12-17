import type { APIRoute } from 'astro';
import { getCollection } from 'astro:content';
import { createQuakeGameLlmsResponse, sortReleasesDesc, type ReleaseItem } from '@onmac/shared';
import { siteData } from '../data.ts';

export const GET: APIRoute = async () => {
  const entries = await getCollection('releases');
  const releases: ReleaseItem[] = sortReleasesDesc(
    entries.map((e) => ({ id: e.id, ...e.data })),
  );
  return createQuakeGameLlmsResponse({ ...siteData, releases }, 'summary');
};
