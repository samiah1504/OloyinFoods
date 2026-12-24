import { devices, expect, test } from "@playwright/test";
import { business, said, signIn } from "./helpers";
const { defaultBrowserType: _, ...phone } = devices["Pixel 7"]; void _;
test.use({ ...phone });
test("work recorded without internet is sent once when it returns", async ({ page, context }) => {
  const b = await business(), s = await b.staff("production_supervisor", "Kunle Ajayi"); await signIn(page, s.email);
  await page.evaluate(async () => { await navigator.serviceWorker.ready; });
  await expect.poll(() => page.evaluate(async () => { for (const k of await caches.keys()) if (await (await caches.open(k)).match("/offline")) return true; return false; })).toBe(true);
  await page.goto("/offline"); await said(page, /Lists saved for Kunle Ajayi/);
  await context.setOffline(true); await page.goto("/expenses"); // any page falls back to the offline desk
  await said(page, "You are offline"); await page.getByRole("button", { name: "Submit an expense" }).click();
  await page.getByLabel("What was it for?").fill("Diesel, no signal"); await page.getByLabel(/^Amount/).fill("7000"); await page.getByLabel(/^Category/).selectOption({ label: "Factory maintenance" }); await page.getByRole("button", { name: "Save expense" }).click();
  await said(page, "Waiting to be sent"); expect((await b.owner.rows("expenses")).length).toBe(0);
  await context.setOffline(false);
  const send = page.getByRole("button", { name: "Send now" }); if (await send.isVisible().catch(() => false)) await send.click().catch(() => {});
  await expect.poll(async () => (await b.owner.rows("expenses")).length, { timeout: 20_000 }).toBe(1);
  await page.reload(); await page.waitForTimeout(1500); expect((await b.owner.rows("expenses")).length).toBe(1); await expect(page.getByText("Waiting to be sent")).toBeHidden();
  const m = await (await page.request.get("/manifest.webmanifest")).json(); expect(m.display).toBe("standalone"); expect(m.icons.length).toBeGreaterThan(1);
});
