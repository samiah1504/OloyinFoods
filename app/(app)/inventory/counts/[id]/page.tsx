import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { Decide } from "@/components/bits";
import { LinesForm } from "@/components/forms";
import { Badge, Card, DataTable, PageHeader } from "@/components/ui";
import { date, pct, qty } from "@/lib/format";
import { row, rows } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { Row } from "@/lib/types";
export const metadata: Metadata = { title: "Stock count" };
export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireMe("inventory.adjust", "inventory.approve"), { id } = await params, c = await row("stock_counts", id); if (!c) notFound();
  const [items, stock, lots] = await Promise.all([rows("stock_count_items", { count_id: id }), rows("v_stock", {}, "name", true, 1000), rows("v_stock_lines", {}, undefined, true, 2000)]), name = Object.fromEntries(stock.map((s) => [s.id, s])), lot = Object.fromEntries(lots.map((l) => [l.lot_id, l.lot_number])), sorted = items.map((i): Row => ({ ...i, item: name[i.item_id]?.name ?? "Item", unit: name[i.item_id]?.unit ?? "", lot: i.lot_id ? lot[i.lot_id] : "", counted_qty: i.counted_qty, system_qty: i.system_qty })).sort((a, b) => a.item.localeCompare(b.item));
  const counting = c.status === "counting";
  return <><PageHeader title={c.count_no} badge={<Badge s={c.status} label={counting ? "Counting" : undefined} />} sub={date(c.count_date)} back={{ href: "/inventory/counts", label: "Stock counts" }} actions={c.status === "submitted" && can(me, "inventory.approve") && (c.created_by !== me.id || me.is_owner) && <Decide action="count_decide" id={id} approve="Approve and correct stock" />} />
    {counting ? <div className="card max-w-2xl p-4 sm:p-5"><p className="mb-4 text-sm text-ink-2">Type what you counted. Leave a line empty if you did not count it.</p><LinesForm action="count_submit" fixed={{ id }} idKey="id" qtyKey="counted_qty" qtyLabel="Counted" lines={sorted.map((i) => ({ id: i.id, label: i.item, sub: i.lot ? `Batch ${i.lot}` : undefined, unit: i.unit }))} submit="Submit count" success="Count submitted for approval." /></div>
      : <Card flush><DataTable rows={sorted.filter((i) => i.counted_qty !== null)} cols={[{ key: "item", label: "Item", cell: (i) => <>{i.item}{i.lot && <span className="block text-sm font-normal text-ink-2">Batch {i.lot}</span>}</> }, { key: "system_qty", label: "System", num: true, cell: (i) => qty(i.system_qty, i.unit) }, { key: "counted_qty", label: "Counted", num: true, cell: (i) => qty(i.counted_qty, i.unit) }, { key: "d", label: "Difference", num: true, m: "side", cell: (i) => { const d = i.counted_qty - i.system_qty; return <span className={d < 0 ? "text-bad" : d > 0 ? "text-good" : ""}>{d > 0 ? "+" : ""}{qty(d, i.unit)}{i.system_qty > 0 && d !== 0 ? ` (${pct((d / i.system_qty) * 100)})` : ""}</span>; } }]} /></Card>}</>;
}
