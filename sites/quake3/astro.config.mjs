import { defineConfig } from 'astro/config';
import react from '@astrojs/react';
import tailwindcss from '@tailwindcss/vite';
import { QUAKE_GAMES, sparkleAppcast } from '@onmac/shared';

const game = QUAKE_GAMES.quake3;

export default defineConfig({
  site: 'https://quake3.onmac.io',
  integrations: [react(), sparkleAppcast({ repo: game.repo, tagPrefix: game.tagPrefix })],
  vite: {
    plugins: [tailwindcss()],
  },
});
