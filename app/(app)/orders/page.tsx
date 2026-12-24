import type { Metadata } from "next";
import Link from "next/link";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, money, words } from "@/lib/format";
import { list } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { Row, SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Orders" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("sales.view", "sales.dispatch"), sp = await searchParams, r = await list("v_orders", sp, { search: ["order_no", "customer", "customer_phone"], filters: ["status", "payment_status", "channel"], order: "created_at", dateCol: "order_date" }), see = can(me, "sales.view");
  return <><PageHeader title="Orders" actions={can(me, "sales.manage") && <Link href="/orders/new" className="btn btn-primary">New order</Link>} />
    <Card flush><Filters search="Search orders or customers" dates selects={[{ name: "status", label: "Stage", options: ["new", "confirmed", "processing", "ready", "partially_dispatched", "dispatched", "delivered", "cancelled"].map((v) => ({ value: v, label: v === "partially_dispatched" ? "Part dispatched" : words(v) })) }, ...(see ? [{ name: "payment_status", label: "Payment", options: [{ value: "unpaid", label: "Unpaid" }, { value: "part_paid", label: "Part paid" }, { value: "paid", label: "Paid" }] }, { name: "channel", label: "Type", options: ["retail", "wholesale", "distributor", "international"].map((v) => ({ value: v, label: words(v) })) }] : [])]} />
      <DataTable rows={r.rows} href={(x) => `/orders/${x.id}`} empty={<Empty title="No orders found">Create an order, or make an invoice and the order is created for you.</Empty>} cols={[{ key: "customer", label: "Customer", m: "title" }, { key: "order_no", label: "Order" }, { key: "order_date", label: "Date", cell: (x) => date(x.order_date) }, { key: "channel", label: "Type", cell: (x) => words(x.channel), m: "hide" }, { key: "status", label: "Stage", cell: (x) => <Badge s={x.status} /> }, ...(see ? [{ key: "payment_status", label: "Payment", cell: (x: Row) => <Badge s={x.payment_status} /> }, { key: "total_amount", label: "Total", num: true, m: "side" as const, cell: (x: Row) => money(x.total_amount) }] : [])]} /><Pager {...r} sp={sp} /></Card></>;
}
