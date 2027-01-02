"use client";
import { Plus } from "lucide-react";
import { useState } from "react";
import type { ActionName } from "@/lib/actions";
import { send } from "@/lib/offline";
import { oddPrice } from "@/lib/calc";
import { money, qty } from "@/lib/format";
import { ActionForm, Dialog, type FieldDef, type Values } from "./forms";
import { toast } from "./toast";

type Props = {
  type: string; one: string; fields: FieldDef[]; today: string; item?: { id: string; name: string; unit_cost?: number | null };
  /** price lists this person may set, with today's price */ lists: { id: string; name: string; price?: number | null }[];
  /** set when starting stock may be recorded here */ stores?: { value: string; label: string }[];
  /** the bag unit, and how much one bag of this item holds today */ bag?: { unit?: string; id?: string; size?: number };
};
const num = (v: Values, k: string) => (v[k] === "" || v[k] === undefined ? null : Number(v[k]));

/** The sum behind a number of bags, shown while it is typed. */
export const BagSum = ({ bags, size, price, unit }: { bags: number; size: number; price: number; unit: string }) => <dl className="num grid grid-cols-2 gap-3 rounded-lg bg-mango-100 p-4 text-sm">{([["In all", qty(bags * size, unit)], ["Worth", money(bags * price)], ["One bag", money(price)], [`1 ${unit}`, money(price / size)]] as [string, string][]).map(([l, v]) => <div key={l}><dt className="text-leaf-800">{l}</dt><dd className="font-bold">{v}</dd></div>)}</dl>;

