import { cloudflareTest } from "@cloudflare/vitest-pool-workers";
import { defineConfig } from "vitest/config";

export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: "./wrangler.toml" },
      miniflare: {
        bindings: {
          CATALOG_URL: "",
          ANDROID_PACKAGE: "tech.tracksync.kahani",
          ANDROID_SHA256: "",
          APP_STORE_URL: "https://apps.apple.com/app/id1234567890",
          IOS_APP_ID: "",
          PLAY_LIVE: "true",
          WEBSITE_URL: "",
        },
      },
    }),
  ],
});
