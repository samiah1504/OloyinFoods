import "server-only";
import type { ItemOpt, Product } from "@/components/line-forms";
import { bags, qty } from "./format";
import { options, rows } from "./list";
import type { Row } from "./types";

/** How much one bag of each item holds. */
export async function bagSizes(where: Row = {}) {
  const [units, conv] = await Promise.all([rows("units"), rows("item_unit_conversions", where, undefined, true, 5000)]), unit = units.find((u) => u.code === "bag")?.id as string | undefined, mine = conv.filter((c) => c.unit_id === unit);
  return { unit, sizes: Object.fromEntries(mine.map((c) => [c.item_id, Number(c.factor)])) as Record<string, number>, ids: Object.fromEntries(mine.map((c) => [c.item_id, c.id])) as Record<string, string> };
}
export async function itemOptions(filter?: (r: Row) => boolean): Promise<ItemOpt[]> {
  const [r, b] = await Promise.all([rows("v_stock", { is_active: true }, "name", true, 5000), bagSizes()]);
  return r.filter(filter ?? (() => true)).map((i) => ({ value: i.id, label: i.name, hint: `${bags(i.available, b.sizes[i.id], i.unit)} available`, type: i.item_type, unit_id: i.unit_id, unit: i.unit, available: Number(i.available), bag: b.sizes[i.id], last: Number(i.avg_cost) || undefined }));
}
export async function productOptions(): Promise<Product[]> {
  const [stock, price] = await Promise.all([rows("v_stock", { is_active: true, item_type: "finished_good" }, "name", true, 5000), rows("v_product_costs", {}, undefined, true, 5000)]);
  const p = new Map(price.map((x) => [x.id, x.prices ?? {}]));
  return stock.map((i) => ({ value: i.id, label: i.name, hint: `${qty(i.available, i.unit)} available`, unit: i.unit, available: Number(i.available), prices: p.get(i.id) ?? {} }));
}
/** Default store first, so forms open with the right one chosen. */
export async function storeOptions() { return options((await rows("warehouses", { is_active: true }, "name")).sort((a, b) => Number(b.is_default) - Number(a.is_default))); }
export async function customerOptions() { return (await rows("v_customers", { is_active: true }, "full_name", true, 10000)).map((c) => ({ value: c.id as string, label: c.full_name as string, hint: (c.phone ?? "") as string, category: c.category as string })); }
/** What the factory forms need: staff with the work they hold now, working machines and consumables. */
export async function factoryOptions() {
  const [people, open, machines, mats] = await Promise.all([rows("v_people", {}, "full_name"), rows("v_jobs", { status: "active" }, "started_on"), rows("v_assets", { status: "active" }, "name"), itemOptions((i) => i.item_type === "supply" || i.item_type === "raw_material")]);
  return { open, mats, people: options(people, "full_name"), workers: people.map((p) => ({ value: p.id as string, label: p.full_name as string, busy: (open.find((j) => j.worker_id === p.id && j.one_bag)?.bag_ref ?? null) as string | null })), machines: options(machines, (a) => `${a.name} (${a.asset_no})`) };
}
