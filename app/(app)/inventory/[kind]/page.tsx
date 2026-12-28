import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { Filters } from "@/components/filters";
import { ItemButton } from "@/components/item-form";
import { Badge, Card, DataTable, Empty, PageHeader, Pager, Stat, Stats } from "@/components/ui";
import { money, money0, qty } from "@/lib/format";
import { list, pick, rows } from "@/lib/list";
import { storeOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
import type { Row, SearchParams } from "@/lib/types";
import { itemFields } from "../fields";
const KINDS: Record<string, { type: string; title: string; one: string; empty: string }> = { "raw-materials": { type: "raw_material", title: "Raw materials", one: "raw material", empty: "Add beans, yam, cassava and the other produce you buy." }, packaging: { type: "packaging", title: "Packaging", one: "packaging item", empty: "Add the bags, labels, cartons and seals you use." }, "finished-products": { type: "finished_good", title: "Finished products", one: "product", empty: "Add the products you make and sell." }, supplies: { type: "supply", title: "Supplies", one: "supply", empty: "Add consumables you want to track." } };
type P = { params: Promise<{ kind: string }>; searchParams: SearchParams };
export async function generateMetadata({ params }: P): Promise<Metadata> { return { title: KINDS[(await params).kind]?.title ?? "Stock" }; }
export default async function Page({ params, searchParams }: P) {
  const { kind } = await params, k = KINDS[kind]; if (!k) notFound();
  const me = await requireMe("inventory.view", ...(k.type === "finished_good" ? ["sales.view"] : [])), sp = await searchParams, cost = can(me, "costs.view"), fg = k.type === "finished_good";
  const [r, all, cats, units, lists, stores] = await Promise.all([list("v_stock", sp, { search: ["name", "sku"], filters: ["stock_status", "category_id"], order: "name", asc: true, where: { item_type: k.type, is_active: sp.archived ? false : true } }), rows("v_stock", { item_type: k.type, is_active: true }, undefined, true, 1000), pick("item_categories", { item_type: k.type, is_active: true }), pick("units", { is_active: true }), fg && can(me, "pricing.manage") ? rows("price_lists", {}, "sort") : [], storeOptions()]);
  return <><PageHeader title={k.title} actions={can(me, "inventory.manage") && <ItemButton type={k.type} one={k.one} today={me.today} fields={itemFields(k.type, cats, units)} lists={lists.map((l) => ({ id: l.id, name: l.name }))} stores={cost && can(me, "inventory.adjust", "inventory.approve") ? stores : undefined} />} />
    <Stats><Stat label="Items" value={all.length} />{cost && <Stat label="Stock value" value={money0(all.reduce((s, x) => s + Number(x.value), 0))} />}<Stat label="Low stock" value={all.filter((x) => x.stock_status === "low").length} href="?stock_status=low" /><Stat label="Out of stock" value={all.filter((x) => x.stock_status === "out").length} tone={all.some((x) => x.stock_status === "out") ? "bad" : undefined} href="?stock_status=out" /></Stats>
    <Card flush><Filters search="Search by name or SKU" selects={[{ name: "stock_status", label: "Level", options: [{ value: "ok", label: "In stock" }, { value: "low", label: "Low" }, { value: "out", label: "Out" }] }, ...(cats.length ? [{ name: "category_id", label: "Category", options: cats }] : [])]} />
      <DataTable rows={r.rows} href={(x) => `/inventory/items/${x.id}`} empty={<Empty title={`No ${k.title.toLowerCase()} found`}>{k.empty}</Empty>} cols={[{ key: "name", label: "Name", m: "title", cell: (x) => <>{x.name}<span className="block text-xs font-normal text-ink-2">{x.sku}</span></> }, { key: "category", label: "Category", m: "hide" }, { key: "stock_status", label: "Level", cell: (x) => <Badge s={x.stock_status} /> }, ...(fg ? [{ key: "on_hand", label: "On hand", num: true, cell: (x: Row) => qty(x.on_hand, x.unit) }, { key: "reserved", label: "Reserved", num: true, cell: (x: Row) => qty(x.reserved, x.unit) }] : []), { key: "available", label: "Available", num: true, m: "side", cell: (x) => qty(x.available, x.unit) }, { key: "reorder_level", label: "Reorder at", num: true, m: "hide", cell: (x) => qty(x.reorder_level) }, ...(cost ? [{ key: "avg_cost", label: "Average cost", num: true, cell: (x: Row) => money(x.avg_cost) }, { key: "value", label: "Value", num: true, m: "hide" as const, cell: (x: Row) => money(x.value) }] : [])]} /><Pager {...r} sp={sp} /></Card></>;
}
