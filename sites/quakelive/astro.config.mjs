import { defineConfig } from 'astro/config';
import react from '@astrojs/react';
import tailwindcss from '@tailwindcss/vite';

export default defineConfig({
  site: 'https://quakelive.onmac.io',
  integrations: [react()],
  vite: {
    plugins: [tailwindcss()],
  },
});
