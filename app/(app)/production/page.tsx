import type { Metadata } from "next";
import Link from "next/link";
import { EntryButton, FinishButton } from "@/components/factory-forms";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, Notice, PageHeader, Pager, Stat, Stats, Tabs } from "@/components/ui";
import { date, money, pct, qty } from "@/lib/format";
import { list, one, rows } from "@/lib/list";
import { factoryOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
import type { Row, SearchParams } from "@/lib/types";
import { Batches } from "./batches";
export const metadata: Metadata = { title: "Production" };

const sumBy = (r: Row[], k: string) => { const m = new Map<string, number>(); for (const x of r) if (Number(x[k])) m.set(x.unit, (m.get(x.unit) ?? 0) + Number(x[k])); return [...m].map(([u, v]) => qty(v, u)).join(", ") || "None yet"; };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("production.view", "production.manage", "production.record"), sp = await searchParams, manage = can(me, "production.manage"), tab = ["done", "batches"].includes(one(sp.tab)) ? one(sp.tab) : "now";
  return <><PageHeader title="Production" actions={<>{can(me, "production.setup") && <Link href="/production/setup" className="btn btn-plain">Products and stages</Link>}{(manage || can(me, "inventory.adjust")) && <Link href="/production/jobs/new" className="btn btn-primary">Give out a bag</Link>}</>} />
    <Tabs active={tab} items={[{ key: "now", label: "In progress", href: "/production" }, { key: "done", label: "Finished work", href: "/production?tab=done" }, ...(can(me, "production.view", "production.manage") ? [{ key: "batches", label: "Recipe batches", href: "/production?tab=batches" }] : [])]} />
    {tab === "batches" ? <Batches me={me} sp={sp} /> : tab === "done" ? <Done sp={sp} cost={can(me, "costs.view")} /> : <Now sp={sp} me={me} manage={manage} />}</>;
}

async function Now({ sp, me, manage }: { sp: Awaited<SearchParams>; me: Awaited<ReturnType<typeof requireMe>>; manage: boolean }) {
  const [all, products, o] = await Promise.all([rows("v_jobs", { status: ["active", "submitted"] }, "started_on", true, 1000), rows("v_products", { is_active: true }, "name"), manage ? factoryOptions() : null]);
  const term = one(sp.q).toLowerCase(), product = one(sp.product_id), stage = one(sp.stage), shown = all.filter((j) => (!product || j.product_id === product) && (!stage || j.stage === stage) && (!term || `${j.bag_ref} ${j.worker ?? ""} ${j.product}`.toLowerCase().includes(term)) && (!one(sp.late) || j.overdue));
  const active = all.filter((j) => j.status === "active"), late = active.filter((j) => j.overdue).length, staged = products.some((p) => p.stages.length);
  return <>{!staged && can(me, "production.setup") && <Notice>Set up your first product to begin: what it is made from and the stages it goes through. <Link className="link font-semibold" href="/production/setup/new">Set up a product</Link></Notice>}
    <Stats><Stat label="Workers busy" value={new Set(active.map((j) => j.worker_id).filter(Boolean)).size} /><Stat label="Open now" value={active.length} sub={all.length > active.length ? `${all.length - active.length} waiting for approval` : undefined} /><Stat label="Output today" value={<span className="text-lg sm:text-xl">{sumBy(all, "today_output")}</span>} /><Stat label="Taking too long" value={late} tone={late ? "bad" : undefined} href="/production?late=1" /></Stats>
    <Card flush><Filters search="Search worker or bag" selects={[...(products.length > 1 ? [{ name: "product_id", label: "Product", options: products.map((p) => ({ value: p.id, label: p.name })) }] : []), { name: "stage", label: "Stage", options: [...new Set(all.map((j) => j.stage as string))].map((v) => ({ value: v, label: v })) }]} />
      {shown.length ? <ul className="divide-y border-t">{shown.map((j) => { const done = Math.min(100, (Number(j.output_qty) / (Number(j.original_qty) * Number(j.ratio ?? 1))) * 100); return <li key={j.id} className="grid gap-3 px-4 py-4 sm:px-5 lg:grid-cols-[minmax(0,1.3fr)_minmax(0,1.4fr)_auto] lg:items-center">
        <div className="min-w-0"><div className="flex flex-wrap items-center gap-2"><Link href={`/production/jobs/${j.id}`} className="font-semibold hover:underline">{j.worker ?? j.stage}</Link>{j.overdue && <Badge s="overdue" label={`Day ${j.days} of ${j.max_days}`} />}{j.status === "submitted" && <Badge s="submitted" />}</div><p className="text-sm text-ink-2">{j.bag_ref}, {j.product}{j.worker ? `, ${String(j.stage).toLowerCase()}` : ""}</p></div>
        <div><div className="num flex justify-between gap-3 text-sm"><span><b>{qty(j.output_qty, j.unit)}</b> from {qty(j.original_qty, j.input_unit)}</span><span className="text-ink-2">{Number(j.today_output) ? `${qty(j.today_output)} today` : `Day ${j.days}`}</span></div><div className="mt-1.5 h-1.5 rounded-full bg-ground" aria-hidden><div className="h-full rounded-full bg-leaf-700" style={{ width: `${done}%` }} /></div></div>
        {j.status === "active" ? <div className="flex gap-2">{(manage || (j.mine && can(me, "production.record"))) && <EntryButton job={j} today={me.today} people={o?.people} machines={o?.machines} mats={o?.mats} />}{manage && <FinishButton job={j} today={me.today} />}</div> : <Link href={`/production/jobs/${j.id}`} className="btn btn-plain">{can(me, "production.approve") ? "Check" : "See it"}</Link>}</li>; })}</ul>
        : <Empty title={all.length ? "Nothing matches" : "No work in progress"}>{all.length ? "Clear the search to see everything." : manage ? "Give out a bag to start." : "Your bag will appear here when it is given to you."}</Empty>}</Card></>;
}

