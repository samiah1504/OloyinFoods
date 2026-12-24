import type { Metadata } from "next";
import { PurchaseForm } from "@/components/line-forms";
import { PageHeader } from "@/components/ui";
import { pick } from "@/lib/list";
import { itemOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Record purchase" };
export default async function Page() {
  const me = await requireMe("purchases.create"), [suppliers, items, units, assetCats] = await Promise.all([pick("v_suppliers", { is_active: true }), itemOptions(), pick("units", { is_active: true }), pick("asset_categories", { is_active: true })]);
  return <><PageHeader title="Record purchase" back={{ href: "/purchases", label: "Purchases" }} /><PurchaseForm suppliers={suppliers} items={items} units={units} assetCats={assetCats} today={me.today} canAddSupplier={can(me, "suppliers.manage")} /></>;
}
