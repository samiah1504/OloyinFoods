import { ProductForm } from "@/components/factory-forms";
import { options, pick, rows } from "@/lib/list";
import type { Row } from "@/lib/types";
export async function ProductEditor({ product }: { product?: Row }) {
  const [types, stock, cats, units] = await Promise.all([rows("process_types", { is_active: true }, "sort"), rows("v_stock", { item_type: ["raw_material", "processed"], is_active: true }, "name", true, 2000), pick("item_categories", { item_type: "finished_good", is_active: true }), rows("units", { is_active: true }, "name")]);
  const by = (t: string) => stock.filter((s) => s.item_type === t).map((s) => ({ value: s.id as string, label: s.name as string, hint: s.unit as string }));
  return <ProductForm product={product} types={types} raws={by("raw_material")} processed={by("processed")} cats={cats} units={options(units.sort((a, b) => (a.code === "kg" ? -1 : b.code === "kg" ? 1 : 0)))} />;
}
