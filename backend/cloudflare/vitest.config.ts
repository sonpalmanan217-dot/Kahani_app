import { cloudflareTest } from "@cloudflare/vitest-pool-workers";
import { defineConfig } from "vitest/config";

export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: "./wrangler.toml" },
      miniflare: {
        bindings: {
          MEDIA_TOKEN_SECRET: "test-secret",
          MEDIA_BASE_URL: "https://media.example.com",
          ADMIN_ORIGIN: "https://admin.example.com",
        },
      },
    }),
  ],
});
