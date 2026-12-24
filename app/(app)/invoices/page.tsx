import type { Metadata } from "next";
import Link from "next/link";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, money, words } from "@/lib/format";
import { list } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Invoices" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("invoices.view"), sp = await searchParams, r = await list("v_invoices", sp, { search: ["invoice_no", "customer", "order_no"], filters: ["status"], order: "created_at", dateCol: "invoice_date" });
  return <><PageHeader title="Invoices" actions={can(me, "invoices.manage") && <Link href="/invoices/new" className="btn btn-primary">New invoice</Link>} />
    <Card flush><Filters search="Search invoices" dates selects={[{ name: "status", label: "Status", options: ["draft", "sent", "partially_paid", "paid", "overdue", "cancelled"].map((v) => ({ value: v, label: v === "partially_paid" ? "Part paid" : words(v) })) }]} />
      <DataTable rows={r.rows} href={(x) => `/invoices/${x.id}`} empty={<Empty title="No invoices found">Make one here, or from any order.</Empty>} cols={[{ key: "customer", label: "Customer", m: "title" }, { key: "invoice_no", label: "Invoice" }, { key: "invoice_date", label: "Date", cell: (x) => date(x.invoice_date) }, { key: "due_date", label: "Due", cell: (x) => date(x.due_date), m: "hide" }, { key: "status", label: "Status", cell: (x) => <Badge s={x.status} /> }, { key: "balance", label: "Balance", num: true, cell: (x) => money(x.balance) }, { key: "total_amount", label: "Total", num: true, m: "side", cell: (x) => money(x.total_amount) }]} /><Pager {...r} sp={sp} /></Card></>;
}
