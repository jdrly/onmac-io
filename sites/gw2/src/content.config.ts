import { defineCollection } from 'astro:content';
import { z } from 'astro/zod';
import { loadGitHubReleases } from '@onmac/shared';
import { REPO, SITE_NAME } from './data.ts';

const releases = defineCollection({
  loader: () => loadGitHubReleases({ repo: REPO, name: SITE_NAME, tagPrefix: 'v' }),
  schema: z.object({
    version: z.string(),
    title: z.string(),
    publishedAt: z.coerce.date(),
    url: z.url(),
    dmgUrl: z.url(),
    summary: z.string(),
    bodyHtml: z.string(),
  }),
});

export const collections = { releases };
