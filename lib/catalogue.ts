import "server-only";
import { qty } from "./format";
import { rows } from "./list";
/** Names, sizes and current prices only. Costs are left behind here, so they can never reach the customer's copy. */
export async function catalogueData() {
  const [products, packs, lists, other] = await Promise.all([rows("v_products", { is_active: true }, "name"), rows("v_packs", { is_active: true }, "quantity", true, 2000), rows("price_lists", {}, "sort"), rows("v_product_costs", {}, "name", true, 2000)]), mine = new Set((await rows("v_packs", {}, undefined, true, 2000)).map((k) => k.item_id));
  const num = (p: Record<string, unknown> | null) => Object.fromEntries(Object.entries(p ?? {}).map(([k, v]) => [k, Number(v)]));
  return { lists: lists.map((l) => ({ key: l.key as string, name: l.name as string })), products: [
    ...products.map((p) => ({ id: p.id as string, name: p.name as string, image_path: (p.image_path ?? null) as string | null, sizes: packs.filter((k) => k.product_id === p.id && k.prices).map((k) => ({ label: qty(k.quantity, k.unit), prices: num(k.prices) })) })),
    ...other.filter((o) => !mine.has(o.id) && o.prices).map((o) => ({ id: o.id as string, name: o.name as string, image_path: null, sizes: [{ label: `1 ${o.unit}`, prices: num(o.prices) }] })),
  ].filter((p) => p.sizes.length) };
}
