import "server-only";
import { db } from "./supabase/server";
import type { Option, Row } from "./types";

export const PAGE = 25;
type SP = Record<string, string | string[] | undefined>;
export const one = (v: string | string[] | undefined) => (typeof v === "string" ? v : "");

/** Reads one page of a view with search, exact filters and an optional date window from the URL. */
export async function list(view: string, sp: SP, o: { search?: string[]; filters?: string[]; order: string; asc?: boolean; dateCol?: string; where?: Row; size?: number }) {
  const page = Math.max(1, parseInt(one(sp.page)) || 1), size = o.size ?? PAGE;
  let q = (await db()).from(view).select("*", { count: "exact" });
  const term = one(sp.q).replace(/[%,()"\\]/g, " ").trim();
  if (term && o.search) q = q.or(o.search.map((c) => `${c}.ilike."%${term}%"`).join(","));
  for (const f of o.filters ?? []) if (one(sp[f])) q = q.eq(f, one(sp[f]));
  for (const [k, v] of Object.entries(o.where ?? {})) q = v === null ? q.is(k, null) : q.eq(k, v);
  if (o.dateCol && /^\d{4}-\d{2}-\d{2}$/.test(one(sp.from))) q = q.gte(o.dateCol, one(sp.from));
  if (o.dateCol && /^\d{4}-\d{2}-\d{2}$/.test(one(sp.to))) q = q.lte(o.dateCol, one(sp.to));
  const { data, error, count } = await q.order(o.order, { ascending: o.asc ?? false }).range((page - 1) * size, page * size - 1);
  if (error) { if (error.code === "PGRST103") return { rows: [] as Row[], count: 0, page, size }; throw new Error(error.message); }
  return { rows: data as Row[], count: count ?? 0, page, size };
}

export async function rows(view: string, where: Row = {}, order?: string, asc = true, limit = 500): Promise<Row[]> {
  const supabase = await db(), out: Row[] = [];
  for (let at = 0; at < limit; at += 1000) { // the API returns at most 1,000 rows a time
    let q = supabase.from(view).select("*");
    for (const [k, v] of Object.entries(where)) q = v === null ? q.is(k, null) : Array.isArray(v) ? q.in(k, v) : q.eq(k, v);
    if (order) q = q.order(order, { ascending: asc });
    if (limit > 1000) q = q.order("id");
    const { data, error } = await q.range(at, Math.min(at + 1000, limit) - 1);
    if (error) throw new Error(error.message);
    out.push(...(data as Row[]));
    if (data.length < 1000) break;
  }
  return out;
}
export async function row(view: string, id: string): Promise<Row | null> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  return (await rows(view, { id }, undefined, true, 1))[0] ?? null;
}
export const options = (r: Row[], label: string | ((x: Row) => string) = "name", value = "id"): Option[] => r.map((x) => ({ value: x[value], label: typeof label === "string" ? x[label] : label(x) }));
/** Dropdown choices for a table, active records only. */
export async function pick(view: string, where: Row = {}, label: string | ((x: Row) => string) = "name") { return options(await rows(view, where, typeof label === "string" ? label : undefined), label); }
export const METHODS: Option[] = ["Transfer", "Cash", "POS", "Mobile money", "Cheque"].map((v) => ({ value: v, label: v }));
