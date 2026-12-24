import { expect, test, type Page } from "@playwright/test";
import { business, choose, PASSWORD, said, signIn } from "./helpers";
// Everyday forms outside the main buy-make-sell line, each used once through the screen.
let b: Awaited<ReturnType<typeof business>>, page: Page, beans: string, flour: string, order: string;
const errors: string[] = [];
const PNG = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAoAAAAKCAIAAAACUFjqAAAAEklEQVR4nGP4z8CAB+GTG8HSALfKY52fTcuYAAAAAElFTkSuQmCC", "base64");
const click = (name: string | RegExp) => page.getByRole("button", { name, exact: typeof name === "string" }).filter({ visible: true }).first().click();
const dialog = () => page.getByRole("dialog");
test.beforeAll(async ({ browser }) => {
  b = await business(); const o = b.owner, unit = Object.fromEntries((await o.rows("units")).map((u) => [u.code, u.id])), store = (await o.rows("warehouses"))[0].id;
  const save = async (entity: string, data: object) => (await o.do("master_save", { entity, data })).id;
  beans = await save("items", { name: "Brown beans", item_type: "raw_material", unit_id: unit.kg }); flour = await save("items", { name: "Beans flour", item_type: "finished_good", unit_id: unit.pack, weight_kg: 1 });
  await save("warehouses", { name: "Lagos shop", code: "LAG" });
  await o.do("adjustment_create", { item_id: beans, warehouse_id: store, kind: "opening", quantity: 200, unit_cost: 1000, reason: "Opening stock" });
  await o.do("adjustment_create", { item_id: flour, warehouse_id: store, kind: "opening", quantity: 50, unit_cost: 1600, reason: "Opening stock" });
  await o.do("price_save", { item_id: flour, price_list_id: (await o.rows("price_lists")).find((l) => l.key === "retail").id, method: "manual", price: 2600 });
  const c = await save("customers", { full_name: "Chidi Nwosu", phone: "08030000001" });
  order = (await o.do("order_create", { customer_id: c, warehouse_id: store, items: [{ item_id: flour, quantity: 6 }] })).id; await o.do("order_confirm", { id: order }); await o.do("order_dispatch", { id: order });
  page = await (await browser.newContext()).newPage(); page.on("pageerror", (e) => errors.push(e.message)); await signIn(page, o.email);
});
test.afterAll(async () => { expect(errors).toEqual([]); await page.close(); });

