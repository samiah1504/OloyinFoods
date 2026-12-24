/**
 * Live previews for forms. The database recalculates everything on save and is
 * always right; tests/unit/calc.test.ts and tests/db/parity.test.ts keep the two in step.
 */
export const round2 = (n: number) => Math.round((n + Number.EPSILON * Math.sign(n) * Math.abs(n)) * 100) / 100;
export const toNum = (v: unknown) => { const n = Number(String(v ?? "").replace(/,/g, "")); return Number.isFinite(n) ? n : 0; };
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
