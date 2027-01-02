import { expect, test } from "@playwright/test";
import { business, signIn } from "./helpers";
test("nothing typed is lost when the button is tapped before the page is ready", async ({ page }) => {
  const b = await business(); await page.route("**/*.js*", async (r) => { await new Promise((x) => setTimeout(x, 1500)); await r.continue(); });
  await page.goto("/login", { waitUntil: "commit" }); await page.getByLabel("Email").fill(b.owner.email); await page.getByLabel("Password").fill("Passw0rd!test"); await expect(page.getByRole("button", { name: "Sign in" })).toBeDisabled();
  await page.getByRole("button", { name: "Sign in" }).click(); await expect(page).toHaveURL(/dashboard/);
});
test("a forgotten password is reset from the emailed link", async ({ page, request }) => {
  const b = await business(); await page.goto("/login"); await page.getByRole("link", { name: "Forgot your password?" }).click(); await expect(page.getByRole("heading", { name: "Reset your password" })).toBeVisible(); await page.getByLabel("Email").fill(b.owner.email); await page.getByRole("button", { name: "Send link" }).click(); await expect(page.getByRole("heading", { name: "Check your email" })).toBeVisible();
  // Mailpit is the local stand-in for a real mail server
  let html = ""; await expect.poll(async () => { const l = await (await request.get(`http://127.0.0.1:54324/api/v1/search?query=to:${b.owner.email}`)).json(); if (!l.messages?.length) return 0; html = (await (await request.get(`http://127.0.0.1:54324/api/v1/message/${l.messages[0].ID}`)).json()).HTML; return 1; }).toBe(1);
  await page.goto(html.match(/href="([^"]+)"/)![1].replace(/&amp;/g, "&")); await page.getByLabel("New password").fill("BrandNew1!"); await page.getByLabel("Type it again").fill("BrandNew1!"); await page.getByRole("button", { name: "Save password" }).click(); await expect(page).toHaveURL(/dashboard/);
  await page.context().clearCookies(); await signIn(page, b.owner.email, "BrandNew1!");
});
