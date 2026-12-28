import type { Metadata } from "next";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, Notice, PageHeader, Pager } from "@/components/ui";
import { marginOf } from "@/lib/calc";
import { date, money, pct } from "@/lib/format";
import { list, rows } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { Row, SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Costs and prices" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("costs.view", "pricing.view"), sp = await searchParams, cost = can(me, "costs.view"), [r, lists, all] = await Promise.all([list("v_product_costs", sp, { search: ["name", "sku"], order: "name", asc: true }), rows("price_lists", {}, "sort"), rows("v_product_costs", { price_review_needed: true })]);
  return <><PageHeader title="Costs and prices" sub="Cost is materials and packaging from the latest batch. Wages and fuel are in Expenses, so leave room for them in your prices." />{all.length > 0 && can(me, "pricing.manage") && <Notice>Costs have risen for {all.map((x) => x.name).join(", ")}. Check whether the selling price still leaves enough profit.</Notice>}
    <Card flush><Filters search="Search products" /><DataTable rows={r.rows} href={(x) => `/costing/${x.id}`} empty={<Empty title="No finished products yet" />} cols={[{ key: "name", label: "Product", m: "title", cell: (x) => <>{x.name} {x.price_review_needed && <Badge s="pending" label="Review price" />}</> }, ...(cost ? [{ key: "unit_cost", label: "Unit cost", num: true, m: "side" as const, cell: (x: Row) => money(x.unit_cost) }, { key: "cost_date", label: "Costed", cell: (x: Row) => date(x.cost_date) }] : []), ...lists.map((l) => ({ key: l.key as string, label: l.name as string, num: true, cell: (x: Row) => { const p = x.prices?.[l.key]; return p ? <>{money(p)}{cost && x.unit_cost && <span className={`block text-xs ${p < x.unit_cost ? "text-bad" : "text-ink-2"}`}>{pct(marginOf(Number(x.unit_cost), Number(p)))} margin</span>}</> : "–"; } }))]} /><Pager {...r} sp={sp} /></Card></>;
}
