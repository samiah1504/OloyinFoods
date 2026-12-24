import "server-only";
import { options, pick, rows } from "@/lib/list";
import { storeOptions } from "@/lib/pickers";
export async function assetOptions(today: string) {
  const [cats, suppliers, stores, people, cash] = await Promise.all([pick("asset_categories", { is_active: true }), pick("v_suppliers", { is_active: true }), storeOptions(), rows("v_people", {}, "full_name"), rows("v_cash_accounts", {}, "code")]);
  return { cats, suppliers, stores, staff: options(people, "full_name"), cash: options(cash), today };
}
