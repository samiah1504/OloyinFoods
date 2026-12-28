import { expect, test, type Page } from "@playwright/test";
import { business, choose, said, signIn } from "./helpers";
// The specification's worked example, clicked through the real screens.
test.describe.configure({ mode: "serial" });
let page: Page;
const errors: string[] = [];
test.beforeAll(async ({ browser }) => { const b = await business(); page = await (await browser.newContext()).newPage(); page.on("pageerror", (e) => errors.push(e.message)); await signIn(page, b.owner.email); });
test.afterAll(async () => { expect(errors).toEqual([]); await page.close(); });
const click = (name: string | RegExp) => page.getByRole("button", { name, exact: typeof name === "string" }).first().click();
const add = async (path: string, name: string, unit: string, fill: Record<string, string> = {}) => { await page.goto(path); await page.getByRole("button", { name: /^Add / }).first().click(); const d = page.getByRole("dialog"); await d.getByLabel("Name").fill(name); await d.getByLabel(/^(Counted in|Unit)/).selectOption({ label: unit }); for (const [k, v] of Object.entries(fill)) await d.getByLabel(k).fill(v); await d.locator("button[type=submit]").click(); await expect(page.getByRole("heading", { name, level: 1 })).toBeVisible(); };

test("add a raw material and a product", async () => {
  const units = await (async () => { await page.goto("/inventory/raw-materials"); await page.getByRole("button", { name: /^Add / }).first().click(); return page.getByRole("dialog").locator("option").allTextContents(); })();
  const kg = units.find((u) => /kilogram|^kg/i.test(u))!, pack = units.find((u) => /^pack/i.test(u))!;
  await add("/inventory/raw-materials", "Brown beans", kg, { "Warn me when below": "20" });
  await add("/inventory/finished-products", "Beans flour", pack, { "Weight of one unit (kg)": "1" });
});
test("buy 100 kg for ₦100,000, receive it and pay", async () => {
  await page.goto("/purchases/new"); await click("New supplier");
  const d = page.getByRole("dialog"); await d.getByLabel("Name").fill("Saki Farmers"); await d.getByRole("button", { name: "Add supplier" }).click(); await expect(d).toBeHidden();
  await choose(page, "Supplier", "Saki Farmers"); await choose(page, "Item", "Brown beans"); await page.getByLabel("Quantity").fill("100"); await page.getByLabel("Price per unit").fill("1000");
  await expect(page.getByText("₦100,000.00").first()).toBeVisible(); await click("Save purchase"); await said(page, "Purchase recorded.");
  await click("Receive delivery"); await page.getByRole("dialog").getByRole("button", { name: "Add to stock" }).click(); await said(page, "Delivery received. Stock is updated.");
  await click("Pay supplier"); const p = page.getByRole("dialog"); await p.getByLabel("Paid from").selectOption({ index: 1 }); if (await p.getByText("Use full amount").isVisible()) await p.getByText("Use full amount").click(); await p.getByRole("button", { name: "Record payment" }).click(); await said(page, "Payment recorded."); await said(page, "Paid");
  await page.goto("/inventory/raw-materials"); await said(page, "100 kg");
});
test("turn it into 75 packs costing ₦1,600 each", async () => {
  await page.goto("/production/new"); await choose(page, "Product", "Beans flour"); await choose(page, "Material", "Brown beans");
  await page.getByLabel("Quantity").fill("100");
  await click(/Add (a )?cost/); await page.getByLabel(/^Cost( \(|$)/).last().selectOption({ label: "Labour" });
  await page.getByLabel("Amount").last().fill("20000");
  await click("Create batch"); await said(page, "Batch created.");
  await click("Issue materials"); await said(page, "Materials issued from the store.");
  await page.getByLabel(/Beans flour finished/).fill("75"); await page.getByLabel("Waste thrown away").fill("5"); await click("Submit production report"); await said(page, "Production report submitted.");
  await said(page, "₦1,600.00"); await page.goto("/inventory/finished-products"); await said(page, "75 pack");
});
test("price it at 25% markup and keep the history", async () => {
  await page.goto("/costing"); await page.getByRole("link", { name: /Beans flour/ }).first().click(); await page.getByLabel("Work it out by").selectOption({ label: "Markup on cost" }); await page.getByLabel("Markup (%)").fill("25");
  await click(/Save price ₦2,000\.00/); await said(page, "Price saved. New orders will use it.");
});
test("sell 10 packs: order, dispatch, invoice, PDF and payment", async () => {
  await page.goto("/orders/new"); await click("New customer"); const d = page.getByRole("dialog"); await d.getByLabel(/name/i).first().fill("Folake Williams"); await d.getByLabel("Phone").first().fill("08012345678"); await d.getByRole("button", { name: "Add customer" }).click(); await expect(d).toBeHidden();
  await choose(page, "Customer", "Folake"); await choose(page, "Product", "Beans flour"); await page.getByLabel("Quantity").fill("10"); await expect(page.getByLabel("Unit price")).toHaveCount(0); await expect(page.getByText("₦2,000.00 each")).toBeVisible(); await expect(page.getByText("₦20,000.00").first()).toBeVisible(); await click("Save order"); await said(page, "Order saved.");
  await click("Confirm order"); await said(page, "Order confirmed. Stock is reserved.");
  await click("Dispatch"); await page.getByRole("dialog").getByRole("button", { name: "Dispatch" }).click(); await said(page, "Dispatched. Stock and sales are updated.");
  await click("Create invoice"); await expect(page.getByRole("heading", { level: 1, name: /INV-/ })).toBeVisible();
  await expect(page.getByRole("button", { name: /Issue invoice|Receive payment/ }).first()).toBeVisible();
  if (await page.getByRole("button", { name: "Issue invoice" }).isVisible()) { await click("Issue invoice"); await said(page, "Invoice issued."); }
  const pdf = await page.request.get(page.url().replace("/invoices/", "/api/pdf/invoice/")); expect(pdf.status()).toBe(200); expect((await pdf.body()).subarray(0, 5).toString()).toBe("%PDF-");
  await click("Receive payment"); const p = page.getByRole("dialog"); await p.getByLabel("Paid into").selectOption({ index: 1 }); if (await p.getByText("Use full amount").isVisible()) await p.getByText("Use full amount").click(); await p.getByRole("button", { name: "Record payment" }).click(); await said(page, "Payment recorded.");
  await page.goto("/inventory/finished-products"); await said(page, "65 pack");
});
test("the dashboard and the profit report agree", async () => {
  await page.goto("/dashboard"); await said(page, "₦20,000"); await said(page, "₦4,000");
  await page.goto("/reports/pnl"); await said(page, "₦20,000.00"); await said(page, /-₦16,000\.00/); await said(page, "₦4,000.00");
  const x = await page.request.get("/api/reports/pnl?range=month&format=xlsx"); expect(x.status()).toBe(200); expect((await x.body()).subarray(0, 2).toString()).toBe("PK");
});
