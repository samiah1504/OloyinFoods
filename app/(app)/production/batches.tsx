import Link from "next/link";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, Pager } from "@/components/ui";
import { date, money, pct } from "@/lib/format";
import { list } from "@/lib/list";
import { can } from "@/lib/session";
import type { Me, Row } from "@/lib/types";
/** The simple batch record: several materials in, finished products out. */
export async function Batches({ me, sp }: { me: Me; sp: Record<string, string | string[] | undefined> }) {
  const r = await list("v_batches", sp, { search: ["batch_number", "products", "supervisor"], filters: ["status"], order: "created_at", dateCol: "production_date" });
  return <><div className="mb-4 flex flex-wrap items-center justify-between gap-3"><p className="max-w-xl text-sm text-ink-2">Use a batch for recipes that mix several materials in one go. For picking, grinding, frying and similar work, use &ldquo;Start production&rdquo;.</p><span className="flex gap-2"><Link href="/production/recipes" className="btn btn-plain">Recipes</Link>{can(me, "production.manage") && <Link href="/production/new" className="btn btn-primary">New batch</Link>}</span></div>
    <Card flush><Filters search="Search batches" dates selects={[{ name: "status", label: "Status", options: [["draft", "Not started"], ["in_progress", "In progress"], ["submitted", "Waiting for approval"], ["approved", "Completed"], ["cancelled", "Cancelled"], ["reversed", "Reversed"]].map(([value, label]) => ({ value, label })) }]} />
      <DataTable rows={r.rows} href={(x) => `/production/${x.id}`} empty={<Empty title="No batches found">Create a batch to turn raw materials into finished products.</Empty>} cols={[{ key: "products", label: "Product", m: "title" }, { key: "batch_number", label: "Batch" }, { key: "production_date", label: "Date", cell: (x) => date(x.production_date) }, { key: "quantities", label: "Quantity", num: true, m: "side" }, { key: "yield_pct", label: "Yield", num: true, cell: (x) => pct(x.yield_pct) }, { key: "supervisor", label: "Supervisor" }, ...(can(me, "costs.view") ? [{ key: "total_cost", label: "Cost", num: true, cell: (x: Row) => money(x.total_cost) }] : []), { key: "status", label: "Status", cell: (x) => <Badge s={x.status} label={x.status === "draft" ? "Not started" : x.status === "approved" ? "Completed" : undefined} /> }]} /><Pager {...r} sp={sp} /></Card></>;
}
