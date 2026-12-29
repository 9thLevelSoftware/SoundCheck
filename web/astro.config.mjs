import { defineConfig } from 'astro/config';
import tailwindcss from '@tailwindcss/vite';

export default defineConfig({
  site: 'https://getsoundcheck.app',
  output: 'static',
  // Astro 7 drops the space between text and a link on the next line by default
  compressHTML: true,
  vite: {
    plugins: [tailwindcss()],
  },
});