async function Done({ sp, cost }: { sp: Awaited<SearchParams>; cost: boolean }) {
  const [r, products] = await Promise.all([list("v_jobs", sp, { search: ["bag_ref", "worker", "product", "job_no"], filters: ["product_id", "status"], order: "completed_on", dateCol: "completed_on", where: one(sp.status) ? {} : { status: "completed" } }), rows("v_products", {}, "name")]);
  return <Card flush><Filters search="Search worker or bag" dates selects={[{ name: "product_id", label: "Product", options: products.map((p) => ({ value: p.id, label: p.name })) }, { name: "status", label: "Status", options: [{ value: "cancelled", label: "Cancelled" }, { value: "submitted", label: "Waiting for approval" }] }]} />
    <DataTable rows={r.rows} href={(x) => `/production/jobs/${x.id}`} empty={<Empty title="No finished work yet" />} cols={[{ key: "bag_ref", label: "Bag", m: "title", cell: (x) => <>{x.bag_ref}<span className="block text-sm font-normal text-ink-2">{x.product}, {String(x.stage).toLowerCase()}</span></> }, { key: "worker", label: "Worker", cell: (x) => x.worker ?? "–" }, { key: "completed_on", label: "Finished", cell: (x) => `${date(x.completed_on)}, ${x.days} ${x.days === 1 ? "day" : "days"}` }, { key: "original_qty", label: "In", num: true, cell: (x) => qty(x.original_qty - x.leftover_qty, x.input_unit) }, { key: "output_qty", label: "Out", num: true, m: "side", cell: (x) => qty(x.output_qty, x.unit) }, { key: "yield_pct", label: "Yield", num: true, cell: (x) => pct(x.yield_pct) }, ...(cost ? [{ key: "unit_cost", label: "Cost of one", num: true, cell: (x: Row) => money(x.unit_cost) }] : [])]} /><Pager {...r} sp={sp} /></Card>;
}
