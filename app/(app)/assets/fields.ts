import type { FieldDef } from "@/components/forms";
import type { Option, Row } from "@/lib/types";
export const CONDITIONS: Option[] = ["New", "Good", "Fair", "Poor", "Faulty"].map((l) => ({ value: l.toLowerCase(), label: l }));
type O = { cats: Option[]; suppliers: Option[]; stores: Option[]; staff: Option[]; cash: Option[]; today: string };
export const assetFields = (o: O, a?: Row): FieldDef[] => [
  { name: "name", label: "Name", required: true, value: a?.name }, { name: "category_id", label: "Category", type: "select", options: o.cats, half: true, value: a?.category_id }, { name: "serial_number", label: "Serial number", half: true, value: a?.serial_number },
  ...(a ? [] : [
    { name: "funded_by", label: "How did you get it?", type: "select" as const, required: true, value: "opening", options: [{ value: "opening", label: "We already owned it" }, { value: "cash", label: "Buying it now" }], hint: "Equipment is recorded as an asset, not as an expense." },
    { name: "account_id", label: "Paid from", type: "select" as const, options: o.cash, required: true, showIf: { field: "funded_by", in: ["cash"] } },
    { name: "purchase_price", label: "Purchase price", type: "money" as const, required: true, half: true }, { name: "purchase_date", label: "Purchase date", type: "date" as const, value: o.today, required: true, half: true },
    { name: "opening_depreciation", label: "Value already lost to wear", type: "money" as const, half: true, showIf: { field: "funded_by", in: ["opening"] }, hint: "Leave empty if you are not sure." },
    { name: "supplier_id", label: "Supplier", type: "select" as const, options: o.suppliers, half: true }, { name: "warehouse_id", label: "Kept at", type: "select" as const, options: o.stores, value: o.stores[0]?.value, half: true }, { name: "assigned_staff_id", label: "Assigned to", type: "select" as const, options: o.staff, half: true },
  ]),
  { name: "location", label: "Exact place", half: true, value: a?.location }, { name: "condition", label: "Condition", type: "select", options: CONDITIONS, value: a?.condition ?? "good", required: true, half: true },
  { name: "useful_life_months", label: "Useful life (months)", type: "number", half: true, value: a?.useful_life_months, hint: a ? undefined : "Leave empty to use the category's." }, { name: "salvage_value", label: "Value at the end of its life", type: "money", half: true, value: a?.salvage_value },
  { name: "maintenance_interval_days", label: "Service every (days)", type: "number", half: true, value: a?.maintenance_interval_days }, { name: "next_maintenance", label: "Next service", type: "date", half: true, value: a?.next_maintenance },
  { name: "warranty_expiry", label: "Warranty ends", type: "date", half: true, value: a?.warranty_expiry }, { name: "warranty_details", label: "Warranty details", half: true, value: a?.warranty_details }, { name: "notes", label: "Notes", type: "textarea", value: a?.notes },
  ...(a ? [] : [{ name: "attachments", label: "Attach photo or receipt", type: "files" as const }]),
];
