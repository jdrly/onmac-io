import type { APIRoute } from 'astro';
import { getCollection } from 'astro:content';
import { createQuakeHubLlmsResponse, sortReleasesDesc, type ReleaseItem } from '@onmac/shared';
import { installSteps, modes, questions, siteDescription, siteTitle } from '../data.ts';

export const GET: APIRoute = async () => {
  const entries = await getCollection('releases');
  const releases: ReleaseItem[] = sortReleasesDesc(
    entries.map((e) => ({ id: e.id, ...e.data })),
  );
  return createQuakeHubLlmsResponse(
    { siteTitle, siteDescription, releases, modes, questions, installSteps },
    'summary',
  );
};
