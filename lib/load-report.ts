import "server-only";
import { previousRange, range } from "./format";
import { buildReport } from "./reports";
import { db } from "./supabase/server";
import type { Me, Row } from "./types";

/** Loads a report for the period in the URL. `raw` is kept for charts. */
export async function loadReport(type: string, sp: Record<string, string | string[] | undefined>, me: Me) {
  const r = range(sp, me.today), compare = !["months", "balance", "inventory", "processed"].includes(type) && sp.compare !== "0", prev = previousRange(r.from, r.to), supabase = await db();
  const call = async (f: string, t: string) => { const { data, error } = await supabase.rpc("get_report", { p_type: type, p_from: f, p_to: t }); if (error) throw new Error(error.message); return data as Row; };
  const [raw, before] = await Promise.all([call(r.from, r.to), compare ? call(prev.from, prev.to) : null]);
  return { range: r, prev, raw, report: buildReport(type, raw, before) };
}
