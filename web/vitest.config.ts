/// <reference types="vitest/config" />
import { getViteConfig } from "astro/config";

export default getViteConfig({
  test: {
    environment: "jsdom",
    // One jsdom per worker instead of one per file: creating it 68 times
    // dominated the run. vmThreads keeps per-file module isolation.
    pool: "vmThreads",
    globals: true,
    // Real CSS text for the motion-css test (the default replaces CSS with "").
    css: { include: [/index\.css/, /styles\/.*\.css/] },
    setupFiles: ["./src/test/setup.ts"],
    include: ["src/**/*.test.ts"],
    coverage: {
      provider: "v8",
      include: ["src/**/*.ts"],
      exclude: ["src/pages/**", "src/test/**", "src/**/*.d.ts"],
    },
  },
});
