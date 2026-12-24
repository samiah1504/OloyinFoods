import type { Metadata } from "next";
import { SaleForm } from "@/components/line-forms";
import { PageHeader } from "@/components/ui";
import { one, rows } from "@/lib/list";
import { customerOptions, productOptions, storeOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "New invoice" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("invoices.manage"), sp = await searchParams, [customers, products, stores, [biz]] = await Promise.all([customerOptions(), productOptions(), storeOptions(), rows("businesses", {}, undefined, true, 1)]), due = new Date(+new Date(me.today + "T00:00:00Z") + (biz?.invoice_terms_days ?? 7) * 864e5).toISOString().slice(0, 10);
  return <><PageHeader title="New invoice" sub="This also creates the order and reserves the stock." back={{ href: "/invoices", label: "Invoices" }} /><SaleForm kind="invoice" customers={customers} products={products} stores={stores} today={me.today} dueDate={due} canDiscount={can(me, "sales.discount")} canAddCustomer={can(me, "customers.manage")} customerId={one(sp.customer)} /></>;
}
