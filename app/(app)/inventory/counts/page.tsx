import type { Metadata } from "next";
import { ActionButton } from "@/components/forms";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, ITEM_TYPE } from "@/lib/format";
import { list } from "@/lib/list";
import { storeOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Stock counts" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("inventory.adjust", "inventory.approve"), sp = await searchParams, [r, stores] = await Promise.all([list("stock_counts", sp, { order: "created_at" }), storeOptions()]), store = Object.fromEntries(stores.map((s) => [s.value, s.label]));
  return <><PageHeader title="Stock counts" sub="Count what is on the shelf and correct the system with approval." actions={can(me, "inventory.adjust") && <ActionButton button="Start a count" icon="plus" variant="btn-primary" action="count_start" to="/inventory/counts/{id}" submit="Start counting" success="Count started." fields={[{ name: "warehouse_id", label: "Store", type: "select", options: stores, value: stores[0]?.value, required: true, half: true }, { name: "item_type", label: "Count", type: "select", options: Object.entries(ITEM_TYPE).map(([value, label]) => ({ value, label })), placeholder: "Everything", half: true }, { name: "note", label: "Note" }]} />} />
    <Card flush><DataTable rows={r.rows} href={(x) => `/inventory/counts/${x.id}`} empty={<Empty title="No counts yet">Count your stores regularly to catch losses early.</Empty>} cols={[{ key: "count_no", label: "Count" }, { key: "warehouse_id", label: "Store", cell: (x) => store[x.warehouse_id] }, { key: "item_type", label: "Items", cell: (x) => ITEM_TYPE[x.item_type] ?? "Everything" }, { key: "count_date", label: "Date", cell: (x) => date(x.count_date) }, { key: "status", label: "Status", m: "side", cell: (x) => <Badge s={x.status} label={x.status === "counting" ? "Counting" : undefined} /> }]} /><Pager {...r} sp={sp} /></Card></>;
}
