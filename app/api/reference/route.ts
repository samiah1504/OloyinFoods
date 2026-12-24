import { NextResponse } from "next/server";
import { rows } from "@/lib/list";
import { can, getMe } from "@/lib/session";
/** Short lists the phone keeps so forms still work without internet. No costs or balances. */
export async function GET() {
  const me = await getMe();
  if (!me) return NextResponse.json({ error: "Signed out" }, { status: 401 });
  const [items, stores, cats, units, depts, customers, prices, recipes, parts] = await Promise.all([
    rows("v_stock", { is_active: true }, "name", true, 5000), rows("warehouses", { is_active: true }, "name"), rows("expense_categories", { is_active: true }, "sort"), rows("units", { is_active: true }, "name"), rows("departments", { is_active: true }, "name"),
    can(me, "sales.manage") ? rows("v_customers", { is_active: true }, "full_name", true, 10000) : [], can(me, "sales.manage") ? rows("v_product_costs", {}, undefined, true, 5000) : [],
    can(me, "production.manage") ? rows("recipes") : [], can(me, "production.manage") ? rows("recipe_items", {}, undefined, true, 10000) : [],
  ]);
  return NextResponse.json({
    userId: me.id, name: me.full_name, permissions: me.permissions, savedAt: Date.now(),
    items: items.map((i) => ({ id: i.id, name: i.name, item_type: i.item_type, unit: i.unit })), stores: stores.map((s) => ({ id: s.id, name: s.name, is_default: s.is_default })),
    categories: cats.filter((c) => c.treatment !== "purchase").map((c) => ({ id: c.id, name: c.name, production: c.treatment === "production" })), units: units.map((u) => ({ id: u.id, name: u.name })), departments: depts.map((d) => ({ id: d.id, name: d.name })),
    customers: customers.map((c) => ({ id: c.id, name: c.full_name, phone: c.phone, category: c.category })), recipes: Object.fromEntries(recipes.map((r) => [r.product_id, parts.filter((x) => x.recipe_id === r.id).map((x) => ({ item_id: x.item_id, quantity: Number(x.quantity) }))])), prices: Object.fromEntries(prices.map((p) => [p.id, p.prices ?? {}])),
  }, { headers: { "Cache-Control": "no-store" } });
}