/** Adds or edits a stock item together with its selling prices and starting stock. Prices keep their history and stock goes through the ledger. */
export function ItemButton({ type, one, fields, today, item, lists, stores, bag }: Props) {
  const [open, setOpen] = useState(false), made = type === "finished_good";
  const raw = type === "raw_material" && Boolean(bag?.unit), asked = raw && !bag?.size, inBags = (v: Values) => raw && (asked ? v.bought_in === "bags" : true), loose = asked ? { showIf: { field: "bought_in", in: ["loose"] } } : {}, bagged = asked ? { showIf: { field: "bought_in", in: ["bags"] } } : {};
  const unitOf = (v: Values) => { const o = fields.find((f) => f.name === "unit_id")?.options?.find((x) => x.value === v.unit_id)?.label ?? ""; return /^kilo/i.test(o) ? "kg" : /^lit/i.test(o) ? "L" : o.toLowerCase() || "unit"; };
  const main = ["name", "unit_id", "reorder_level", "weight_kg"], rest = fields.filter((f) => !main.includes(f.name));
  const all: FieldDef[] = [...main.flatMap((n) => fields.filter((f) => f.name === n)),
    ...(asked ? [{ name: "bought_in", label: "How do you buy it?", type: "select", required: !item, extra: true, options: [{ value: "bags", label: "In bags" }, { value: "loose", label: "Loose, or in something else" }] }] as FieldDef[] : []),
    ...(raw ? [{ name: "bag_size", label: "How much is in one bag?", type: "number", required: true, extra: true, value: bag?.size, ...bagged, hint: "In the unit under \u201cCounted in\u201d. For a 50 kg bag, type 50." }] as FieldDef[] : []),
    ...lists.map((l, n): FieldDef => ({ name: `price_${l.id}`, label: `${l.name} price`, type: "money", half: true, extra: true, value: l.price, ...(n ? {} : { heading: "Selling price", note: "Price of one unit. You can fill in one now and the rest later." }) })),
    ...(stores?.length && raw ? [
      { name: "open_bags", label: "How many bags do you have now?", type: "number", half: true, extra: true, heading: "Stock you have now", note: "Leave empty if you have none. The price is then set by your first purchase.", ...bagged },
      { name: "open_bag_price", label: "Price you paid for one bag", type: "money", half: true, extra: true, ...bagged },
    ] as FieldDef[] : []),
    ...(stores?.length && (!raw || asked) ? [
      { name: "open_qty", label: "Quantity you have now", type: "number", half: true, extra: true, ...(raw ? loose : {}), heading: made ? "Stock you already have" : "Price and stock you have now", note: made ? "Leave empty if you have none. New stock comes in from production." : "Leave empty if you have none. The price is then set by your first purchase." },
      { name: "open_cost", label: made ? "Cost to make one" : "Price you paid for one", type: "money", half: true, extra: true, ...(raw ? loose : {}), hint: made ? "Materials and packaging only. Leave out wages and fuel." : "For 1 kg, 1 piece or 1 pack, as chosen in \u201cCounted in\u201d." },
    ] as FieldDef[] : []),
    ...(stores?.length ? [
      ...(stores.length > 1 ? [{ name: "open_store", label: "Store", type: "select", options: stores, value: stores[0].value, required: true, extra: true }] : []),
    ] as FieldDef[] : []),
    ...rest.map((f, n) => (n ? f : { ...f, heading: "More details" }))];
  const check = (v: Values) => {
    const b = inBags(v), q = num(v, b ? "open_bags" : "open_qty") ?? 0, c = num(v, b ? "open_bag_price" : "open_cost");
    if (b && v.unit_id === bag?.unit) return "You chose Bag under \u201cCounted in\u201d. Choose Kilogram there, so the app can share a bag out by weight.";
    if (b && !(num(v, "bag_size")! > 0)) return "Enter how much is in one bag.";
    if (q > 0 && c === null) return b ? "Enter the price you paid for one bag, so costs are worked out correctly." : made ? "Enter what it cost to make one, so profit is worked out correctly." : "Enter the price you paid for one, so costs are worked out correctly.";
    if (c !== null && q <= 0) return "Enter the quantity you have now, or clear its price.";
    const low = lists.find((l) => num(v, `price_${l.id}`) === 0 || (l.price && num(v, `price_${l.id}`) === null));
    return low ? `Enter the ${low.name.toLowerCase()} price. It must be more than zero.` : null;
  };
  const after = async (saved: Record<string, unknown>, v: Values) => {
    const id = String(item?.id ?? saved.id), missed: string[] = []; let waiting = false;
    const step = async (what: string, action: ActionName, payload: Record<string, unknown>) => {
      try { const r = await send(action, payload, crypto.randomUUID()); if (!r.ok) missed.push(`${what}: ${r.error}${r.code === "duplicate" ? " It was not changed. To sell below cost, change it under Prices." : ""}`); else if (r.data.status === "pending") waiting = true; } catch { missed.push(`${what}: no internet`); }
    };
    if (inBags(v) && num(v, "bag_size") !== (bag?.size ?? null)) await step("Bag size", "master_save", { entity: "item_unit_conversions", ...(bag?.id ? { id: bag.id, data: { factor: num(v, "bag_size") } } : { data: { item_id: id, unit_id: bag!.unit, factor: num(v, "bag_size") } }) });
    for (const l of lists) { const p = num(v, `price_${l.id}`); if (p !== null && p !== Number(l.price ?? 0)) await step(`${l.name} price`, "price_save", { item_id: id, price_list_id: l.id, method: "manual", price: p, components: item?.unit_cost ? [{ name: "Unit cost", amount: Number(item.unit_cost) }] : [] }); }
    if (inBags(v) ? num(v, "open_bags") : false) await step("Stock", "adjustment_create", { item_id: id, kind: "opening", unit_id: bag!.unit, quantity: num(v, "open_bags"), unit_cost: num(v, "open_bag_price"), warehouse_id: v.open_store || stores![0].value, adjustment_date: today, reason: "Opening stock" });
    else if (!inBags(v) && num(v, "open_qty")) await step("Stock", "adjustment_create", { item_id: id, kind: "opening", quantity: num(v, "open_qty"), unit_cost: num(v, "open_cost"), warehouse_id: v.open_store || stores![0].value, adjustment_date: today, reason: "Opening stock" });
    if (missed.length) toast(`${item ? "Saved" : "Added"}, but check this. ${missed.join(". ")}`, true); else toast(waiting ? `${item ? "Saved" : "Added"}. The stock is waiting for approval.` : item ? "Saved." : "Added.");
  };
  const sum = (v: Values) => { const size = num(v, "bag_size") ?? 0, n = num(v, "open_bags") ?? 0, p = num(v, "open_bag_price") ?? 0; return inBags(v) && size > 0 && n > 0 ? { size, n, p, each: p / size } : null; };
  const preview = (v: Values) => { const s = sum(v), u = unitOf(v); return s && <BagSum bags={s.n} size={s.size} price={s.p} unit={u} />; };
  const warn = (v: Values) => { const s = sum(v); return s ? oddPrice(s.each, unitOf(v)) : !made && num(v, "open_qty") ? oddPrice(num(v, "open_cost") ?? 0, unitOf(v)) : null; };
  return <><button type="button" className={`btn ${item ? "btn-plain" : "btn-primary"}`} onClick={() => setOpen(true)}>{!item && <Plus className="size-4" aria-hidden />}{item ? "Edit" : `Add ${one}`}</button>
    <Dialog open={open} onClose={() => setOpen(false)} title={item ? `Edit ${item.name}` : `Add ${one}`}><ActionForm action="master_save" nest fixed={item ? { entity: "items", id: item.id } : { entity: "items", data: { item_type: type } }} fields={all} submit={item ? "Save changes" : `Add ${one}`} to={item ? undefined : "/inventory/items/{id}"} check={check} warn={warn} preview={preview} after={after} onDone={() => setOpen(false)} /></Dialog></>;
}
