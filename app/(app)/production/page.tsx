import type { Metadata } from "next";
import Link from "next/link";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, money, pct } from "@/lib/format";
import { list } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { Row, SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Production" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("production.view", "production.manage"), sp = await searchParams, r = await list("v_batches", sp, { search: ["batch_number", "products", "supervisor"], filters: ["status"], order: "created_at", dateCol: "production_date" });
  return <><PageHeader title="Production" actions={<><Link href="/production/recipes" className="btn btn-plain">Recipes</Link>{can(me, "production.manage") && <Link href="/production/new" className="btn btn-primary">New batch</Link>}</>} />
    <Card flush><Filters search="Search batches" dates selects={[{ name: "status", label: "Status", options: [["draft", "Not started"], ["in_progress", "In progress"], ["submitted", "Waiting for approval"], ["approved", "Completed"], ["cancelled", "Cancelled"], ["reversed", "Reversed"]].map(([value, label]) => ({ value, label })) }]} />
      <DataTable rows={r.rows} href={(x) => `/production/${x.id}`} empty={<Empty title="No batches found">Create a batch to turn raw materials into finished products.</Empty>} cols={[{ key: "products", label: "Product", m: "title" }, { key: "batch_number", label: "Batch" }, { key: "production_date", label: "Date", cell: (x) => date(x.production_date) }, { key: "quantities", label: "Quantity", num: true, m: "side" }, { key: "yield_pct", label: "Yield", num: true, cell: (x) => pct(x.yield_pct) }, { key: "supervisor", label: "Supervisor" }, ...(can(me, "costs.view") ? [{ key: "total_cost", label: "Cost", num: true, cell: (x: Row) => money(x.total_cost) }] : []), { key: "status", label: "Status", cell: (x) => <Badge s={x.status} label={x.status === "draft" ? "Not started" : x.status === "approved" ? "Completed" : undefined} /> }]} /><Pager {...r} sp={sp} /></Card></>;
}
