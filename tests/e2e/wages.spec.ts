import { expect, test } from "@playwright/test";
import { business, signIn } from "./helpers";
test("wages are counted once, in expenses", async ({ page }) => {
  const b = await business(), o = b.owner, unit = (await o.rows("units")).find((u) => u.code === "kg").id, store = (await o.rows("warehouses"))[0].id, day = new Date().toISOString().slice(0, 10);
  const item = async (name: string, item_type: string) => (await o.do("master_save", { entity: "items", data: { name, item_type, unit_id: unit } })).id, beans = await item("Beans", "raw_material"), flour = await item("Flour", "finished_good");
  await o.do("adjustment_create", { item_id: beans, kind: "opening", quantity: 100, unit_cost: 100, warehouse_id: store, adjustment_date: day, reason: "Opening stock" });
  const batch = async (expenses: object[]) => (await o.do("batch_create", { production_date: day, warehouse_id: store, outputs: [{ item_id: flour, expected_qty: 10 }], inputs: [{ item_id: beans, quantity: 20 }], expenses })).id;
  const finish = async (id: string) => { await o.do("batch_issue", { batch_id: id }); const out = (await o.rows("production_outputs")).find((x) => x.batch_id === id); await o.do("batch_submit", { batch_id: id, outputs: [{ id: out.id, actual_qty: 10 }] }); };
  const categories = async () => { await page.goto("/expenses/new"); return page.getByLabel("Category").locator("option").allTextContents(); };
  await signIn(page, o.email);
  // A new batch carries materials only, and the batch category is not offered
  const plain = await batch([]); await page.goto(`/production/${plain}`); await expect(page.getByRole("heading", { name: "Cost breakdown" })).toBeVisible(); await expect(page.getByText(/^Labour/)).toHaveCount(0);
  expect(await categories()).toContain("Salaries"); expect(await categories()).not.toContain("Factory wages & batch costs");
  await page.getByLabel("What was it for?").fill("Factory workers"); await page.getByLabel("Amount").fill("5000"); await page.getByLabel("Category").selectOption({ label: "Salaries" }); await page.getByRole("button", { name: "Submit expense" }).click(); await expect(page).toHaveURL(/expenses\/[0-9a-f-]{36}/);
  await page.goto("/reports/pnl"); await expect(page.getByText(/₦5,000\.00/).first()).toBeVisible();
  // An older batch that has wages in it still shows them, and lets them be removed or matched
  const old = await batch([{ cost_type: "labour", amount: 700 }]); await page.goto(`/production/${old}`); await expect(page.getByRole("heading", { name: "Labour, fuel and other costs" })).toBeVisible(); await expect(page.getByRole("button", { name: "Add cost" })).toHaveCount(0);
  await finish(old); expect(await categories()).toContain("Factory wages & batch costs");
  const other = await batch([{ cost_type: "fuel", amount: 300 }]); await page.goto(`/production/${other}`); await page.getByRole("button", { name: "Remove", exact: true }).click(); await expect(page.getByRole("heading", { name: "Labour, fuel and other costs" })).toHaveCount(0);
  // Staff without access to the accounts can still submit
  const s = await b.staff("production_staff", "Musa Bello"); await page.context().clearCookies(); await signIn(page, s.email); expect(await categories()).toContain("Fuel"); expect(await categories()).not.toContain("Factory wages & batch costs");
});
