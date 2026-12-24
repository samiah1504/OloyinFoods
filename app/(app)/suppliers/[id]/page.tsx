import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { ActionButton } from "@/components/forms";
import { Badge, Card, DataTable, Empty, Facts, PageHeader, Stat, Stats } from "@/components/ui";
import { date, money, money0, qty } from "@/lib/format";
import { row, rows } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import { supplierFields } from "../fields";
export const metadata: Metadata = { title: "Supplier" };
export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireMe("suppliers.view", "suppliers.manage"), { id } = await params, s = await row("v_suppliers", id);
  if (!s) notFound();
  const cost = can(me, "purchases.view", "purchases.pay"), [purchases, payments] = cost ? await Promise.all([rows("v_purchases", { supplier_id: id }, "purchase_date", false, 100), rows("v_purchase_payments", { supplier_id: id }, "payment_date", false, 100)]) : [[], []];
  const items = purchases.length ? await rows("v_purchase_items", { purchase_id: purchases.map((p) => p.id) }) : [], supplied = Object.values(items.reduce<Record<string, { name: string; unit: string; q: number; a: number }>>((a, i) => { const k = i.item_id ?? i.description; (a[k] ??= { name: i.description, unit: i.base_unit ?? "", q: 0, a: 0 }).q += Number(i.base_quantity); a[k].a += Number(i.landed_total); return a; }, {}));
  return <><PageHeader title={s.name} badge={!s.is_active && <Badge s="inactive" />} back={{ href: "/suppliers", label: "Suppliers" }} actions={can(me, "suppliers.manage") && <ActionButton button="Edit" action="master_save" nest fixed={{ entity: "suppliers", id }} fields={supplierFields(s)} submit="Save changes" success="Supplier saved." />} />
    {cost && <Stats><Stat label="Total bought" value={money0(s.total_purchases)} sub={`${s.purchase_count} purchases`} /><Stat label="You owe" value={money0(s.outstanding)} tone={Number(s.outstanding) > 0 ? "bad" : undefined} sub={Number(s.outstanding) < 0 ? "Paid in advance" : undefined} /><Stat label="Last purchase" value={date(s.last_purchase)} /></Stats>}
    <div className="grid gap-5 lg:grid-cols-[2fr_1fr]"><div className="min-w-0 space-y-5">{cost && <><Card title="Purchases" flush><DataTable rows={purchases} href={(x) => `/purchases/${x.id}`} empty={<Empty title="Nothing bought from them yet" />} cols={[{ key: "purchase_no", label: "Number" }, { key: "purchase_date", label: "Date", cell: (x) => date(x.purchase_date) }, { key: "status", label: "Status", cell: (x) => <Badge s={x.status} /> }, { key: "balance", label: "Balance", num: true, cell: (x) => money(x.balance) }, { key: "total_amount", label: "Total", num: true, m: "side", cell: (x) => money(x.total_amount) }]} /></Card>
      <Card title="Payments" flush><DataTable rows={payments} empty={<Empty title="No payments yet" />} cols={[{ key: "payment_no", label: "Payment", cell: (x) => <>{x.payment_no} {x.voided_at && <Badge s="cancelled" label="Voided" />}</> }, { key: "payment_date", label: "Date", cell: (x) => date(x.payment_date) }, { key: "purchase_no", label: "For" }, { key: "account", label: "From" }, { key: "amount", label: "Amount", num: true, m: "side", cell: (x) => money(x.amount) }]} /></Card></>}</div>
      <div className="space-y-5"><Card title="Contact"><Facts cols={1} items={[["Contact person", s.contact_person], ["Phone", s.phone && <a key="p" className="link" href={`tel:${s.phone}`}>{s.phone}</a>], ["Email", s.email], ["Address", s.address], ["Supplies", s.items_supplied], ["Bank details", s.bank_details], ["Notes", s.notes]]} /></Card>{supplied.length > 0 && <Card title="Items supplied"><ul className="divide-y text-sm">{supplied.map((i) => <li key={i.name} className="flex justify-between gap-3 py-2 first:pt-0"><span>{i.name}<span className="block text-ink-2">{qty(i.q, i.unit)}</span></span><span className="num">{money(i.a)}</span></li>)}</ul></Card>}</div></div></>;
}
