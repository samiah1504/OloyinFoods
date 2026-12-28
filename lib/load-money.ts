import "server-only";
import { bridge, type Bridge } from "./money";
import { can } from "./session";
import { db } from "./supabase/server";
import type { Me, Row } from "./types";

/** Null for people who may not see both the financial reports and the accounts. */
export async function loadBridge(me: Me, from: string, to: string): Promise<Bridge | null> {
  if (!can(me, "reports.financial") || !can(me, "finance.view")) return null;
  const supabase = await db(), eve = new Date(Date.parse(from + "T00:00:00Z") - 86_400_000).toISOString().slice(0, 10), get = (p_type: string, p_from: string, p_to: string) => supabase.rpc("get_report", { p_type, p_from, p_to });
  const [pnl, start, end, cash, owned] = await Promise.all([get("pnl", from, to), get("balance", eve, eve), get("balance", to, to), get("cashflow", from, to), supabase.from("v_ledger").select("entries").eq("txn_type", "asset_opening").gte("txn_date", from).lte("txn_date", to).limit(1000)]);
  const failed = [pnl, start, end, cash, owned].find((x) => x.error); if (failed?.error) throw new Error(failed.error.message);
  const ownedAssets = ((owned.data ?? []) as Row[]).flatMap((t) => t.entries as Row[]).filter((e) => e.account === "Owner's capital").reduce((s, e) => s + Number(e.credit) - Number(e.debit), 0);
  return bridge({ pnl: pnl.data, start: start.data, end: end.data, cash: cash.data, ownedAssets });
}
