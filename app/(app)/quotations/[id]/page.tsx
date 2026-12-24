import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { Timeline } from "@/components/bits";
import { RunButton } from "@/components/forms";
import { ShareDoc } from "@/components/share";
import { Badge, Card, DataTable, Facts, Notice, PageHeader } from "@/components/ui";
import { date, money, qty, words } from "@/lib/format";
import { row, rows } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Quotation" };
export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireMe("invoices.view"), { id } = await params, v = await row("v_quotations", id); if (!v) notFound();
  const [items, stock] = await Promise.all([rows("quotation_items", { quotation_id: id }), rows("v_stock", { item_type: "finished_good" }, undefined, true, 1000)]), by = Object.fromEntries(stock.map((s) => [s.id, s])), manage = can(me, "invoices.manage"), open = ["draft", "sent", "accepted"].includes(v.status);
  return <><PageHeader title={v.quotation_no} badge={<Badge s={v.status} />} sub={`${v.customer}, ${date(v.quote_date)}`} back={{ href: "/quotations", label: "Quotations" }} actions={<>
      {open && manage && <><RunButton action="quotation_convert" payload={{ id, invoice: true }} variant="btn-primary" success="Invoice and order created." to={`/quotations/${id}?done=1`}>Turn into invoice</RunButton><RunButton action="quotation_convert" payload={{ id, invoice: false }} success="Order created." to={`/quotations/${id}?done=1`}>Turn into order</RunButton></>}
      <ShareDoc url={`/api/pdf/quotation/${id}`} name={`${v.quotation_no}.pdf`} phone={v.whatsapp ?? v.customer_phone} text={`Hello ${v.customer}, here is quotation ${v.quotation_no} from ${me.business.name} for ${money(v.total_amount)}${v.valid_until ? `, valid until ${date(v.valid_until)}` : ""}.`} />
      {v.status === "draft" && manage && <RunButton action="quotation_status" payload={{ id, status: "sent" }} success="Marked as sent.">Mark as sent</RunButton>}{["draft", "sent"].includes(v.status) && manage && <RunButton action="quotation_status" payload={{ id, status: "accepted" }} success="Marked as accepted.">Accepted</RunButton>}{["sent", "accepted"].includes(v.status) && manage && <RunButton action="quotation_status" payload={{ id, status: "rejected" }} success="Marked as declined.">Customer declined</RunButton>}</>} />
    {v.order_id && <Notice tone="good">This quotation became an order. <Link className="link" href={`/orders/${v.order_id}`}>Open the order</Link></Notice>}{v.status === "expired" && <Notice>The valid-until date has passed. Make a new quotation if prices have changed.</Notice>}
    <div className="grid gap-5 lg:grid-cols-[2fr_1fr]"><Card title="Products" flush className="self-start"><DataTable rows={items} cols={[{ key: "item_id", label: "Product", cell: (i) => by[i.item_id]?.name }, { key: "quantity", label: "Quantity", num: true, cell: (i) => qty(i.quantity, by[i.item_id]?.unit) }, { key: "unit_price", label: "Price", num: true, cell: (i) => money(i.unit_price) }, { key: "discount", label: "Discount", num: true, cell: (i) => (Number(i.discount) ? money(i.discount) : "–") }, { key: "line_total", label: "Total", num: true, m: "side", cell: (i) => money(i.line_total) }]} /></Card>
      <div className="space-y-5"><Card title="Amounts"><Facts cols={1} items={[["Subtotal", money(v.subtotal)], ["Discount", Number(v.discount) ? `-${money(v.discount)}` : null], ["Delivery", Number(v.delivery_charge) ? money(v.delivery_charge) : null], ["Total", <b key="t">{money(v.total_amount)}</b>], [`In ${v.display_currency}`, v.display_currency && (v.total_amount / v.display_rate).toFixed(2)]]} /></Card><Card title="Details"><Facts cols={1} items={[["Customer", v.customer], ["Phone", v.customer_phone], ["Price list", words(v.channel)], ["Valid until", date(v.valid_until)], ["Notes", v.notes]]} /></Card><Timeline entity="quotations" id={id} /></div></div></>;
}
