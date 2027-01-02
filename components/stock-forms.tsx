"use client";
import { useState } from "react";
import { oddPrice, toNum } from "@/lib/calc";
import { money, qty } from "@/lib/format";
import { ActionForm, Dialog, type FieldDef, type Values } from "./forms";
import { BagSum } from "./item-form";

type Item = { id: string; name: string; unit: string; unit_id: string; last?: number | null }; type Bag = { unit?: string; size?: number };
const unitField = (item: Item, bag: Bag): FieldDef[] => bag.unit && bag.size ? [{ name: "unit_id", label: "Counted in", type: "select", required: true, value: bag.unit, options: [{ value: bag.unit, label: `Bags of ${qty(bag.size, item.unit)}` }, { value: item.unit_id, label: item.unit }] }] : [];
const sizeOf = (v: Values, bag: Bag) => (bag.size && v.unit_id === bag.unit ? bag.size : 1);
const Sum = ({ v, item, bag }: { v: Values; item: Item; bag: Bag }) => { const n = toNum(v.quantity), size = sizeOf(v, bag), p = toNum(v.unit_cost); return n <= 0 || (size === 1 && !p) ? null : size > 1 && p ? <BagSum bags={n} size={size} price={p} unit={item.unit} /> : <p className="num rounded-lg bg-mango-100 px-4 py-3 text-sm font-medium">{qty(n * size, item.unit)}{p ? `, worth ${money(n * p)}` : " in all"}</p>; };

/** Damage, missing, found or opening stock for one item, by the bag where it has a bag size. */
export function StockChangeButton({ item, bag, fields }: { item: Item; bag: Bag; fields: FieldDef[] }) {
  const [open, setOpen] = useState(false), brings = (v: Values) => ["opening", "increase"].includes(String(v.kind));
  return <><button type="button" className="btn btn-primary" onClick={() => setOpen(true)}>Record a stock change</button><Dialog open={open} onClose={() => setOpen(false)} title="Record a stock change">
    <ActionForm action="adjustment_create" label={`Stock change: ${item.name}`} fixed={{ item_id: item.id }} fields={fields.flatMap((f) => f.name === "quantity" ? [...unitField(item, bag), bag.size ? { ...f, label: "Quantity" } : f] : f.name === "unit_cost" ? [{ ...f, label: "Price of one", hint: `For 1 ${bag.size ? "bag" : item.unit}${bag.size ? ` or 1 ${item.unit}, as chosen above` : ""}. Leave empty to use the average cost.` }] : [f])}
      preview={(v) => <Sum v={brings(v) ? v : { ...v, unit_cost: "" }} item={item} bag={bag} />} warn={(v) => (brings(v) && toNum(v.unit_cost) ? oddPrice(toNum(v.unit_cost) / sizeOf(v, bag), item.unit, item.last) : null)} submit="Submit" success="Stock change submitted." onDone={() => setOpen(false)} /></Dialog></>;
}
/** Replaces a wrong opening entry. The old one stays in the history. */
export function CorrectOpeningButton({ item, bag, entry, many }: { item: Item; bag: Bag; entry: { id: string; no: string; quantity: number; value: number; store: string }; many?: boolean }) {
  const [open, setOpen] = useState(false);
  return <><button type="button" className="btn btn-plain" onClick={() => setOpen(true)}>Correct opening stock{many ? ` (${entry.no})` : ""}</button><Dialog open={open} onClose={() => setOpen(false)} title="Correct opening stock" sub={`Now: ${qty(entry.quantity, item.unit)} in ${entry.store}, worth ${money(entry.value)}. Type what it should have been.`}>
    <ActionForm action="opening_correct" fixed={{ id: entry.id }} fields={[...unitField(item, bag), { name: "quantity", label: bag.size ? "Quantity" : `Quantity (${item.unit})`, type: "number", required: true, half: true }, { name: "unit_cost", label: bag.size ? "Price of one" : `Price of 1 ${item.unit}`, type: "money", required: true, half: true }, { name: "reason", label: "What was wrong?", type: "textarea", required: true, placeholder: "For example: typed 10 kg instead of 10 bags" }]}
      preview={(v) => <><Sum v={v} item={item} bag={bag} />{!bag.size && <p className="text-sm text-ink-2">To type it in bags, first open Edit and say how much is in one bag.</p>}</>} warn={(v) => oddPrice(toNum(v.unit_cost) / sizeOf(v, bag), item.unit)} submit="Correct it" success="Opening stock corrected." onDone={() => setOpen(false)} /></Dialog></>;
}
