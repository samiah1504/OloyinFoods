import { createClient } from "@supabase/supabase-js";
import { config } from "dotenv";
import { randomUUID } from "node:crypto";
import { expect, type Page } from "@playwright/test";
config({ path: ".env.local", quiet: true });
const url = process.env.NEXT_PUBLIC_SUPABASE_URL!;
if (!/127\.0\.0\.1|localhost/.test(url)) throw new Error("Browser tests only run against a local Supabase.");
export const admin = createClient(url, process.env.SUPABASE_SECRET_KEY!, { auth: { persistSession: false } });
export const PASSWORD = "Passw0rd!test";
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Any = any;

async function login(email: string) {
  const { data, error } = await admin.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true });
  if (error) throw error;
  const c = createClient(url, process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!, { auth: { persistSession: false } });
  const s = await c.auth.signInWithPassword({ email, password: PASSWORD }); if (s.error) throw s.error;
  return { id: data.user.id, email, c, do: async (fn: string, p: object): Promise<Any> => { const r = await c.rpc(fn, { p, p_key: randomUUID() }); if (r.error) throw new Error(`${fn}: ${r.error.message}`); return r.data; }, rows: async (t: string): Promise<Any[]> => { const r = await c.from(t).select("*"); if (r.error) throw r.error; return r.data; } };
}
/** A separate business for each test file, so files can run side by side. */
export async function business() {
  const tag = randomUUID().slice(0, 8), owner = await login(`owner-${tag}@e2e.test`);
  const { error } = await admin.rpc("bootstrap_business", { p_user: owner.id, p_name: `Shop ${tag}`, p_full_name: "Ada Owner", p_only_if_empty: false }); if (error) throw error;
  const staff = async (key: string, full_name: string) => { const u = await login(`${key}-${tag}@e2e.test`); await owner.do("staff_save", { full_name, user_id: u.id, role_id: (await owner.rows("roles")).find((r) => r.key === key).id }); return u; };
  return { tag, owner, staff };
}
export async function signIn(page: Page, email: string, password = PASSWORD) {
  await page.goto("/login"); await page.getByLabel("Email").fill(email); await page.getByLabel("Password").fill(password);
  await page.getByRole("button", { name: "Sign in" }).click(); await expect(page).not.toHaveURL(/login/);
}
export async function choose(page: Page, label: string, text: string, nth = 0) {
  const box = page.getByRole("combobox", { name: new RegExp("^" + label) }).nth(nth); await box.click(); await box.fill(text); await page.getByRole("option", { name: text }).first().click();
}
export const said = (page: Page, text: string | RegExp) => expect(page.getByText(text).filter({ visible: true }).first()).toBeVisible();
