import type { Metadata } from "next";
import { SaleForm } from "@/components/line-forms";
import { PageHeader } from "@/components/ui";
import { one } from "@/lib/list";
import { customerOptions, productOptions, storeOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "New order" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("sales.manage"), sp = await searchParams, [customers, products, stores] = await Promise.all([customerOptions(), productOptions(), storeOptions()]);
  return <><PageHeader title="New order" back={{ href: "/orders", label: "Orders" }} /><SaleForm kind="order" customers={customers} products={products} stores={stores} today={me.today} canDiscount={can(me, "sales.discount")} canAddCustomer={can(me, "customers.manage")} customerId={one(sp.customer)} /></>;
}
