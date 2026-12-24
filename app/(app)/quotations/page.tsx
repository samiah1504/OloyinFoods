import type { Metadata } from "next";
import Link from "next/link";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, money, words } from "@/lib/format";
import { list } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Quotations" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("invoices.view"), sp = await searchParams, r = await list("v_quotations", sp, { search: ["quotation_no", "customer"], filters: ["status"], order: "created_at", dateCol: "quote_date" });
  return <><PageHeader title="Quotations" sub="Give a customer a price first, then turn it into an order or invoice." actions={can(me, "invoices.manage") && <Link href="/quotations/new" className="btn btn-primary">New quotation</Link>} /><Card flush><Filters search="Search quotations" dates selects={[{ name: "status", label: "Status", options: ["draft", "sent", "accepted", "rejected", "expired", "converted"].map((v) => ({ value: v, label: words(v) })) }]} /><DataTable rows={r.rows} href={(x) => `/quotations/${x.id}`} empty={<Empty title="No quotations found" />} cols={[{ key: "customer", label: "Customer", m: "title" }, { key: "quotation_no", label: "Quotation" }, { key: "quote_date", label: "Date", cell: (x) => date(x.quote_date) }, { key: "valid_until", label: "Valid until", cell: (x) => date(x.valid_until) }, { key: "status", label: "Status", cell: (x) => <Badge s={x.status} /> }, { key: "total_amount", label: "Total", num: true, m: "side", cell: (x) => money(x.total_amount) }]} /><Pager {...r} sp={sp} /></Card></>;
}
