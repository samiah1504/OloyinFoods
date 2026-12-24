import type { Metadata } from "next";
import { Badge, Card, DataTable, Empty, PageHeader } from "@/components/ui";
import { rows } from "@/lib/list";
import { requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Recipes" };
export default async function Page() {
  await requireMe("production.view", "production.manage"); const [products, recipes, lines] = await Promise.all([rows("v_stock", { item_type: "finished_good", is_active: true }, "name"), rows("recipes"), rows("recipe_items", {}, undefined, true, 2000)]), by = Object.fromEntries(recipes.map((r) => [r.product_id, lines.filter((l) => l.recipe_id === r.id).length]));
  return <><PageHeader title="Recipes" sub="What goes into one unit of each product. New batches fill in from here." back={{ href: "/production", label: "Production" }} /><Card flush><DataTable rows={products} href={(p) => `/production/recipes/${p.id}`} empty={<Empty title="No products yet">Add finished products first.</Empty>} cols={[{ key: "name", label: "Product" }, { key: "unit", label: "Made in" }, { key: "n", label: "Recipe", m: "side", cell: (p) => by[p.id] ? `${by[p.id]} materials` : <Badge s="none2" label="Not set" /> }]} /></Card></>;
}
