import { defineConfig } from "astro/config";

// The share-link viewer, a build of its own. A visitor holds a link but no
// dufs login, so everything this page loads must come from the share service
// under /_s/ (share_links/server.py serves /_s/assets/). scripts/deploy.sh
// copies dist-share/ to the share service's web dir.
export default defineConfig({
  output: "static",
  srcDir: "./src/share",
  outDir: "./dist-share",
  base: "/_s/",
  build: { assets: "assets" },
});
