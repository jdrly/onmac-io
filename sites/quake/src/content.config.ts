import { defineCollection } from 'astro:content';
import { z } from 'astro/zod';
import { loadGitHubReleases, QUAKE_LIST } from '@onmac/shared';

const releases = defineCollection({
  loader: async () => {
    const groups = await Promise.all(
      QUAKE_LIST.map((game) =>
        loadGitHubReleases({
          repo: game.repo,
          name: game.name,
          app: game.id,
          appShort: game.short,
          tagPrefix: game.tagPrefix,
        }),
      ),
    );
    return groups.flat();
  },
  schema: z.object({
    app: z.string().optional(),
    appShort: z.string().optional(),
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
