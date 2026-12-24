import { defineConfig, type Plugin } from 'vite';

/**
 * p5 downloads translations for its error messages from a public CDN as soon
 * as it loads. The site calls no third parties, so built pages skip that.
 */
function quietP5(): Plugin {
  let patched = false;
  return {
    name: 'quiet-p5',
    apply: 'build',
    transform(code, id) {
      if (!/\/p5\/dist\/fes-[^/]+\.js$/.test(id)) return;
      const quiet = code.replace(
        /let translationPromise = new Promise\([\s\S]*?\n\}\);/,
        'let translationPromise = Promise.resolve();',
      );
      patched = quiet !== code;
      return { code: quiet, map: null };
    },
    generateBundle() {
      if (!patched) this.error('p5 changed: check whether it still fetches translations from a CDN.');
    },
  };
}

// One static page at /, its images in public/. `npm run build` → dist/.
export default defineConfig({
  plugins: [quietP5()],
  // Three.js and p5 are one lazy chunk each, over the default 500 kB.
  build: { outDir: 'dist', emptyOutDir: true, chunkSizeWarningLimit: 600 },
});
