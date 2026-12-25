import sitemap from "@astrojs/sitemap";
import { defineConfig } from "astro/config";

export default defineConfig({
  site: "https://dbrrt.github.io",
  base: "/zorm",
  trailingSlash: "always",
  devToolbar: { enabled: false },
  // guide/ and reference/ only redirect to docs/, which OpenMint builds with its own sitemap.
  integrations: [sitemap({ filter: (page) => !/\/(guide|reference)\/$/.test(page) })],
});
