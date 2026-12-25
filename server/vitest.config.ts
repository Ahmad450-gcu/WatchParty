import { cloudflareTest, readD1Migrations } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

export default defineConfig(async () => ({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: "./wrangler.jsonc" },
      miniflare: {
        bindings: {
          TEST_MIGRATIONS: await readD1Migrations("./migrations"),
          TOKEN_SECRET: "test-only-secret-test-only-secret",
          LIVEKIT_URL: "",
          LIVEKIT_KEY: "test",
          OPERATOR_KEY: "test-only-operator-key-test-only-key",
          LIVEKIT_SECRET: "test-only-secret-test-only-secret",
        },
      },
    }),
  ],
  test: { setupFiles: ["./test/setup.ts"] },
}));
