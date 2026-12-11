// @ts-check
import { defineConfig } from 'astro/config';
import tailwindcss from '@tailwindcss/vite';

export default defineConfig({
  site: 'https://quake.onmac.io',
  vite: {
    plugins: [tailwindcss()],
  },
});
