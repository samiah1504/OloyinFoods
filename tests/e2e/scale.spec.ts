import { test } from "@playwright/test";
import { business, choose, signIn } from "./helpers";
test("the 1,200th customer can still be found on an order", async ({ page }) => {
  const b = await business(), names = Array.from({ length: 1200 }, (_, i) => `Customer ${String(i + 1).padStart(4, "0")}`);
  while (names.length) await Promise.all(names.splice(0, 40).map((full_name) => b.owner.do("master_save", { entity: "customers", data: { full_name } })));
  await signIn(page, b.owner.email); await page.goto("/orders/new"); await choose(page, "Customer", "Customer 1200");
});
