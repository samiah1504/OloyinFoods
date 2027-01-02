import type { Metadata } from "next";
import Link from "next/link";
import type { ReactNode } from "react";
import { MonthBars, MonthLine, RankBars } from "@/components/charts";
import { RangePicker } from "@/components/filters";
import { FactoryOverview } from "@/components/factory-overview";
import { Position } from "@/components/money-card";
import { AutoRefresh, InstallCard } from "@/components/pwa";
import { Badge, Card, Empty, Stat, Stats } from "@/components/ui";
import { date, dateTime, money, money0, MOVEMENT, pct, qty, range, words } from "@/lib/format";
import { loadBridge } from "@/lib/load-money";
import { requireMe } from "@/lib/session";
import { db } from "@/lib/supabase/server";
import type { Row, SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Dashboard" };

const List = ({ rows, base, empty }: { rows: Row[]; base: string; empty: string }) => rows.length ? <ul className="divide-y">{rows.map((r) => <li key={r.id}><Link href={`${base}/${r.id}`} className="flex items-start justify-between gap-3 px-4 py-3 text-sm hover:bg-ground/70 sm:px-5"><span className="min-w-0"><span className="block truncate font-medium">{r.title}</span><span className="text-ink-2">{r.ref}, {date(r.date)}</span></span><span className="flex shrink-0 flex-col items-end gap-1"><span className="num font-medium">{r.amount === null ? "" : money0(r.amount)}</span><Badge s={r.status} /></span></Link></li>)}</ul> : <Empty title={empty} />;

const Recent = ({ title, href, children }: { title: string; href: string; children: ReactNode }) => <Card title={title} flush action={<Link href={href} className="link text-sm">See all</Link>}>{children}</Card>;
/** Where each naira of sales went. Widths share one scale. */
function ProfitStrip({ p }: { p: Row }) {
  const net = Number(p.net_revenue), parts: [string, number, string][] = [["Cost of goods sold", Number(p.cogs), "#5f6f63"], ["Running costs", Number(p.operating_expenses) + Number(p.depreciation), "#e8710a"], ["Net profit", Math.max(Number(p.net_profit), 0), "#0b6a14"]];
  const total = parts.reduce((s, x) => s + Math.max(x[1], 0), 0);
  if (net <= 0 || total <= 0) return null;
  return <div className="mt-5"><div className="flex h-7 gap-0.5" role="img" aria-label={parts.map(([l, v]) => `${l} ${money0(v)}`).join(", ")}>{parts.filter((x) => x[1] > 0).map(([l, v, c]) => <div key={l} className="num flex items-center overflow-hidden rounded text-xs font-semibold text-white" style={{ width: `${(v / total) * 100}%`, background: c }}>{v / total > 0.12 && <span className="px-2">{Math.round((v / net) * 100)}%</span>}</div>)}</div>
    <ul className="mt-3 flex flex-wrap gap-x-6 gap-y-1 text-sm">{parts.map(([l, v, c]) => <li key={l} className="flex items-center gap-2"><span className="size-2.5 rounded-sm" style={{ background: c }} /><span className="text-ink-2">{l}</span><span className="num font-medium">{money0(v)}</span></li>)}</ul></div>;
}

export default async function Dashboard({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("dashboard.view"), r = range(await searchParams, me.today);
  const [{ data: d, error }, gap] = await Promise.all([(await db()).rpc("get_dashboard", { p_from: r.from, p_to: r.to }), loadBridge(me, r.from, r.to)]);
  if (error) throw new Error(error.message);
  const p = d.pnl as Row | null, inv = d.inventory as Row, pr = d.production as Row, s = d.sales as Row, months = ((d.months ?? []) as Row[]).map((m) => ({ label: new Date(m.month + "T12:00:00Z").toLocaleDateString("en-GB", { month: "short" }), sales: Number(m.net_revenue), costs: Number(m.cogs) + Number(m.operating_expenses) + Number(m.depreciation), profit: Number(m.net_profit), in: Number(m.money_in), out: Number(m.money_out) }));
  const profit = p ? Number(p.net_profit) : 0, quiet = p && !Number(p.net_revenue) && !profit;
  return <>
    <AutoRefresh /><InstallCard />
    <div className="mb-6 flex flex-wrap items-center justify-between gap-3"><h1 className="text-2xl font-bold sm:text-[1.75rem]">Dashboard</h1><RangePicker key={r.key} current={r.key} from={r.from} to={r.to} /></div>
    {d.approvals > 0 && <Link href="/approvals" className="mb-5 flex items-center justify-between rounded-lg bg-mango-100 px-4 py-3 text-sm font-medium hover:bg-mango-400/40"><span>{d.approvals} {d.approvals === 1 ? "request is" : "requests are"} waiting for your approval</span><span className="link">Review</span></Link>}
    {gap && <Position b={gap} label={r.label} now={r.to >= me.today} owedToYou={Number(s.outstanding)} youOwe={Number(d.payables)} />}
    {p && <section className="card mb-6 p-5 sm:p-6">
      <p className="font-display text-xl leading-snug font-semibold sm:text-2xl">{quiet ? `No sales have been dispatched ${r.label} yet.` : profit >= 0 ? <>You made <span className="num text-good">{money0(profit)}</span> profit {r.label}.</> : <>You lost <span className="num text-bad">{money0(-profit)}</span> {r.label}.</>}</p>
      {!quiet && <p className="mt-1 text-sm text-ink-2">From {money0(p.net_revenue)} of sales after discounts and returns. Gross profit {money0(p.gross_profit)}{Number(p.net_revenue) > 0 ? ` (${pct((p.gross_profit / p.net_revenue) * 100)})` : ""}.</p>}
      <ProfitStrip p={p} />
    </section>}
    {p && <Stats>
      <Stat label="Sales" value={money0(p.net_revenue)} sub={`${s.orders} orders, ${s.customers} customers`} href="/orders" /><Stat label="Cost of goods sold" value={money0(p.cogs)} /><Stat label="Gross profit" value={money0(p.gross_profit)} tone={Number(p.gross_profit) < 0 ? "bad" : undefined} /><Stat label="Expenses" value={money0(Number(p.operating_expenses) + Number(p.depreciation))} sub={Number(p.depreciation) ? `Includes ${money0(p.depreciation)} depreciation` : undefined} href="/expenses" />
      <Stat label="Money received" value={money0(d.cash.inflows)} href="/finance" /><Stat label="Money paid out" value={money0(d.cash.outflows)} href="/finance" />{!gap && <><Stat label="Customers owe you" value={money0(s.outstanding)} href="/invoices?status=overdue" /><Stat label="You owe suppliers" value={money0(d.payables)} href="/suppliers" /></>}
    </Stats>}
    {months.length > 0 && <div className="mb-6 grid gap-5 lg:grid-cols-2"><Card title="Sales and costs, last 6 months"><MonthBars data={months} series={[{ key: "sales", name: "Net sales" }, { key: "costs", name: "All costs" }]} /></Card><Card title="Money in and out, last 6 months"><MonthLine height={250} data={months} series={[{ key: "in", name: "Money in" }, { key: "out", name: "Money out" }]} /></Card></div>}

    <FactoryOverview me={me} r={r} />

    <h2 className="mb-3 text-lg font-semibold">Stock right now</h2>
    <div className="mb-6 grid gap-5 lg:grid-cols-[1fr_1.1fr]"><div className="grid grid-cols-2 gap-3 self-start"><Stat label="Raw materials" value={money0(inv.raw_value)} sub={`${inv.raw_items} in stock`} href="/inventory/raw-materials" /><Stat label="Finished products" value={money0(inv.finished_value)} sub={`${inv.finished_items} in stock`} href="/inventory/finished-products" /><Stat label="Packaging" value={money0(inv.packaging_value)} sub={`${inv.packaging_items} in stock`} href="/inventory/packaging" /><Stat label="Reserved for orders" value={`${inv.reserved_items} products`} sub={`${inv.low} low, ${inv.out} out of stock`} /></div>
      <Card title="Needs restocking" flush>{inv.alerts.length ? <ul className="divide-y">{(inv.alerts as Row[]).map((a) => <li key={a.id}><Link href={`/inventory/items/${a.id}`} className="flex items-center justify-between gap-3 px-4 py-2.5 text-sm hover:bg-ground/70 sm:px-5"><span className="font-medium">{a.name}</span><span className="flex items-center gap-3"><span className="num text-ink-2">{qty(a.available, a.unit)} of {qty(a.reorder_level)}</span><Badge s={a.stock_status} /></span></Link></li>)}</ul> : <Empty title="Everything is above its reorder level" />}</Card></div>

    {(Number(pr.batches) > 0 || Number(pr.open_batches) > 0) && <><h2 className="mb-3 text-lg font-semibold">Recipe batches {r.label}</h2>
    <Stats><Stat label="Batches completed" value={pr.batches} sub={`${pr.open_batches} still open`} href="/production?tab=batches" /><Stat label="Made" value={qty(pr.output_kg, "kg")} sub={`from ${qty(pr.input_kg, "kg")}`} /><Stat label="Yield" value={pct(pr.yield_pct)} sub={`${qty(pr.loss_kg, "kg")} lost, ${qty(pr.wastage_kg, "kg")} thrown away`} /><Stat label="Production cost" value={money0(pr.total_cost)} /></Stats></>}

    <div className="mb-6 grid gap-5 lg:grid-cols-2">
      <Card title={`Best sellers ${r.label}`}>{s.by_product?.length ? <RankBars data={(s.by_product as Row[]).map((x) => ({ name: x.product, value: Number(x.revenue) }))} /> : <Empty title="No products dispatched in this period" />}</Card>
      <Card title={`Sales by customer type ${r.label}`}>{s.by_category?.length ? <RankBars data={(s.by_category as Row[]).map((x) => ({ name: words(x.category), value: Number(x.revenue) }))} /> : <Empty title="No sales in this period" />}</Card>
      {d.expenses && <Card title={`Where expenses went ${r.label}`}>{d.expenses.by_category.length ? <RankBars data={(d.expenses.by_category as Row[]).map((x) => ({ name: x.category, value: Number(x.amount) }))} /> : <Empty title="No approved expenses in this period" />}</Card>}
      {pr.by_product?.length > 0 && <Card title={`Produced ${r.label}`}>{pr.by_product.length ? <ul className="divide-y">{(pr.by_product as Row[]).map((x) => <li key={x.product} className="flex justify-between gap-3 py-2.5 text-sm first:pt-0"><span><span className="block font-medium">{x.product}</span><span className="num text-ink-2">{money(x.unit_cost)} per {x.unit}</span></span><span className="num font-medium">{qty(x.quantity, x.unit)}</span></li>)}</ul> : <Empty title="Nothing produced in this period" />}</Card>}
    </div>

    <h2 className="mb-3 text-lg font-semibold">Latest activity</h2>
    <div className="grid gap-5 lg:grid-cols-2 xl:grid-cols-3">
      <Recent title="Orders" href="/orders"><List rows={d.recent.orders} base="/orders" empty="No orders yet" /></Recent><Recent title="Purchases" href="/purchases"><List rows={d.recent.purchases} base="/purchases" empty="No purchases yet" /></Recent><Recent title="Expenses" href="/expenses"><List rows={d.recent.expenses} base="/expenses" empty="No expenses yet" /></Recent><Recent title="Production" href="/production"><List rows={d.recent.production} base="/production" empty="No batches yet" /></Recent>
      <Recent title="Stock movements" href="/inventory/adjustments?tab=history">{d.recent.movements.length ? <ul className="divide-y">{(d.recent.movements as Row[]).map((m) => <li key={m.id} className="flex justify-between gap-3 px-4 py-3 text-sm sm:px-5"><span className="min-w-0"><span className="block truncate font-medium">{m.item}</span><span className="text-ink-2">{MOVEMENT[m.movement_type]}</span></span><span className="num shrink-0 font-medium">{m.quantity > 0 ? "+" : ""}{qty(m.quantity, m.unit)}</span></li>)}</ul> : <Empty title="No movements yet" />}</Recent>
      {d.recent.activity && <Recent title="Staff activity" href="/activity"><ul className="divide-y">{(d.recent.activity as Row[]).map((a) => <li key={a.id} className="px-4 py-3 text-sm sm:px-5"><span className="block">{a.summary}</span><span className="text-ink-2">{a.staff}, {dateTime(a.created_at)}</span></li>)}</ul></Recent>}
    </div>
  </>;
}
