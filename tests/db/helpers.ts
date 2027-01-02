import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { config } from "dotenv";
import { randomUUID } from "node:crypto";
import { expect } from "vitest";

config({ path: ".env.local", quiet: true });
const url = process.env.NEXT_PUBLIC_SUPABASE_URL!;
const anon = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!;
if (!/127\.0\.0\.1|localhost/.test(url)) throw new Error("Database tests only run against a local Supabase.");
export const admin = createClient(url, process.env.SUPABASE_SECRET_KEY!, { auth: { persistSession: false } });
export const anonClient = () => createClient(url, anon, { auth: { persistSession: false } });

export type Json = Record<string, unknown>;
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Any = any;
export class User {
  constructor(public db: SupabaseClient, public id: string) {}
  async raw(fn: string, p: Json = {}, key = randomUUID()) { return this.db.rpc(fn, { p, p_key: key }); }
  async ok(fn: string, p: Json = {}, key = randomUUID()): Promise<Any> {
    const { data, error } = await this.raw(fn, p, key);
    if (error) throw new Error(`${fn}: ${error.message}`);
    return data;
  }
  async fail(fn: string, p: Json, match: RegExp) {
    const { error } = await this.raw(fn, p);
    expect(error, `${fn} should have failed`).toBeTruthy();
    expect(error!.message).toMatch(match);
  }
  async rows(table: string, filter: Json = {}): Promise<Any[]> {
    let q = this.db.from(table).select("*");
    for (const [k, v] of Object.entries(filter)) q = q.eq(k, v as string);
    const { data, error } = await q;
    if (error) throw new Error(`${table}: ${error.message}`);
    return data!;
  }
  async one(table: string, filter: Json): Promise<Any> { return (await this.rows(table, filter))[0]; }
  async report(type: string, from = "2020-01-01", to = today): Promise<Any> {
    const { data, error } = await this.db.rpc("get_report", { p_type: type, p_from: from, p_to: to });
    if (error) throw new Error(error.message);
    return data;
  }
}
export const today = new Date(Date.now() + 3600e3).toISOString().slice(0, 10); // Lagos is UTC+1
export const daysAgo = (n: number) => new Date(Date.now() + 3600e3 - n * 864e5).toISOString().slice(0, 10);

async function login(email: string, name: string) {
  const { data, error } = await admin.auth.admin.createUser({ email, password: "Passw0rd!test", email_confirm: true, user_metadata: { name } });
  if (error) throw error;
  const db = anonClient();
  const s = await db.auth.signInWithPassword({ email, password: "Passw0rd!test" });
  if (s.error) throw s.error;
  return new User(db, data.user.id);
}

export async function makeBusiness() {
  const tag = randomUUID().slice(0, 8);
  const owner = await login(`owner-${tag}@test.local`, "Owner");
  const { data: biz, error } = await admin.rpc("bootstrap_business", { p_user: owner.id, p_name: `Test ${tag}`, p_full_name: "Owner Test", p_only_if_empty: false });
  if (error) throw error;
  const by = async (t: string, col: string) => Object.fromEntries((await owner.rows(t)).map((r) => [r[col], r.id])) as Record<string, string>;
  const ref = { unit: await by("units", "code"), role: await by("roles", "key"), list: await by("price_lists", "key"), cat: await by("expense_categories", "name"), cash: await by("v_cash_accounts", "name"), store: (await owner.rows("warehouses"))[0].id as string, assetCat: await by("asset_categories", "name") };
  const staff = async (role: string) => {
    const u = await login(`${role}-${randomUUID().slice(0, 8)}@test.local`, role);
    await owner.ok("staff_save", { full_name: role.replace(/_/g, " "), role_id: ref.role[role], user_id: u.id });
    return u;
  };
  const save = async (entity: string, data: Json) => (await owner.ok("master_save", { entity, data })).id as string;
  const item = (name: string, item_type: string, unit = "kg", extra: Json = {}) => save("items", { name, item_type, unit_id: ref.unit[unit], ...extra });
  const buy = async (item_id: string, quantity: number, unit_price: number, extra: Json = {}) => {
    const s = extra.supplier_id ?? (await save("suppliers", { name: "Supplier " + randomUUID().slice(0, 6) }));
    const p = await owner.ok("purchase_create", { supplier_id: s, purchase_date: today, items: [{ item_id, quantity, unit_price }], ...extra });
    const lines = await owner.rows("v_purchase_items", { purchase_id: p.id });
    await owner.ok("purchase_receive", { purchase_id: p.id, warehouse_id: ref.store, receipt_date: extra.purchase_date ?? today, items: lines.map((l) => ({ purchase_item_id: l.id, quantity: l.quantity })) });
    return p.id as string;
  };
  return { id: biz as string, owner, ref, staff, save, item, buy };
}
export type Biz = Awaited<ReturnType<typeof makeBusiness>>;

