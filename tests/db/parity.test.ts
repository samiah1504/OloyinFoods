import { beforeAll, describe, expect, it } from "vitest";
import { orderTotal, suggestPrice } from "@/lib/calc";
import { anonClient, checkBooks, makeBusiness, today, type Biz } from "./helpers";

/** What a form shows before saving must be what the database stores. */
describe("form previews match the database", () => {
  let b: Biz, product: string, customer: string;
  beforeAll(async () => { b = await makeBusiness(); product = await b.item("Flour", "finished_good", "pack"); customer = await b.save("customers", { full_name: "Ada" }); });
  it("suggested prices", async () => {
    await Promise.all([[1600, 25], [1862.58, 33.3], [0.01, 50], [999999.99, 12.5], [1129.97, 17]].flatMap(([c, p]) => (["markup", "margin"] as const).map(async (m) => {
      const { data, error } = await b.owner.db.rpc("suggest_price", { p_cost: c, p_method: m, p_pct: p });
      expect(error).toBeNull(); expect(Number(data), `${m} ${c} ${p}`).toBe(suggestPrice(c, m, p));
    })));
  });
  it("order totals", async () => {
    for (const [lines, discount, delivery] of [[[{ quantity: 3, unit_price: 333.33, discount: 10 }], 0, 0], [[{ quantity: 7.5, unit_price: 1249.99 }, { quantity: 2, unit_price: 0.55 }], 125.5, 2500]] as const) {
      const o = await b.owner.ok("order_create", { customer_id: customer, order_date: today, warehouse_id: b.ref.store, delivery_charge: delivery, order_discount: discount, items: lines.map((l) => ({ item_id: product, ...l })) });
      expect(Number((await b.owner.one("sales_orders", { id: o.id })).total_amount)).toBe(orderTotal([...lines], discount, delivery).total);
    }
  });
});
describe("settings that protect the books", () => {
  it("strangers cannot register themselves", async () => { const { error } = await anonClient().auth.signUp({ email: `stranger-${crypto.randomUUID()}@test.local`, password: "Passw0rd!test" }); expect(error?.message).toMatch(/not allowed|disabled/i); });
  it("a new expense category is always an operating expense", async () => {
    const b = await makeBusiness(), id = await b.save("expense_categories", { name: "Snacks", treatment: "production" });
    expect((await b.owner.one("expense_categories", { id })).treatment).toBe("operating");
    await b.owner.ok("master_save", { entity: "expense_categories", id, data: { name: "Staff snacks", treatment: "purchase" } });
    expect(await b.owner.one("expense_categories", { id })).toMatchObject({ name: "Staff snacks", treatment: "operating" });
  });
  it("a decided request stops showing as waiting", async () => {
    const b = await makeBusiness(), sup = await b.staff("production_supervisor");
    const e = await sup.ok("expense_create", { description: "Sieve", amount: 5000, category_id: b.ref.cat["Factory maintenance"], expense_date: today });
    const open = async () => (await b.owner.rows("notifications")).filter((n) => n.type === "new_expense" && !n.read_at).length;
    expect(await open()).toBe(1);
    await b.owner.ok("expense_decide", { id: e.id, action: "approved" });
    expect(await open()).toBe(0);
    await checkBooks(b);
  });
});
