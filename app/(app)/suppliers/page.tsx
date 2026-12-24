import type { Metadata } from "next";
import { Filters } from "@/components/filters";
import { ActionButton, type FieldDef } from "@/components/forms";
import { Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, money } from "@/lib/format";
import { list } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
import { supplierFields } from "./fields";
export const metadata: Metadata = { title: "Suppliers" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("suppliers.view", "suppliers.manage"), sp = await searchParams, r = await list("v_suppliers", sp, { search: ["name", "phone", "items_supplied", "contact_person"], order: "name", asc: true }), cost = can(me, "purchases.view", "purchases.pay");
  return <><PageHeader title="Suppliers" actions={can(me, "suppliers.manage") && <ActionButton button="Add supplier" icon="plus" variant="btn-primary" action="master_save" nest fixed={{ entity: "suppliers" }} fields={supplierFields() as FieldDef[]} submit="Add supplier" success="Supplier added." to="/suppliers/{id}" />} />
    <Card flush><Filters search="Search suppliers" /><DataTable rows={r.rows} href={(x) => `/suppliers/${x.id}`} empty={<Empty title="No suppliers yet">Add the farmers, markets and vendors you buy from.</Empty>} cols={[{ key: "name", label: "Name" }, { key: "phone", label: "Phone" }, { key: "items_supplied", label: "Supplies" }, { key: "last_purchase", label: "Last purchase", cell: (x) => date(x.last_purchase) }, ...(cost ? [{ key: "total_purchases", label: "Bought", num: true, cell: (x: Record<string, string>) => money(x.total_purchases) }, { key: "outstanding", label: "You owe", num: true, m: "side" as const, cell: (x: Record<string, string>) => money(x.outstanding) }] : [])]} /><Pager {...r} sp={sp} /></Card></>;
}
