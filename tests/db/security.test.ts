import { beforeAll, describe, expect, it } from "vitest";
import { admin, anonClient, makeBusiness, today, type Biz, type User } from "./helpers";

describe("access control", () => {
  let a: Biz, other: Biz, keeper: User, sales: User;
  beforeAll(async () => {
    [a, other] = await Promise.all([makeBusiness(), makeBusiness()]);
    keeper = await a.staff("storekeeper"); sales = await a.staff("sales_officer");
    const i = await a.item("Beans", "raw_material"); await a.buy(i, 10, 100);
    await a.save("customers", { full_name: "Private Customer", phone: "08011112222" });
  });

  it("signed-out visitors get nothing", async () => {
    const c = anonClient();
    for (const t of ["businesses", "customers", "v_customers", "financial_entries", "v_stock"]) { const { data } = await c.from(t).select("*"); expect(data ?? []).toEqual([]); }
    expect((await c.rpc("get_report", { p_type: "pnl", p_from: today, p_to: today })).error).toBeTruthy();
    expect((await c.rpc("bootstrap_business", { p_user: a.owner.id, p_name: "Hack", p_full_name: "x" })).error).toBeTruthy();
  });

  it("no table or view leaks rows from another business", async () => {
    const { data: tables } = await admin.from("permissions").select("code"); expect(tables!.length).toBeGreaterThan(30);
    for (const t of ["businesses", "profiles", "staff", "customers", "suppliers", "items", "purchases", "inventory_movements", "inventory_balances", "financial_transactions", "financial_entries", "audit_logs", "notifications", "roles", "reporting_periods",
      "v_stock", "v_stock_lines", "v_movements", "v_purchases", "v_purchase_items", "v_receipts", "v_suppliers", "v_customers", "v_accounts", "v_cash_accounts", "v_ledger", "v_staff", "v_people", "v_audit", "v_approvals", "v_product_costs"]) {
      const mine = await a.owner.rows(t), theirs = new Set((await other.owner.rows(t)).map((r) => String(r.id)));
      expect(mine.filter((r) => theirs.has(String(r.id))), t).toEqual([]);
    }
  });

  it("references to another business are refused", async () => {
    const theirs = (await other.owner.rows("warehouses"))[0].id, item = (await a.owner.rows("items"))[0].id;
    await a.owner.fail("adjustment_create", { item_id: item, warehouse_id: theirs, kind: "damage", quantity: 1, reason: "x" }, /not found/);
    await other.owner.fail("master_save", { entity: "items", id: item, data: { name: "Stolen" } }, /not found/);
  });

  it("nobody writes to tables directly, not even the owner", async () => {
    for (const t of ["inventory_balances", "inventory_movements", "financial_entries", "customers", "expenses", "role_permissions", "audit_logs"]) {
      expect((await a.owner.db.from(t).insert({})).error, `insert ${t}`).toBeTruthy();
      expect((await a.owner.db.from(t).delete().neq("business_id", "00000000-0000-0000-0000-000000000000")).error, `delete ${t}`).toBeTruthy();
    }
    expect((await a.owner.db.from("inventory_balances").update({ quantity: 999 }).gt("quantity", 0)).error).toBeTruthy();
  });

  it("ledgers cannot be edited even with the service key", async () => {
    for (const t of ["financial_entries", "inventory_movements", "audit_logs"]) expect((await admin.from(t).delete().eq("business_id", a.id)).error?.message).toMatch(/permanent/);
  });

  it("staff only see their own modules and never see costs", async () => {
    for (const type of ["pnl", "cashflow", "expenses", "sales", "inventory"]) expect((await keeper.db.rpc("get_report", { p_type: type, p_from: today, p_to: today })).error?.message).toMatch(/permission/);
    expect((await keeper.db.rpc("get_dashboard", { p_from: today, p_to: today })).error?.message).toMatch(/permission/);
    for (const t of ["v_customers", "v_accounts", "v_ledger", "financial_entries", "v_staff", "v_audit", "purchases", "inventory_balances", "v_invoices"]) expect(await keeper.rows(t), t).toEqual([]);
    const [s] = await keeper.rows("v_stock"); expect(s.on_hand).toBe(10); expect(s.value).toBeNull();
    const [p] = await keeper.rows("v_purchases"); expect(p.total_amount).toBeNull();
    expect((await keeper.rows("v_movements"))[0].value).toBeNull();
    expect(await sales.rows("v_purchases")).toEqual([]); expect((await sales.rows("v_customers")).length).toBe(1);
  });

  it("staff cannot act outside their role or raise their own access", async () => {
    await keeper.fail("payment_receive", { amount: 1 }, /permission/);
    await sales.fail("adjustment_create", {}, /permission/);
    await sales.fail("money_record", {}, /permission/);
    await keeper.fail("role_save", {}, /permission/);
    await sales.fail("staff_save", { full_name: "x" }, /permission/);
    const internal = await sales.db.schema("app" as "public").rpc("post" as never); expect(internal.error).toBeTruthy();
  });

  it("personal exceptions and deactivation apply immediately", async () => {
    await a.owner.ok("staff_access", { user_id: sales.id, overrides: { "customers.view": false, "customers.manage": false, "sales.manage": false, "expenses.view": true } });
    expect(await sales.rows("v_customers")).toEqual([]);
    const s = await a.owner.one("v_staff", { profile_id: sales.id });
    await a.owner.ok("staff_save", { id: s.id, full_name: s.full_name, is_active: false });
    expect(await sales.rows("v_expenses")).toEqual([]);
    expect((await sales.db.rpc("get_me")).data).toBeNull();
    await sales.fail("expense_create", {}, /not active/);
  });

  it("uploads stay inside the uploader's own folder and are private", async () => {
    const file = new Blob([new Uint8Array([137, 80, 78, 71])], { type: "image/png" });
    const path = `${a.id}/${keeper.id}/receipt.png`;
    expect((await keeper.db.storage.from("documents").upload(path, file)).error).toBeNull();
    expect((await keeper.db.storage.from("documents").upload(`${a.id}/${a.owner.id}/x.png`, file)).error).toBeTruthy();
    expect((await keeper.db.storage.from("documents").upload(`${other.id}/${keeper.id}/x.png`, file)).error).toBeTruthy();
    expect((await keeper.db.storage.from("documents").upload(`${a.id}/${keeper.id}/x.html`, new Blob(["<b>"], { type: "text/html" }))).error).toBeTruthy();
    const cat = a.ref.cat["Fuel"];
    await keeper.ok("expense_create", { description: "Fuel for generator", amount: 100, category_id: cat, attachments: [{ path, name: "receipt.png", mime: "image/png", size: 4 }] });
    expect((await a.owner.db.storage.from("documents").download(path)).error).toBeNull();
    expect((await other.owner.db.storage.from("documents").download(path)).error).toBeTruthy();
    await keeper.fail("expense_create", { description: "Fake file", amount: 100, category_id: cat, attachments: [{ path: `${other.id}/x/y.png`, name: "y" }] }, /verified/);
  });

  it("daily jobs flag overdue invoices once and prepare last month's report", async () => {
    const p = await a.item("Pack", "finished_good", "pcs"), c = (await a.owner.rows("v_customers"))[0].id;
    const d = new Date(Date.now() - 40 * 864e5).toISOString().slice(0, 10);
    await a.owner.ok("invoice_create", { customer_id: c, issue: true, invoice_date: d, due_date: d, items: [{ item_id: p, quantity: 1, unit_price: 50 }] });
    expect((await a.owner.one("v_invoices", {})).status).toBe("overdue");
    expect((await a.owner.db.rpc("run_daily_jobs")).error).toBeTruthy();
    for (let i = 0; i < 2; i++) expect((await admin.rpc("run_daily_jobs")).error).toBeNull();
    expect(await a.owner.rows("notifications", { type: "overdue_invoice" })).toHaveLength(1);
    expect(await a.owner.rows("notifications", { type: "monthly_report" })).toHaveLength(1);
    expect((await a.owner.rows("reporting_periods"))[0].snapshot.pnl).toBeTruthy();
  });
});
