import type { Metadata } from "next";
import { SaleForm } from "@/components/line-forms";
import { PageHeader } from "@/components/ui";
import { one } from "@/lib/list";
import { customerOptions, productOptions, storeOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "New quotation" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("invoices.manage"), sp = await searchParams, [customers, products, stores] = await Promise.all([customerOptions(), productOptions(), storeOptions()]), until = new Date(+new Date(me.today + "T00:00:00Z") + 14 * 864e5).toISOString().slice(0, 10);
  return <><PageHeader title="New quotation" sub="A quotation does not reserve stock." back={{ href: "/quotations", label: "Quotations" }} /><SaleForm kind="quotation" customers={customers} products={products} stores={stores} today={me.today} dueDate={until} canDiscount={can(me, "sales.discount")} canAddCustomer={can(me, "customers.manage")} customerId={one(sp.customer)} /></>;
}
