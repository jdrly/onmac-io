import { defineCollection } from 'astro:content';
import { z } from 'astro/zod';
import { loadGitHubReleases, QUAKE_GAMES } from '@onmac/shared';

const game = QUAKE_GAMES.quakelive;

const releases = defineCollection({
  loader: () =>
    loadGitHubReleases({
      repo: game.repo,
      name: game.name,
      tagPrefix: game.tagPrefix,
    }),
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
