import type { FieldDef } from "@/components/forms";
import type { Row } from "@/lib/types";
/** One set of customer fields for the customer pages and the quick-add in sales forms. */
export const customerFields = (c?: Row): FieldDef[] => {
  const f: FieldDef[] = [
    { name: "full_name", label: "Full name", required: true }, { name: "phone", label: "Phone", type: "tel", half: true }, { name: "whatsapp", label: "WhatsApp", type: "tel", half: true }, { name: "email", label: "Email", type: "email", half: true },
    { name: "category", label: "Customer type", type: "select", required: true, half: true, value: "retail", options: ["Retail", "Wholesale", "Distributor", "International", "Regular", "New"].map((l) => ({ value: l.toLowerCase(), label: l })) },
    { name: "address", label: "Delivery address" }, { name: "state", label: "State", half: true }, { name: "country", label: "Country", half: true, value: "Nigeria", required: true }, { name: "notes", label: "Notes", type: "textarea" },
  ];
  return c ? [...f.map((x) => ({ ...x, value: c[x.name] })), { name: "is_active", label: "Active", type: "check", value: c.is_active, hint: "Turn off to hide them from new orders." }] : f;
};