const sum = (a: Any[], f: (x: Any) => number) => Math.round(a.reduce((s, x) => s + Number(f(x)), 0) * 100) / 100;

/** The books must agree with every sub-ledger after any sequence of actions. */
export async function checkBooks(b: Biz) {
  const o = b.owner;
  const acc = Object.fromEntries((await o.rows("v_accounts")).map((a) => [a.code, Number(a.balance)]));
  const entries = await o.rows("financial_entries");
  expect(sum(entries, (e) => e.debit - e.credit), "trial balance").toBeCloseTo(0, 2);
  const bal = await o.rows("inventory_balances"), mov = await o.rows("inventory_movements"), stock = await o.rows("v_stock");
  expect(sum(bal, (x) => x.value), "balances = movements (value)").toBe(sum(mov, (x) => x.value));
  expect(sum(bal, (x) => x.quantity), "balances = movements (qty)").toBeCloseTo(sum(mov, (x) => x.quantity), 2);
  for (const [t, c] of [["raw_material", "1200"], ["packaging", "1210"], ["finished_good", "1220"], ["processed", "1225"], ["supply", "1240"]])
    expect(sum(stock.filter((s) => s.item_type === t), (x) => x.value), `stock ledger ${t}`).toBeCloseTo(acc[c], 2);
  const inv = (await o.rows("invoices")).filter((i) => ["sent", "partially_paid", "paid"].includes(i.status));
  expect(sum(inv, (i) => i.total_amount - i.credited_amount - i.amount_paid), "receivables = open invoices").toBeCloseTo(acc["1100"], 2);
  expect(sum(await o.rows("purchases"), (p) => p.received_value - p.amount_paid), "payables = open purchases").toBeCloseTo(acc["2000"], 2);
  expect(sum((await o.rows("customer_payments")).filter((p) => !p.voided_at), (p) => p.unallocated_amount), "customer credit").toBeCloseTo(acc["2100"], 2);
  expect(sum((await o.rows("expenses")).filter((e) => e.status === "approved" && e.treatment !== "purchase"), (e) => e.amount - e.amount_paid), "expenses payable").toBeCloseTo(acc["2300"], 2);
  const open = (await o.rows("production_batches")).filter((x) => ["in_progress", "submitted"].includes(x.status)).map((x) => x.id);
  const jobs = (await o.rows("production_jobs")).filter((x) => ["waiting", "active", "submitted"].includes(x.status));
  expect(sum((await o.rows("production_inputs")).filter((i) => open.includes(i.batch_id)), (i) => i.total_cost) + sum(jobs, (x) => x.input_cost + x.extra_cost - x.stocked_cost), "work in progress").toBeCloseTo(acc["1230"], 2);
  // every lot of every bag and packing session is worth what the records say went into it
  for (const s of (await o.rows("packing_sessions")).filter((x) => x.status === "completed")) {
    const src = sum((await o.rows("packing_sources", { session_id: s.id })), (x) => x.cost);
    expect(Number(s.material_cost) + Number(s.wastage_cost) + Number(s.leftover_cost) + Number(s.old_packaging_cost), `packing ${s.session_no}`).toBeCloseTo(src, 2);
  }
  const r = await o.report("balance");
  expect(Number(r.assets)).toBeCloseTo(Number(r.liabilities) + Number(r.equity) + Number(r.retained_profit), 2);
  return acc;
}
