import { expect, test, type Browser, type Page } from "@playwright/test";
import { business, choose, said, signIn } from "./helpers";
// From raw bags to priced packs, clicked through the real screens: two workers, two days of packing, a price cut below cost.
test.describe.configure({ mode: "serial" });
let b: Awaited<ReturnType<typeof business>>, page: Page, other: Browser;
const errors: string[] = [], box = () => page.getByRole("dialog");
const click = (name: string | RegExp, on: Page | ReturnType<typeof box> = page) => on.getByRole("button", { name, exact: typeof name === "string" }).filter({ visible: true }).first().click();
test.beforeAll(async ({ browser }) => {
  other = browser; b = await business(); page = await (await browser.newContext()).newPage(); page.on("pageerror", (e) => errors.push(e.message));
  const o = b.owner, units = await o.rows("units"), kg = units.find((u) => u.code === "kg").id, pcs = units.find((u) => u.code === "pcs").id, [store] = await o.rows("warehouses"), cash = (await o.rows("v_cash_accounts"))[0].id;
  const add = async (name: string, item_type: string, unit_id: string) => (await o.do("master_save", { entity: "items", data: { name, item_type, unit_id } })).id, beans = await add("Brown beans", "raw_material", kg), bag = await add("Nylon bag", "packaging", pcs), label = await add("Label", "packaging", pcs);
  const s = await o.do("master_save", { entity: "suppliers", data: { name: "Saki Farmers" } }), p = await o.do("purchase_create", { supplier_id: s.id, items: [[beans, kg, 100, 1000], [bag, pcs, 200, 50], [label, pcs, 200, 20]].map(([item_id, unit_id, quantity, unit_price]) => ({ line_type: "stock", item_id, unit_id, quantity, unit_price })) });
  await o.do("purchase_receive", { purchase_id: p.id, warehouse_id: store.id, items: (await o.rows("purchase_items")).map((i) => ({ purchase_item_id: i.id, quantity: i.quantity })) }); void cash;
  for (const full_name of ["Iya Bose", "Sadia Lawal"]) await o.do("staff_save", { full_name, job_title: "Picker", status: "active" });
  await signIn(page, o.email);
});
test.afterAll(async () => { expect(errors).toEqual([]); await page.close(); });

