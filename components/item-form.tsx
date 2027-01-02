"use client";
import { Plus } from "lucide-react";
import { useState } from "react";
import type { ActionName } from "@/lib/actions";
import { send } from "@/lib/offline";
import { ActionForm, Dialog, type FieldDef, type Values } from "./forms";
import { toast } from "./toast";

type Props = {
  type: string; one: string; fields: FieldDef[]; today: string; item?: { id: string; name: string; unit_cost?: number | null };
  /** price lists this person may set, with today's price */ lists: { id: string; name: string; price?: number | null }[];
  /** set when starting stock may be recorded here */ stores?: { value: string; label: string }[];
};
const num = (v: Values, k: string) => (v[k] === "" || v[k] === undefined ? null : Number(v[k]));

/** Adds or edits a stock item together with its selling prices and starting stock. Prices keep their history and stock goes through the ledger. */
export function ItemButton({ type, one, fields, today, item, lists, stores }: Props) {
  const [open, setOpen] = useState(false), made = type === "finished_good";
  const main = ["name", "unit_id", "reorder_level", "weight_kg"], rest = fields.filter((f) => !main.includes(f.name));
  const all: FieldDef[] = [...main.flatMap((n) => fields.filter((f) => f.name === n)),
    ...lists.map((l, n): FieldDef => ({ name: `price_${l.id}`, label: `${l.name} price`, type: "money", half: true, extra: true, value: l.price, ...(n ? {} : { heading: "Selling price", note: "Price of one unit. You can fill in one now and the rest later." }) })),
    ...(stores?.length ? [
      { name: "open_qty", label: "Quantity you have now", type: "number", half: true, extra: true, heading: made ? "Stock you already have" : "Price and stock you have now", note: made ? "Leave empty if you have none. New stock comes in from production." : "Leave empty if you have none. The price is then set by your first purchase." },
      { name: "open_cost", label: made ? "Cost to make one" : "Price you paid for one", type: "money", half: true, extra: true, hint: made ? "Materials and packaging only. Leave out wages and fuel." : "For 1 kg, 1 piece or 1 pack, as chosen in \u201cCounted in\u201d." },
      ...(stores.length > 1 ? [{ name: "open_store", label: "Store", type: "select", options: stores, value: stores[0].value, required: true, extra: true }] : []),
    ] as FieldDef[] : []),
    ...rest.map((f, n) => (n ? f : { ...f, heading: "More details" }))];
  const check = (v: Values) => {
    const q = num(v, "open_qty") ?? 0, c = num(v, "open_cost");
    if (q > 0 && c === null) return made ? "Enter what it cost to make one, so profit is worked out correctly." : "Enter the price you paid for one, so costs are worked out correctly.";
    if (c !== null && q <= 0) return "Enter the quantity you have now, or clear its price.";
    const low = lists.find((l) => num(v, `price_${l.id}`) === 0 || (l.price && num(v, `price_${l.id}`) === null));
    return low ? `Enter the ${low.name.toLowerCase()} price. It must be more than zero.` : null;
  };
  const after = async (saved: Record<string, unknown>, v: Values) => {
    const id = String(item?.id ?? saved.id), missed: string[] = []; let waiting = false;
    const step = async (what: string, action: ActionName, payload: Record<string, unknown>) => {
      try { const r = await send(action, payload, crypto.randomUUID()); if (!r.ok) missed.push(`${what}: ${r.error}${r.code === "duplicate" ? " It was not changed. To sell below cost, change it under Prices." : ""}`); else if (r.data.status === "pending") waiting = true; } catch { missed.push(`${what}: no internet`); }
    };
    for (const l of lists) { const p = num(v, `price_${l.id}`); if (p !== null && p !== Number(l.price ?? 0)) await step(`${l.name} price`, "price_save", { item_id: id, price_list_id: l.id, method: "manual", price: p, components: item?.unit_cost ? [{ name: "Unit cost", amount: Number(item.unit_cost) }] : [] }); }
    if (num(v, "open_qty")) await step("Stock", "adjustment_create", { item_id: id, kind: "opening", quantity: num(v, "open_qty"), unit_cost: num(v, "open_cost"), warehouse_id: v.open_store || stores![0].value, adjustment_date: today, reason: "Opening stock" });
    if (missed.length) toast(`${item ? "Saved" : "Added"}, but check this. ${missed.join(". ")}`, true); else toast(waiting ? `${item ? "Saved" : "Added"}. The stock is waiting for approval.` : item ? "Saved." : "Added.");
  };
  return <><button type="button" className={`btn ${item ? "btn-plain" : "btn-primary"}`} onClick={() => setOpen(true)}>{!item && <Plus className="size-4" aria-hidden />}{item ? "Edit" : `Add ${one}`}</button>
    <Dialog open={open} onClose={() => setOpen(false)} title={item ? `Edit ${item.name}` : `Add ${one}`}><ActionForm action="master_save" nest fixed={item ? { entity: "items", id: item.id } : { entity: "items", data: { item_type: type } }} fields={all} submit={item ? "Save changes" : `Add ${one}`} to={item ? undefined : "/inventory/items/{id}"} check={check} after={after} onDone={() => setOpen(false)} /></Dialog></>;
}
