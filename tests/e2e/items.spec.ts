import { expect, test } from "@playwright/test";
import { business, signIn } from "./helpers";
test("prices and starting stock go in with a new item", async ({ page }) => {
  const b = await business(), box = page.getByRole("dialog"), save = box.locator("button[type=submit]"), stock = async (name: string) => (await b.owner.rows("v_stock")).find((x) => x.name === name);
  const prices = async () => (await b.owner.rows("product_prices")).map((p) => [Number(p.price), p.effective_to === null]).sort((x, y) => Number(x[0]) - Number(y[0]));
  await signIn(page, b.owner.email);
  // Raw material: price and quantity must come together
  await page.goto("/inventory/raw-materials"); await page.getByRole("button", { name: "Add raw material" }).first().click();
  await box.getByLabel("Name").fill("Honey beans"); await box.getByLabel("Counted in").selectOption({ label: "Kilogram" }); await box.getByLabel("How do you buy it?").selectOption({ label: "Loose, or in something else" }); await box.getByLabel("Price you paid for one").fill("1200"); await save.click();
  await expect(box.getByRole("alert")).toContainText("quantity you have now"); expect(await stock("Honey beans")).toBeUndefined();
  await box.getByLabel("Quantity you have now").fill("50"); await save.click();
  await expect(page.getByRole("heading", { name: "Honey beans", level: 1 })).toBeVisible();
  expect(await stock("Honey beans")).toMatchObject({ on_hand: 50, avg_cost: 1200, value: 60000 });
  await page.getByRole("button", { name: "Edit" }).click(); await expect(box.getByLabel("Quantity you have now")).toHaveCount(0); await page.keyboard.press("Escape");
  // Product with two prices and no stock
  await page.goto("/inventory/finished-products"); await page.getByRole("button", { name: "Add product" }).first().click();
  await box.getByLabel("Name").fill("Beans flour, 1 kg"); await box.getByLabel("Counted in").selectOption({ label: "Pack" }); await box.getByLabel("Retail price").fill("2750"); await box.getByLabel("Wholesale price").fill("2450"); await save.click();
  await expect(page.getByRole("heading", { name: "Beans flour, 1 kg", level: 1 })).toBeVisible();
  expect(await prices()).toEqual([[2450, true], [2750, true]]);
  // Raising one price keeps the old one in history and leaves the other alone
  await page.getByRole("button", { name: "Edit" }).click(); await expect(box.getByLabel("Retail price")).toHaveValue("2,750"); await box.getByLabel("Retail price").fill("3000"); await save.click(); await expect(box).toHaveCount(0);
  expect(await prices()).toEqual([[2450, true], [2750, false], [3000, true]]);
  await page.goto("/orders/new"); await page.getByRole("combobox", { name: /product/i }).first().click(); await page.getByRole("option", { name: /Beans flour/ }).click(); await expect(page.getByText("₦3,000.00 each")).toBeVisible(); await expect(page.getByLabel("Unit price")).toHaveCount(0);
  // The price follows the price list; it is typed only where none is saved, and never overrides a saved one
  await page.getByLabel(/^Quantity/).fill("2"); await page.getByLabel("Price list").selectOption("distributor"); await page.getByLabel("Unit price").fill("999"); await expect(page.getByText("₦1,998.00").first()).toBeVisible();
  await page.getByLabel("Price list").selectOption("wholesale"); await expect(page.getByLabel("Unit price")).toHaveCount(0); await expect(page.getByText("₦4,900.00").first()).toBeVisible();
  await b.owner.do("master_save", { entity: "customers", data: { full_name: "Mama Tope", category: "wholesale" } }); await page.reload(); await page.getByRole("combobox", { name: "Customer" }).click(); await page.getByRole("option", { name: /Mama Tope/ }).click(); await page.getByRole("combobox", { name: "Product" }).click(); await page.getByRole("option", { name: /Beans flour/ }).click(); await page.getByLabel(/^Quantity/).fill("2"); await page.getByRole("button", { name: "Save order" }).click(); await expect(page).toHaveURL(/orders\/[0-9a-f-]{36}/);
  expect(Number((await b.owner.rows("sales_order_items"))[0].unit_price)).toBe(2450);
});
