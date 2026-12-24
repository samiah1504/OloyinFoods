import { devices, expect, test } from "@playwright/test";
import { business, PASSWORD, said, signIn } from "./helpers";
const { defaultBrowserType: _, ...phone } = devices["Pixel 7"]; void _;
test.use({ ...phone });
let b: Awaited<ReturnType<typeof business>>;
test.beforeAll(async () => { b = await business(); });

test("signed-out visitors reach nothing", async ({ page, request }) => {
  for (const p of ["/dashboard", "/finance", "/staff"]) { await page.goto(p); await expect(page).toHaveURL(/login/); }
  expect((await request.get("/api/reports/pnl?format=xlsx", { maxRedirects: 0 })).status()).not.toBe(200);
  expect((await request.post("/api/rpc", { data: { action: "money_record", payload: {}, key: crypto.randomUUID() } })).status()).toBeGreaterThanOrEqual(400);
  expect((await request.get("/api/cron/daily")).status()).toBe(401);
  expect((await request.get("/api/cron/daily", { headers: { authorization: `Bearer ${process.env.CRON_SECRET}` } })).status()).toBe(200);
  await page.goto("/login"); await page.getByLabel("Email").fill(b.owner.email); await page.getByLabel("Password").fill("wrong-password"); await page.getByRole("button", { name: "Sign in" }).click(); await expect(page.getByRole("alert").first()).toBeVisible(); await expect(page).toHaveURL(/login/);
});
test("a storekeeper on a phone sees their work, not the money", async ({ page }) => {
  const s = await b.staff("storekeeper", "Hauwa Musa"); await signIn(page, s.email); await expect(page).toHaveURL(/home/); await said(page, "Hello, Hauwa");
  for (const p of ["/finance", "/reports/pnl", "/staff", "/settings", "/activity", "/costing", "/dashboard"]) { await page.goto(p); await expect(page, p).toHaveURL(/home/); }
  expect((await page.request.get("/api/reports/pnl?format=xlsx", { maxRedirects: 0 })).status()).not.toBe(200);
  await page.goto("/inventory/raw-materials"); await expect(page.locator("main")).not.toContainText("₦");
  expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0);
});
test("staff submit an expense by phone, the owner approves it", async ({ page, browser }) => {
  const s = await b.staff("production_supervisor", "Kunle Ajayi"); await signIn(page, s.email); await page.goto("/expenses/new");
  await page.getByLabel("What was it for?").fill("New sieve"); await page.getByLabel(/^Amount/).fill("14500"); await page.getByLabel(/^Category/).selectOption({ label: "Factory maintenance" });
  await page.getByRole("button", { name: "Submit expense" }).click(); await said(page, "Waiting for approval");
  const o = await (await browser.newContext()).newPage(); await signIn(o, b.owner.email); await o.goto("/approvals"); await said(o, "New sieve"); await o.getByRole("button", { name: "Approve" }).filter({ visible: true }).first().click(); await said(o, "Expense approved."); await o.close();
  await page.reload(); await said(page, "Approved");
});
test("the owner adds a staff member who can sign in, then blocks them", async ({ page, browser }) => {
  await signIn(page, b.owner.email); await page.goto("/staff/new"); const email = `driver-${b.tag}@e2e.test`;
  await page.getByLabel("Full name").fill("Sani Bello"); await page.getByLabel("Login email").fill(email); await page.getByLabel(/^Role/).selectOption({ label: "Logistics Officer" }); await page.getByLabel("First password").fill(PASSWORD); await page.getByRole("button", { name: "Add staff member" }).click();
  await expect(page.getByRole("heading", { level: 1, name: "Sani Bello" })).toBeVisible();
  const d = await (await browser.newContext()).newPage(); await signIn(d, email); await said(d, "Hello, Sani");
  await page.getByLabel(/^Active/).uncheck(); await page.getByRole("button", { name: "Save changes" }).click(); await said(page, "Inactive");
  await d.goto("/orders"); await expect(d).toHaveURL(/no-access|login/); await d.close();
});
