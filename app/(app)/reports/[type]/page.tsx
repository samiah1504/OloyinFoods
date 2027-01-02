import { FileSpreadsheet, FileText } from "lucide-react";
import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { MonthBars, MonthLine, RankBars } from "@/components/charts";
import { RangePicker } from "@/components/filters";
import { MoneyCard } from "@/components/money-card";
import { Card, DataTable, Empty, PageHeader, Stat, Stats } from "@/components/ui";
import { date, money0 } from "@/lib/format";
import { loadBridge } from "@/lib/load-money";
import { loadReport } from "@/lib/load-report";
import { isNum, mayRead, REPORTS, show } from "@/lib/reports";
import { requireMe } from "@/lib/session";
import type { Row, SearchParams } from "@/lib/types";
type P = { params: Promise<{ type: string }>; searchParams: SearchParams };
export async function generateMetadata({ params }: P): Promise<Metadata> { const { type } = await params; return { title: REPORTS.find((r) => r.type === type)?.title ?? "Report" }; }
export default async function Page({ params, searchParams }: P) {
  const { type } = await params, me = await requireMe("reports.operations", "reports.financial"), def = REPORTS.find((r) => r.type === type); if (!def) notFound(); if (!mayRead(type, me.permissions)) redirect("/home?denied=1");
  const sp = await searchParams, { range: r, prev, raw, report } = await loadReport(type, sp, me), q = `from=${r.from}&to=${r.to}&range=custom`, short = (m: string) => new Date(m + "T12:00:00Z").toLocaleDateString("en-GB", { month: "short", year: "2-digit" });
  const gap = type === "pnl" ? await loadBridge(me, r.from, r.to) : null;
  const rank = type === "sales" ? { t: "Sales by product", d: (raw.by_product as Row[]).map((x) => ({ name: x.product, value: Number(x.revenue) })) } : type === "expenses" ? { t: "By category", d: (raw.by_category as Row[]).map((x) => ({ name: x.category, value: Number(x.amount) })) } : type === "procurement" ? { t: "By supplier", d: (raw.by_supplier as Row[]).map((x) => ({ name: x.supplier, value: Number(x.amount) })) } : type === "production" ? { t: "Cost by product", d: (raw.by_product as Row[]).map((x) => ({ name: x.product, value: Number(x.cost) })) } : null;
  return <><PageHeader title={report.title} back={{ href: "/reports", label: "Reports" }} sub={type === "months" ? `12 months to ${date(r.to)}` : type === "processed" ? "What is in the store now" : type === "balance" ? `As of ${date(r.to)}` : `${date(r.from)} to ${date(r.to)}${["inventory", "processed"].includes(type) ? "" : `, compared with ${date(prev.from)} to ${date(prev.to)}`}`} actions={<><a className="btn btn-plain" href={`/api/reports/${type}?${q}&format=pdf`}><FileText className="size-4" aria-hidden />PDF</a><a className="btn btn-plain" href={`/api/reports/${type}?${q}&format=xlsx`}><FileSpreadsheet className="size-4" aria-hidden />Excel</a></>} />
    {type !== "processed" && <div className="mb-5"><RangePicker key={r.key + r.from} current={r.key} from={r.from} to={r.to} /></div>}
    <Stats>{report.stats.map((s) => { const ch = s.prev !== undefined && s.prev !== null && Number(s.prev) !== 0 && s.kind !== "pct" ? ((Number(s.value) - Number(s.prev)) / Math.abs(Number(s.prev))) * 100 : null; return <Stat key={s.label} label={s.label} value={s.kind === "money" ? money0(Number(s.value)) : show(s.value, s.kind)} tone={Number(s.value) < 0 ? "bad" : undefined} sub={type === "inventory" ? `Was ${show(s.prev, s.kind)}` : ch === null ? (s.kind === "pct" && s.prev ? `Was ${show(s.prev, "pct")}` : undefined) : `${ch >= 0 ? "Up" : "Down"} ${show(Math.abs(ch), "pct")} on the period before`} />; })}</Stats>
    {gap && <MoneyCard b={gap} label={r.label} now={r.to >= me.today} />}
    {type === "months" && <div className="mb-5 grid gap-5 lg:grid-cols-2"><Card title="Net sales and net profit"><MonthBars data={(raw as unknown as Row[]).map((m) => ({ label: short(m.month), a: Number(m.net_revenue), b: Number(m.net_profit) }))} series={[{ key: "a", name: "Net sales" }, { key: "b", name: "Net profit" }]} /></Card><Card title="Purchases and expenses"><MonthLine height={250} data={(raw as unknown as Row[]).map((m) => ({ label: short(m.month), a: Number(m.purchases), b: Number(m.operating_expenses) }))} series={[{ key: "a", name: "Purchases" }, { key: "b", name: "Expenses" }]} /></Card></div>}
    {rank && rank.d.length > 1 && <Card title={rank.t} className="mb-5"><RankBars data={rank.d} /></Card>}
    <div className="space-y-5">{report.sections.map((x) => ({ ...x, cols: x.cols.filter((c) => c.key !== "unit") })).map((s) => <Card key={s.title} title={s.title} flush>{s.note && <p className="px-4 pb-3 text-sm text-ink-2 sm:px-5">{s.note}</p>}<DataTable rows={s.rows.map((x, i) => ({ ...x, id: i }))} empty={<Empty title="Nothing in this period" />} cols={s.cols.map((c, i) => ({ key: c.key, label: c.label, num: isNum(c.kind), m: i === 0 ? ("title" as const) : c.kind === "money" && c === s.cols.findLast((x) => x.kind === "money" && x.key !== "previous") ? ("side" as const) : undefined, cell: (x: Row) => <span className={`${x.strong ? "font-bold" : ""} ${c.kind === "money" && Number(x[c.key]) < 0 && x.strong ? "text-bad" : ""}`}>{show(x[c.key], c.kind, x.unit)}</span> }))} foot={s.total && s.rows.length ? s.cols.map((c) => (c.key in s.total! ? show(s.total![c.key], c.kind) : "")) : undefined} /></Card>)}</div></>;
}
