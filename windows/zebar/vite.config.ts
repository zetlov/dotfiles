import { defineConfig } from 'vite';
import solidPlugin from 'vite-plugin-solid';
import { resolve } from 'node:path';

export default defineConfig({
  base: './',
  build: {
    emptyOutDir: true,
    rollupOptions: {
      input: {
        desktop: resolve(__dirname, 'index.html'),
        agents: resolve(__dirname, 'agents.html'),
        system: resolve(__dirname, 'system.html'),
        notifications: resolve(__dirname, 'notifications.html'),
        media: resolve(__dirname, 'media.html'),
        today: resolve(__dirname, 'today.html'),
        controls: resolve(__dirname, 'controls.html'),
        surface: resolve(__dirname, 'surface.html'),
      },
    },
    target: 'es2022',
  },
  plugins: [solidPlugin()],
});
