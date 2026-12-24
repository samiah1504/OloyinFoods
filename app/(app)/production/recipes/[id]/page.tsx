import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { ItemLinesForm } from "@/components/line-forms";
import { DataTable, PageHeader } from "@/components/ui";
import { qty } from "@/lib/format";
import { row, rows } from "@/lib/list";
import { itemOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Recipe" };
export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireMe("production.view", "production.manage"), { id } = await params, p = await row("v_stock", id); if (!p || p.item_type !== "finished_good") notFound();
  const [r] = await rows("recipes", { product_id: id }), lines = r ? await rows("recipe_items", { recipe_id: r.id }) : [], items = await itemOptions((i) => i.id !== id && i.item_type !== "supply"), name = Object.fromEntries(items.map((i) => [i.value, i]));
  return <><PageHeader title={`Recipe: ${p.name}`} sub={`Quantities needed to make 1 ${p.unit}.`} back={{ href: "/production/recipes", label: "Recipes" }} /><div className="card max-w-2xl p-4 sm:p-5">{can(me, "production.manage", "inventory.manage") ? <ItemLinesForm mode="recipe" productId={id} items={items} notes={r?.notes ?? ""} initial={lines.map((l) => ({ item_id: l.item_id, quantity: String(+l.quantity) }))} /> : <DataTable rows={lines} cols={[{ key: "item_id", label: "Material", cell: (l) => name[l.item_id]?.label }, { key: "quantity", label: "Quantity", num: true, cell: (l) => qty(l.quantity, name[l.item_id]?.unit) }]} />}</div></>;
}