test("logo and bank details are saved and used on documents", async () => {
  await page.goto("/settings"); await page.locator("input[type=file]").setInputFiles({ name: "logo.png", mimeType: "image/png", buffer: PNG }); await said(page, "Logo saved.");
  await page.getByLabel(/^Bank/).fill("Demo Bank"); await page.getByLabel(/^Account number/).fill("0123456789"); await click("Save settings"); await said(page, "Settings saved."); await page.reload(); await expect(page.getByLabel(/^Account number/)).toHaveValue("0123456789");
});
test("a receipt photo uploads with an expense and opens again", async () => {
  await page.goto("/expenses/new"); await page.getByLabel("What was it for?").fill("Office chairs"); await page.getByLabel(/^Amount/).fill("45000"); await page.getByLabel(/^Category/).selectOption({ label: "Administrative expenses" });
  await page.locator("input[type=file]").setInputFiles({ name: "receipt.png", mimeType: "image/png", buffer: PNG }); await click("Submit expense"); await expect(page.getByRole("heading", { level: 1, name: "Office chairs" })).toBeVisible();
  const href = await page.locator('main a[href^="/api/files"]').first().getAttribute("href"), r = await page.request.get(href!); expect(r.status()).toBe(200); expect((await r.body()).equals(PNG)).toBe(true);
  const anon = await page.context().browser()!.newContext(); expect((await anon.request.get("http://localhost:3000" + href, { maxRedirects: 0 })).status()).toBe(401); await anon.close();
});
test("recipe", async () => { await page.goto(`/production/recipes/${flour}`); await choose(page, "(Item|Material)", "Brown beans"); await page.getByLabel(/^Quantity/).fill("1.35"); await click("Save recipe"); await expect.poll(async () => (await b.owner.rows("recipe_items")).length).toBe(1); });
test("damage, transfer and stock count", async () => {
  await page.goto("/inventory/adjustments?new=1"); await choose(page, "Item", "Brown beans"); await page.getByLabel("What happened?").selectOption({ label: "Damaged" }); await page.getByLabel(/^Quantity/).fill("5"); await page.getByLabel("Explain what happened").fill("Wet bag"); await click("Submit"); await said(page, "Stock change submitted.");
  await page.goto("/inventory/transfer"); await page.getByLabel(/^To/).selectOption({ label: "Lagos shop" }); await choose(page, "Item", "Brown beans"); await page.getByLabel(/^Quantity/).fill("20"); await click("Move stock");
  await expect.poll(async () => (await b.owner.rows("inventory_balances")).filter((x) => x.item_id === beans).map((x) => Number(x.quantity)).sort((x, y) => x - y)).toEqual([20, 175]);
  await page.goto("/inventory/counts"); await click("Start a count"); await dialog().getByLabel("Store").selectOption({ label: "Main Store" }); await dialog().getByRole("button", { name: "Start counting" }).click(); await expect(page).toHaveURL(/counts\/[0-9a-f-]{36}/);
  await page.getByLabel(/Brown beans/).fill("174"); await page.getByLabel(/Beans flour/).fill("44"); await click("Submit count"); await expect.poll(async () => (await b.owner.rows("stock_counts"))[0].status).not.toBe("open");
});
test("quotation becomes an invoice", async () => {
  await page.goto("/quotations/new"); await choose(page, "Customer", "Chidi"); await choose(page, "Product", "Beans flour"); await page.getByLabel("Quantity").fill("3"); await click("Save quotation"); await expect(page.getByRole("heading", { level: 1, name: /QUO-/ })).toBeVisible();
  const pdf = await page.request.get(page.url().replace("/quotations/", "/api/pdf/quotation/")); expect(pdf.status()).toBe(200);
  await click("Turn into invoice"); await expect(page).toHaveURL(/invoices\/[0-9a-f-]{36}/); await said(page, "₦7,800.00");
});
test("customer return", async () => {
  await page.goto(`/orders/${order}`); await click("Record return"); const d = dialog(); await d.getByRole("textbox", { name: /Beans flour/ }).fill("1"); await d.getByLabel("Reason").fill("Torn pack"); await d.getByRole("button", { name: "Record return" }).click(); await said(page, "Return recorded.");
});
test("equipment and repairs", async () => {
  await page.goto("/assets/new"); await page.getByLabel("Name").fill("Hammer mill"); await page.getByLabel("How did you get it?").selectOption({ index: 1 }); await page.getByLabel("Purchase price").fill("900000"); await click("Add equipment"); await expect(page.getByRole("heading", { level: 1, name: "Hammer mill" })).toBeVisible();
  await click("Report a problem or service"); const d = dialog(); for (const x of await d.locator("select[required]").all()) await x.selectOption({ index: 1 }); await d.locator("textarea, input[type=text]").filter({ visible: true }).first().fill("Belt is loose"); await d.locator("button[type=submit]").click(); await expect(d).toBeHidden(); await said(page, "Belt is loose");
});
test("money in, new account and month end", async () => {
  await page.goto("/finance"); await click("Record money in or out"); let d = dialog(); await d.getByLabel("What is it?").selectOption({ index: 1 }); await d.getByLabel("Amount").fill("500000"); await d.getByLabel("Account").selectOption({ label: "Bank account" }); await d.getByLabel("Description").fill("Owner put money in"); await d.getByRole("button", { name: "Record" }).click(); await expect(d).toBeHidden(); await said(page, "₦500,000.00");
  await click("Add bank or cash account"); d = dialog(); await d.getByLabel("Name").fill("Savings"); await d.getByRole("button", { name: "Add account" }).click(); await said(page, "Savings");
});
test("roles, lists, approval rules, preferences and password", async () => {
  await page.goto("/staff/roles/new"); await page.getByLabel("Role name").fill("Shop keeper"); await page.getByLabel("See stock levels").check(); await click("Save role"); await said(page, "Role saved.");
  await page.goto("/settings?tab=lists"); await click("Add"); await dialog().getByLabel("Name").fill("Abuja shop"); await dialog().getByLabel("Short code").fill("ABJ"); await dialog().getByRole("button", { name: "Add store" }).click(); await said(page, "Abuja shop");
  await page.goto("/settings?tab=rules"); await page.getByLabel(/Warn when production loss/).fill("30"); await click("Save settings"); await said(page, "Settings saved.");
  await page.goto("/settings?tab=numbers"); await click("Save settings"); await said(page, "Settings saved.");
  await page.goto("/profile"); await page.getByLabel("New password").fill(PASSWORD + "2"); await click("Change password"); await expect(page.getByLabel("New password")).toHaveValue("");
  const p = await (await page.context().browser()!.newContext()).newPage(); await signIn(p, b.owner.email, PASSWORD + "2"); await p.close();
});
