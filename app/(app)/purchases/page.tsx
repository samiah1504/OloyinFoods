import type { Metadata } from "next";
import Link from "next/link";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, money, words } from "@/lib/format";
import { list } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Purchases" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("purchases.view", "purchases.create", "purchases.receive", "purchases.pay"), sp = await searchParams, cost = can(me, "purchases.view", "purchases.pay");
  const r = await list("v_purchases", sp, { search: ["purchase_no", "supplier", "items", "supplier_invoice_no"], filters: ["status", ...(cost ? ["payment_status"] : [])], order: "created_at", dateCol: "purchase_date" });
  return <><PageHeader title="Purchases" sub="Raw materials, packaging, equipment and supplies you buy." actions={can(me, "purchases.create") && <Link href="/purchases/new" className="btn btn-primary">Record purchase</Link>} />
    <Card flush><Filters search="Search purchases" dates selects={[{ name: "status", label: "Status", options: ["pending", "approved", "partially_received", "received", "closed", "rejected", "cancelled"].map((v) => ({ value: v, label: words(v) })) }, ...(cost ? [{ name: "payment_status", label: "Payment", options: [{ value: "unpaid", label: "Unpaid" }, { value: "part_paid", label: "Part paid" }, { value: "paid", label: "Paid" }] }] : [])]} />
      <DataTable rows={r.rows} href={(x) => `/purchases/${x.id}`} empty={<Empty title="No purchases found">Record what you buy and it will flow into stock and supplier balances.</Empty>} cols={[{ key: "supplier", label: "Supplier", m: "title" }, { key: "purchase_no", label: "Number" }, { key: "items", label: "Items", cell: (x) => <span className="line-clamp-1">{x.items}</span> }, { key: "purchase_date", label: "Date", cell: (x) => date(x.purchase_date) }, { key: "status", label: "Status", cell: (x) => <Badge s={x.status} /> }, ...(cost ? [{ key: "payment_status", label: "Payment", cell: (x: Record<string, string>) => <Badge s={x.payment_status} /> }, { key: "total_amount", label: "Total", num: true, m: "side" as const, cell: (x: Record<string, string>) => money(x.total_amount) }] : [])]} /><Pager {...r} sp={sp} /></Card></>;
}
