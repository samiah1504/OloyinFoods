import type { Metadata } from "next";
import { Filters } from "@/components/filters";
import { ActionButton } from "@/components/forms";
import { customerFields } from "@/lib/customer-fields";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, money, words } from "@/lib/format";
import { list } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Customers" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("customers.view"), sp = await searchParams, r = await list("v_customers", sp, { search: ["full_name", "phone", "whatsapp", "email", "customer_no"], filters: ["category", "state"], order: "full_name", asc: true });
  return <><PageHeader title="Customers" actions={can(me, "customers.manage") && <ActionButton button="Add customer" icon="plus" variant="btn-primary" action="master_save" nest fixed={{ entity: "customers" }} fields={customerFields()} submit="Add customer" success="Customer added." to="/customers/{id}" />} />
    <Card flush><Filters search="Search by name, phone or email" selects={[{ name: "category", label: "Type", options: ["retail", "wholesale", "distributor", "international", "regular", "new"].map((v) => ({ value: v, label: words(v) })) }]} /><DataTable rows={r.rows} href={(x) => `/customers/${x.id}`} empty={<Empty title="No customers found" />} cols={[{ key: "full_name", label: "Name" }, { key: "phone", label: "Phone" }, { key: "category", label: "Type", cell: (x) => <Badge s="kind" label={words(x.category)} /> }, { key: "state", label: "Location", cell: (x) => [x.state, x.country === "Nigeria" ? null : x.country].filter(Boolean).join(", ") || "–" }, { key: "last_purchase", label: "Last order", m: "hide", cell: (x) => date(x.last_purchase) }, { key: "outstanding", label: "Owes", num: true, cell: (x) => money(x.outstanding) }, { key: "total_purchases", label: "Bought", num: true, m: "side", cell: (x) => money(x.total_purchases) }]} /><Pager {...r} sp={sp} /></Card></>;
}
