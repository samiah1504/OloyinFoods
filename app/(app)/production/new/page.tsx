import type { Metadata } from "next";
import { BatchForm } from "@/components/line-forms";
import { PageHeader } from "@/components/ui";
import { rows } from "@/lib/list";
import { itemOptions, storeOptions } from "@/lib/pickers";
import { requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "New batch" };
export default async function Page() {
  const me = await requireMe("production.manage"), [items, stores, people, recipes, lines] = await Promise.all([itemOptions(), storeOptions(), rows("v_people", {}, "full_name"), rows("recipes"), rows("recipe_items", {}, undefined, true, 2000)]);
  const map = Object.fromEntries(recipes.map((r) => [r.product_id, lines.filter((l) => l.recipe_id === r.id).map((l) => ({ item_id: l.item_id, quantity: Number(l.quantity) }))]));
  return <><PageHeader title="New batch" sub="If the product has a recipe, the materials fill in by themselves." back={{ href: "/production", label: "Production" }} /><BatchForm items={items} recipes={map} stores={stores} people={people.filter((p) => p.profile_id).map((p) => ({ value: p.profile_id, label: p.full_name }))} today={me.today} me={me.id} /></>;
}
