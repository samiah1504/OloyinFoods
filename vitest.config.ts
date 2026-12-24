import { defineConfig } from "vitest/config";
import path from "node:path";
export default defineConfig({
  resolve: { alias: { "@": path.resolve(__dirname) } },
  test: { include: ["tests/db/**/*.test.ts", "tests/unit/**/*.test.ts"], testTimeout: 60000, hookTimeout: 60000 },
});
