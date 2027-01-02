import { getCollection } from 'astro:content';
import { sortReleasesDesc, type ReleaseItem } from '@onmac/shared';

export async function getReleases(): Promise<ReleaseItem[]> {
  const entries = await getCollection('releases');
  return sortReleasesDesc(entries.map((e) => ({ id: e.id, ...e.data })));
}