test("set up a product with its stage", async () => {
  await page.goto("/production/setup/new"); await page.getByLabel(/^Name/).fill("Picked beans"); await choose(page, "Made from", "Brown beans"); await click("Add a stage");
  await page.getByLabel(/^Kind of work/).selectOption({ label: "Picking" }); await page.getByLabel(/^Becomes/).fill("Picked beans, bulk"); await click("Save product"); await said(page, "Product saved."); await said(page, "Made from Brown beans. What is packed: Picked beans, bulk.");
});
test("start today's batch and share the bags between two workers", async () => {
  await page.goto("/production"); await page.getByRole("link", { name: "Start production" }).first().click(); await page.getByRole("link", { name: /^Picked beans/ }).click();
  await page.getByLabel(/^How many bags/).fill("2"); await page.getByLabel(/^Weight of one bag/).fill("50"); await said(page, "100 kg in all."); await choose(page, "Worker", "Iya Bose"); await click("Add a worker"); await choose(page, "Worker", "Sadia Lawal", 1);
  const n = page.getByLabel(/^Bags/); await n.nth(0).fill("1"); await said(page, "1 bag left to give out."); await n.nth(1).fill("2"); await said(page, "1 bag too many."); await click("Start production"); await expect(page.getByRole("alert").filter({ hasText: "more than you are bringing out" })).toBeVisible();
  await click("Share equally"); await said(page, "All 2 bags given out."); await click("Start production"); await expect(page.getByRole("heading", { level: 1, name: "Picked beans, picking" })).toBeVisible(); await said(page, "100 kg of brown beans"); await said(page, /1 bag, 0 finished. Now on B-0001-2, day 1/);
  await click("Record today's output"); await box().getByLabel(/^Iya Bose/).fill("20"); await click("Save output", box()); await expect(box()).toBeHidden(); await said(page, "20 kg today");
});
test("record output day by day and finish, with the yield worked out", async () => {
  await page.goto("/production"); const row = page.getByRole("listitem").filter({ hasText: "B-0001-1" });
  for (const [q, total] of [["28", "48 kg"]]) { await row.getByRole("button", { name: "Record output" }).click(); await box().getByLabel(/^Output/).fill(q); await click("Save output", box()); await expect(box()).toBeHidden(); await expect(row).toContainText(total); }
  await row.getByRole("button", { name: "Record output" }).click(); await box().getByLabel(/^Output/).fill("5"); await click("Save output", box()); await expect(box().getByRole("alert")).toContainText("more than was given out"); await click("Close", box());
  await row.getByRole("button", { name: "Finish" }).click(); await expect(box()).toContainText("96.0%"); await click("Finish", box()); await said(page, "B-0001-1 finished."); await expect(page.getByRole("listitem").filter({ hasText: "B-0001-1" })).toHaveCount(0);
});
test("add pack sizes and see the full cost of one pack", async () => {
  await page.goto("/pricing"); await page.getByRole("link", { name: "Picked beans", exact: true }).click();
  for (const [size, cost] of [["5", "₦5,278.33"], ["2", "₦2,153.33"]]) { await click("Add a pack size"); await box().getByLabel("One pack holds").fill(size); await click("Add packaging", box()); await box().getByRole("combobox", { name: /^Item/ }).fill("Nylon"); await page.getByRole("option", { name: "Nylon bag" }).click(); await click("Add packaging", box()); await box().getByRole("combobox", { name: /^Item/ }).nth(1).fill("Label"); await page.getByRole("option", { name: "Label" }).click(); await click("Save size", box()); await expect(box()).toBeHidden(); await said(page, cost); }
});
test("pack part of the batch, then some more another day", async () => {
  await page.goto("/packing/new"); await page.getByLabel(/^Batch/).selectOption({ index: 1 }); await page.getByLabel("Made: Picked beans 5kg").fill("10"); await said(page, "That is 2 kg more than you have."); await page.getByLabel("Made: Picked beans 5kg").fill("4"); await page.getByLabel("Made: Picked beans 2kg").fill("3");
  await expect(page.getByText("Left unpacked").locator("xpath=following-sibling::dd")).toHaveText("22 kg"); await click("Save packing"); await expect(page.getByRole("heading", { level: 1, name: /^PACK-/ })).toBeVisible(); await said(page, "26 kg inside");
  await page.getByRole("link", { name: "Pack some more" }).click(); await page.getByLabel("Made: Picked beans 2kg").fill("5"); await page.getByLabel(/^Spilled or wasted/).fill("1"); await page.getByLabel(/^What happened/).fill("Torn bag"); await click("Save packing"); await said(page, "Torn bag"); await said(page, "11 kg");
  await page.goto("/inventory/processed?tab=all"); await expect(page.getByRole("row").filter({ hasText: "Picked beans" })).toContainText("36 kg"); await expect(page.getByRole("row").filter({ hasText: "Picked beans" })).toContainText("47 kg");
});
test("open a big pack to make small ones", async () => {
  await page.goto("/packing/new?kind=repack"); await page.getByLabel("Opened: Picked beans 5kg").fill("2"); await page.getByLabel("Made: Picked beans 2kg").fill("4"); await expect(page.getByText("Left over as bulk").locator("xpath=following-sibling::dd")).toHaveText("2 kg"); await click("Save repacking"); await said(page, "Repacked");
  const stock = Object.fromEntries((await b.owner.rows("v_packs")).map((k) => [Number(k.quantity), Number(k.on_hand)])); expect(stock).toEqual({ 2: 12, 5: 2 });
});
test("sell below cost only after a warning, a reason and a yes", async () => {
  await page.goto("/pricing"); await click("Change price"); await box().getByLabel(/^Retail price/).fill("3000"); await click("Save price", box()); await said(page, "New price saved.");
  await expect(box()).toBeHidden(); await click("Change price"); await box().getByLabel(/^Retail price/).fill("1700"); await expect(box()).toContainText("Below cost: you lose"); await box().getByLabel(/^Why are you selling below cost/).fill("Market fell"); await click("Save price", box()); await expect(box().getByRole("alert")).toContainText("loses"); await click("Yes, sell at this price", box()); await expect(box()).toBeHidden(); await said(page, "₦1,700.00"); await said(page, /Selling below cost/);
  await page.getByRole("link", { name: "Picked beans", exact: true }).click(); await said(page, "Market fell"); await expect(page.getByRole("row").filter({ hasText: "Market fell" })).toContainText("₦3,000.00");
});
test("orders use the new price, the price list hides costs, reports download", async () => {
  await page.goto("/orders/new"); await choose(page, "Product", "Picked beans 2kg"); await said(page, "₦1,700.00 each"); await said(page, /12 \S+ free to sell/);
  await page.goto("/pricing/catalogue"); const q = new URLSearchParams([["list", "retail"], ["on", "2027-01-02"], ...(await page.locator("input[name=product]").evaluateAll((x) => (x as HTMLInputElement[]).map((i) => ["product", i.value])))] as string[][]), pdf = await page.request.get(`/api/catalogue?${q}`); expect(pdf.status()).toBe(200); expect((await pdf.body()).subarray(0, 4).toString()).toBe("%PDF");
  expect((await page.request.get("/api/catalogue")).status()).toBe(400);
  for (const t of ["factory", "processed", "packing", "finished", "costing", "pricing"]) { for (const f of ["pdf", "xlsx"]) { const r = await page.request.get(`/api/reports/${t}?range=month&format=${f}`); expect(r.status(), `${t} ${f}`).toBe(200); expect((await r.body()).length).toBeGreaterThan(1500); } await page.goto(`/reports/${t}`); await expect(page.getByRole("heading", { level: 1 })).toBeVisible(); await expect(page.locator("main")).not.toContainText(/undefined|NaN/); }
  await page.goto("/dashboard"); await expect(page.getByRole("region", { name: "Factory" })).toContainText("Picked beans 2kg");
});
test("a picker sees their own bag and no money", async () => {
  const u = await b.staff("production_staff", "Ronke Alao"), me = (await b.owner.rows("staff")).find((s) => s.full_name === "Ronke Alao"), stage = (await b.owner.rows("product_stages"))[0], lots = await b.owner.rows("v_raw_lots"), sadia = (await b.owner.rows("v_jobs")).find((j) => j.bag_ref === "B-0001-2"); void lots;
  const o = b.owner; await o.do("job_cancel", { id: sadia.id, reason: "Giving it to someone else" }); await o.do("job_start", { stage_id: stage.id, worker_id: me.id, quantity: 30, warehouse_id: sadia.warehouse_id, bag_ref: "BNS-003" });
  const p = await (await other.newContext({ viewport: { width: 390, height: 844 }, isMobile: true })).newPage(); await signIn(p, u.email); await said(p, "Your work: BNS-003"); await p.goto("/production"); await expect(p.getByText("B-0001-1")).toHaveCount(0); await p.getByRole("button", { name: "Record output" }).click(); await p.getByRole("dialog").getByLabel(/^Output/).fill("9"); await p.getByRole("button", { name: "Save output" }).click(); await said(p, "9 kg"); await expect(p.locator("main")).not.toContainText("₦");
  for (const x of ["/pricing", "/costing", "/reports/factory", "/production/setup", "/production/jobs/new"]) { await p.goto(x); await expect(p, x).toHaveURL(/home/); } for (const x of ["/packing", "/inventory/processed", "/inventory/raw-materials"]) { await p.goto(x); await expect(p.locator("main")).not.toContainText("₦"); } expect((await p.request.get("/api/catalogue")).status()).toBe(403); await p.close();
});
