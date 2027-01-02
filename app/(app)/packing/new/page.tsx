import type { Metadata } from "next";
import { PackingForm } from "@/components/factory-forms";
import { Empty, PageHeader } from "@/components/ui";
import { one, options, rows } from "@/lib/list";
import { itemOptions, storeOptions } from "@/lib/pickers";
import { requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Pack stock" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("production.manage", "inventory.adjust"), sp = await searchParams;
  const [products, bulk, packs, packaging, people, stores, recipes, parts] = await Promise.all([rows("v_products", { is_active: true }, "name"), rows("v_processed", {}, "production_date", true, 2000), rows("v_packs", {}, "quantity", true, 2000), itemOptions((i) => i.item_type === "packaging" || i.item_type === "supply"), rows("v_people", {}, "full_name"), storeOptions(), rows("recipes", {}, undefined, true, 2000), rows("recipe_items", {}, undefined, true, 5000)]);
  const known = new Set(packaging.map((p) => p.value)), by = Object.fromEntries(recipes.map((r) => [r.product_id, parts.filter((x) => x.recipe_id === r.id && known.has(x.item_id)).map((x) => ({ item_id: x.item_id as string, quantity: Number(x.quantity) }))]));
  return <><PageHeader title="Pack stock" sub="Record what you packed today. Whatever is left stays in bulk for another day." back={{ href: "/packing", label: "Packing" }} />{products.length ? <PackingForm products={products} bulk={bulk} packs={packs} packaging={packaging} recipes={by} people={options(people, "full_name")} stores={stores} today={me.today} me={people.find((p) => p.profile_id === me.id)?.id ?? ""} start={{ kind: one(sp.kind) === "repack" ? "repack" : "pack", product: one(sp.product), bulk: one(sp.batch) }} /> : <div className="card"><Empty title="No products yet">The owner sets them up under Production.</Empty></div>}</>;
}
