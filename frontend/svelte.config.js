import adapter from '@sveltejs/adapter-static';

/** @type {import('@sveltejs/kit').Config} */
const config = {
  kit: {
    // We load the built site via `file://.../index.html` when running with Turf.
    // Relative paths ensure `/_app/...` assets resolve correctly under file URLs.
    paths: {
      relative: true
    },
    adapter: adapter({
      pages: 'dist',
      assets: 'dist',
      // Keep prerendered `dist/index.html` intact; write SPA fallback separately.
      fallback: '200.html'
    })
  }
};

export default config;

