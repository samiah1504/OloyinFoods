import { expect, test } from "@playwright/test";
import { admin, PASSWORD } from "./helpers";
test("first run: the owner creates the business once, and only once", async ({ page }) => {
  test.skip((await admin.rpc("setup_needed")).data !== true, "needs an empty database (npx supabase db reset)");
  await page.goto("/"); await expect(page).toHaveURL(/setup/);
  await page.getByLabel("Business name").fill("Oloyin Foods"); await page.getByLabel("Your full name").fill("Ada Owner"); await page.getByLabel("Your email").fill("first-owner@e2e.test"); await page.getByLabel("Password").fill(PASSWORD);
  await page.getByLabel("Setup code").fill("wrong"); await page.getByRole("button", { name: "Create business" }).click(); await expect(page.getByText("The setup code is not correct.")).toBeVisible();
  await page.getByLabel("Setup code").fill(process.env.SETUP_TOKEN!); await page.getByRole("button", { name: "Create business" }).click();
  await expect(page).toHaveURL(/dashboard/);
  await page.context().clearCookies(); await page.goto("/setup"); await expect(page).toHaveURL(/login/);
});
