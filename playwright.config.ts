import { defineConfig, devices } from "@playwright/test";
/** Runs the production build against local Supabase: `npx supabase start && npm run build && npm run test:e2e`. */
export default defineConfig({
  testDir: "tests/e2e", workers: 3, fullyParallel: false, retries: 0, timeout: 90_000, expect: { timeout: 10_000 }, reporter: "list",
  use: { baseURL: "http://localhost:3000", actionTimeout: 10_000, screenshot: "only-on-failure", trace: "off", ...devices["Desktop Chrome"], timezoneId: "Africa/Lagos", locale: "en-GB" },
  projects: [{ name: "first run", testMatch: "setup.spec.ts" }, { name: "app", testIgnore: "setup.spec.ts", dependencies: ["first run"] }],
  webServer: { command: "npm run start", url: "http://localhost:3000/login", reuseExistingServer: true },
});
