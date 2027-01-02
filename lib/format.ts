const n2 = new Intl.NumberFormat("en-NG", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const n0 = new Intl.NumberFormat("en-NG", { maximumFractionDigits: 0 });
const q4 = new Intl.NumberFormat("en-NG", { maximumFractionDigits: 4 });
type N = number | string | null | undefined;

export const money = (v: N) => (v === null || v === undefined ? "–" : `${Number(v) < 0 ? "-" : ""}₦${n2.format(Math.abs(Number(v)))}`);
/** Whole naira for headline figures. */
export const money0 = (v: N) => (v === null || v === undefined ? "–" : `${Number(v) < 0 ? "-" : ""}₦${n0.format(Math.abs(Number(v)))}`);
export const moneyShort = (v: number) => {
  const a = Math.abs(v), s = v < 0 ? "-" : "";
  if (a >= 1e9) return `${s}₦${+(a / 1e9).toFixed(1)}bn`;
  if (a >= 1e6) return `${s}₦${+(a / 1e6).toFixed(1)}m`;
  if (a >= 1e3) return `${s}₦${+(a / 1e3).toFixed(0)}k`;
  return `${s}₦${Math.round(a)}`;
};
export const qty = (v: N, unit?: string | null) => (v === null || v === undefined ? "–" : q4.format(Number(v)) + (unit ? ` ${unit}` : ""));
/** Stock bought by the bag, said both ways: "10 bags (500 kg)". Without a bag size it is the plain quantity. */
export const bags = (v: N, size?: number | null, unit?: string | null) => {
  const q = Number(v ?? 0); if (v === null || v === undefined || !size || q < size) return qty(v, unit);
  const whole = Math.floor(q / size + 1e-6), rest = Math.max(0, Math.round((q - whole * size) * 1e4) / 1e4);
  return `${qty(whole)} ${whole === 1 ? "bag" : "bags"}${rest ? ` and ${qty(rest, unit)}` : ""} (${qty(q, unit)})`;
};
export const pct = (v: N) => (v === null || v === undefined ? "–" : `${+Number(v).toFixed(1)}%`);
export const date = (v: string | null | undefined) => (v ? new Date(v.length === 10 ? v + "T12:00:00Z" : v).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric", timeZone: "Africa/Lagos" }) : "–");
export const dateTime = (v: string | null | undefined) => (v ? new Date(v).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit", timeZone: "Africa/Lagos" }) : "–");
export const month = (v: string) => new Date(v.slice(0, 7) + "-15T12:00:00Z").toLocaleDateString("en-GB", { month: "long", year: "numeric" });
export const words = (v: string | null | undefined) => (v ? (v.charAt(0).toUpperCase() + v.slice(1)).replace(/_/g, " ") : "–");

export const MOVEMENT: Record<string, string> = {
  opening: "Opening stock", purchase_receipt: "Delivery received", receipt_reversal: "Delivery reversed", production_issue: "Used in production", production_return: "Returned from production",
  production_output: "Produced", production_reversal: "Production reversed", sale_dispatch: "Sold", sale_return: "Customer return", transfer_out: "Moved out", transfer_in: "Moved in",
  adjustment_in: "Added", adjustment_out: "Removed", damage: "Damaged", expiry: "Expired", count_in: "Count correction (up)", count_out: "Count correction (down)", packing_issue: "Used in packing", packing_output: "Packed", packing_reversal: "Packing reversed", cost_adjustment: "Cost updated", write_down: "Value written down",
};
export const ITEM_TYPE: Record<string, string> = { raw_material: "Raw material", packaging: "Packaging", finished_good: "Finished product", supply: "Supply", processed: "Processed stock" };
export const TREATMENT: Record<string, string> = { operating: "Operating expense", production: "Already counted in a batch", purchase: "Pays for a purchase" };

/** Date ranges used by the dashboard and reports. */
export function range(sp: Record<string, string | string[] | undefined>, today: string, fallback = "month") {
  const key = typeof sp.range === "string" ? sp.range : typeof sp.month === "string" ? "pick" : fallback;
  const d = new Date(today + "T00:00:00Z"), iso = (x: Date) => x.toISOString().slice(0, 10);
  const y = d.getUTCFullYear(), m = d.getUTCMonth(), utc = (a: number, b: number, c: number) => new Date(Date.UTC(a, b, c));
  const valid = (v: unknown): v is string => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v) && !isNaN(Date.parse(v));
  if (key === "today") return { key, from: today, to: today, label: "today" };
  if (key === "week") { const w = new Date(d); w.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7)); return { key, from: iso(w), to: today, label: "this week" }; }
  if (key === "last_month") return { key, from: iso(utc(y, m - 1, 1)), to: iso(utc(y, m, 0)), label: "last month" };
  if (key === "year") return { key, from: `${y}-01-01`, to: today, label: "this year" };
  if (key === "pick" && typeof sp.month === "string" && /^\d{4}-\d{2}$/.test(sp.month)) { const [a, b] = sp.month.split("-").map(Number); return { key: "custom", from: iso(utc(a, b - 1, 1)), to: iso(utc(a, b, 0)), label: month(sp.month) }; }
  if (key === "custom" && valid(sp.from) && valid(sp.to) && sp.from <= sp.to) return { key, from: sp.from, to: sp.to, label: `${date(sp.from)} to ${date(sp.to)}` };
  return { key: "month", from: iso(utc(y, m, 1)), to: today, label: "this month" };
}
/** The equally long period just before this one (or the previous month for whole months). */
export function previousRange(from: string, to: string) {
  const a = new Date(from + "T00:00:00Z"), b = new Date(to + "T00:00:00Z"), iso = (x: Date) => x.toISOString().slice(0, 10);
  if (a.getUTCDate() === 1 && a.getUTCMonth() === b.getUTCMonth() && a.getUTCFullYear() === b.getUTCFullYear()) return { from: iso(new Date(Date.UTC(a.getUTCFullYear(), a.getUTCMonth() - 1, 1))), to: iso(new Date(Date.UTC(a.getUTCFullYear(), a.getUTCMonth(), 0))) };
  const days = Math.round((+b - +a) / 864e5) + 1;
  return { from: iso(new Date(+a - days * 864e5)), to: iso(new Date(+a - 864e5)) };
}
