/**
 * Live previews for forms. The database recalculates everything on save and is
 * always right; tests/unit/calc.test.ts and tests/db/parity.test.ts keep the two in step.
 */
export const round2 = (n: number) => Math.round((n + Number.EPSILON * Math.sign(n) * Math.abs(n)) * 100) / 100;
export const toNum = (v: unknown) => { const n = Number(String(v ?? "").replace(/,/g, "")); return Number.isFinite(n) ? n : 0; };
/** A price for 1 kg or 1 litre that is probably the price of a whole bag, or far from what was paid before. */
export const oddPrice = (each: number, unit: string, last?: number | null): string | null => {
  const say = (n: number) => `₦${n.toLocaleString("en-NG", { maximumFractionDigits: 2 })}`, one = `1 ${unit}`;
  if (!(each > 0)) return null;
  if (last && (each > last * 3 || each < last / 3)) return `This makes ${one} cost ${say(each)}. Your stock has cost about ${say(last)} for ${one} until now. Check the quantity and the price.`;
  return /^(kg|l)$/i.test(unit) && each > 20000 ? `This makes ${one} cost ${say(each)}, which looks too high. Check that you typed the number of bags, the weight of one bag, and the price of one bag only.` : null;
};
export const suggestPrice = (cost: number, method: "markup" | "margin", pct: number) =>
  method === "markup" ? round2(cost * (1 + pct / 100)) : pct >= 100 ? NaN : round2(cost / (1 - pct / 100));
export const markupOf = (cost: number, price: number) => (cost > 0 ? ((price - cost) / cost) * 100 : 0);
export const marginOf = (cost: number, price: number) => (price > 0 ? ((price - cost) / price) * 100 : 0);
export type Line = { quantity: number; unit_price: number; discount?: number };
export const lineTotal = (l: Line) => round2(round2(l.quantity * l.unit_price) - (l.discount ?? 0));
export const orderTotal = (lines: Line[], discount = 0, delivery = 0) => {
  const subtotal = round2(lines.reduce((s, l) => s + lineTotal(l), 0));
  return { subtotal, total: round2(subtotal - discount + delivery) };
};
