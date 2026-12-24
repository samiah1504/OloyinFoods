import type { FieldDef } from "@/components/forms";
import type { Option, Row } from "@/lib/types";
export const itemFields = (type: string, cats: Option[], units: Option[], i?: Row): FieldDef[] => [
  { name: "name", label: "Name", required: true, value: i?.name }, { name: "sku", label: "SKU code", half: true, value: i?.sku, hint: i ? undefined : "Leave empty to create one.", required: Boolean(i) }, { name: "category_id", label: "Category", type: "select", options: cats, half: true, value: i?.category_id },
  { name: "unit_id", label: "Counted in", type: "select", options: units, required: true, half: true, value: i?.unit_id, hint: "The unit used for stock. It cannot change once stock is recorded." }, { name: "reorder_level", label: "Warn me when below", type: "number", half: true, value: i?.reorder_level ?? 0, required: true },
  ...(type === "finished_good" || type === "raw_material" ? [{ name: "weight_kg", label: "Weight of one unit (kg)", type: "number" as const, half: true, value: i?.weight_kg, hint: "Needed for packs, bags and tubers, to work out yield." }] : []), ...(type === "finished_good" ? [{ name: "shelf_life_days", label: "Shelf life (days)", type: "number" as const, half: true, value: i?.shelf_life_days }] : []),
  { name: "storage_location", label: "Where it is kept", half: true, value: i?.storage_location }, { name: "description", label: "Description", type: "textarea", value: i?.description }, ...(i ? [{ name: "is_active", label: "Active", type: "check" as const, value: i.is_active, hint: "Turn off to hide it from new records." }] : []),
];
export const adjustFields = (today: string, stores: Option[], cost: boolean, item?: Row, lots: Option[] = [], items?: Option[]): FieldDef[] => [
  ...(items ? [{ name: "item_id", label: "Item", type: "search" as const, options: items, required: true }] : []),
  { name: "kind", label: "What happened?", type: "select", required: true, value: "damage", options: [{ value: "damage", label: "Damaged" }, { value: "expired", label: "Expired" }, { value: "decrease", label: "Missing or used up" }, { value: "increase", label: "Found extra" }, ...(cost ? [{ value: "opening", label: "Opening stock (first time only)" }] : [])] },
  { name: "quantity", label: `Quantity${item ? ` (${item.unit})` : ""}`, type: "number", required: true, half: true }, { name: "warehouse_id", label: "Store", type: "select", options: stores, value: stores[0]?.value, required: true, half: true },
  ...(lots.length ? [{ name: "lot_id", label: "Batch", type: "select" as const, options: lots, placeholder: "Oldest first" }] : []),
  ...(cost ? [{ name: "unit_cost", label: "Cost per unit", type: "money" as const, half: true, showIf: { field: "kind", in: ["opening", "increase"] }, hint: "Leave empty to use the average cost." }, { name: "expiry_date", label: "Expiry date", type: "date" as const, half: true, showIf: { field: "kind", in: ["opening", "increase"] } }] : []),
  { name: "adjustment_date", label: "Date", type: "date", value: today, required: true }, { name: "reason", label: "Explain what happened", type: "textarea", required: true }, { name: "attachments", label: "Attach a photo", type: "files" },
];
