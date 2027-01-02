import { defineCollection } from 'astro:content';
import { z } from 'astro/zod';
import { loadGitHubReleases } from '@onmac/shared';
import { APP_NAME, REPO } from './data';

const releases = defineCollection({
  loader: () =>
    loadGitHubReleases({
      repo: REPO,
      name: APP_NAME,
      includePrereleases: true,
      tagPattern: /^v?\d+(\.\d+)+(-rc\.\d+)?$/,
    }),
  schema: z.object({
    version: z.string(),
    title: z.string(),
    publishedAt: z.coerce.date(),
    url: z.url(),
    dmgUrl: z.url(),
    prerelease: z.boolean().optional(),
    summary: z.string(),
    bodyHtml: z.string(),
  }),
});

export const collections = { releases };
