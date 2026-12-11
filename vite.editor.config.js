import { defineConfig } from 'vite';

// The editor page lives inside the macOS app: relative paths, one bundle,
// served by the app's own URL scheme handler.
export default defineConfig({
  root: 'editor',
  base: './',
  build: { outDir: '../app/Resources/web', emptyOutDir: true, target: 'safari17' },
});
