/* eslint-disable jsx-a11y/alt-text -- react-pdf images have no alt attribute */
import "server-only";
import { join } from "node:path";
import { Document, Font, Image, Page, renderToBuffer, StyleSheet, Text, View } from "@react-pdf/renderer";
import { date, money, qty } from "./format";
import { isNum, show, type Report } from "./reports";
import type { Row } from "./types";

const font = (w: number) => join(process.cwd(), "assets/fonts", `PublicSans-${w}.ttf`);
Font.register({ family: "Public Sans", fonts: [400, 600, 700].map((w) => ({ src: font(w), fontWeight: w })) });
Font.registerHyphenationCallback((w) => [w]);

const INK = "#17201a", SOFT = "#525c54", LINE = "#d3dad2", BEAN = "#0a3d14", HONEY = "#fa9632";
const s = StyleSheet.create({
  page: { fontFamily: "Public Sans", fontSize: 9.5, color: INK, paddingTop: 40, paddingBottom: 56, paddingHorizontal: 42, lineHeight: 1.45 },
  bar: { position: "absolute", top: 0, left: 0, right: 0, height: 8, backgroundColor: HONEY },
  row: { flexDirection: "row", justifyContent: "space-between" }, soft: { color: SOFT }, b: { fontWeight: 600 },
  th: { flexDirection: "row", backgroundColor: BEAN, color: "#fff", paddingVertical: 6, paddingHorizontal: 8, fontWeight: 600 },
  tr: { flexDirection: "row", borderBottomWidth: 0.7, borderBottomColor: LINE, paddingVertical: 6, paddingHorizontal: 8 },
  foot: { position: "absolute", bottom: 24, left: 42, right: 42, flexDirection: "row", justifyContent: "space-between", color: SOFT, fontSize: 8 },
});
const Foot = ({ left }: { left: string }) => <View style={s.foot} fixed><Text>{left}</Text><Text render={({ pageNumber, totalPages }) => `Page ${pageNumber} of ${totalPages}`} /></View>;
const lines = (...v: (string | null | undefined | false)[]) => v.filter(Boolean).join("\n");
const Kv = ({ k, v, big }: { k: string; v: string; big?: boolean }) => <View style={[s.row, { paddingVertical: big ? 6 : 2.5, ...(big ? { borderTopWidth: 1, borderTopColor: INK, marginTop: 3 } : {}) }]}><Text style={big ? { fontWeight: 700, fontSize: 11 } : s.soft}>{k}</Text><Text style={big ? { fontWeight: 700, fontSize: 11 } : s.b}>{v}</Text></View>;

export type DocData = { kind: "invoice" | "quotation"; biz: Row; doc: Row; items: Row[]; logo?: { data: Buffer; format: "png" | "jpg" } };
function SaleDoc({ kind, biz, doc: d, items, logo }: DocData) {
  const inv = kind === "invoice", no = inv ? d.invoice_no : d.quotation_no, fx = d.display_currency && Number(d.display_rate) > 0 ? `${d.display_currency} ${(d.total_amount / d.display_rate).toLocaleString("en-GB", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` : null;
  const state = d.status === "draft" ? "DRAFT" : d.status === "cancelled" ? "CANCELLED" : inv && Number(d.balance) <= 0 ? "PAID" : null;
  return <Document title={`${inv ? "Invoice" : "Quotation"} ${no}`} author={biz.name}><Page size="A4" style={s.page}><View style={s.bar} fixed />
    <View style={[s.row, { marginBottom: 26, gap: 24 }]}>
      <View style={{ maxWidth: 290 }}>{logo && <Image src={logo} style={{ maxHeight: 76, maxWidth: 170, objectFit: "contain", objectPosition: "left", marginBottom: 8 }} />}<Text style={{ fontSize: 15, fontWeight: 700, lineHeight: 1.25 }}>{biz.name}</Text>{biz.tagline && <Text style={s.soft}>{biz.tagline}</Text>}<Text style={[s.soft, { marginTop: 4 }]}>{lines([biz.address, biz.city, biz.state, biz.country].filter(Boolean).join(", "), [biz.phone, biz.email].filter(Boolean).join("   "), biz.website, biz.rc_number && `RC ${biz.rc_number}`)}</Text></View>
      <View style={{ alignItems: "flex-end" }}><Text style={{ fontSize: 22, fontWeight: 700, lineHeight: 1.2 }}>{inv ? "Invoice" : "Quotation"}</Text><Text style={{ fontSize: 11, fontWeight: 600, marginTop: 2 }}>{no}</Text>{state && <Text style={{ marginTop: 6, fontWeight: 700, color: state === "PAID" ? "#0b6a14" : "#b23a48" }}>{state}</Text>}</View>
    </View>
    <View style={[s.row, { marginBottom: 20, gap: 24 }]}><View style={{ maxWidth: 290 }}><Text style={s.soft}>{inv ? "Bill to" : "Prepared for"}</Text><Text style={{ fontWeight: 700, fontSize: 11 }}>{d.customer}</Text><Text>{lines([d.customer_address, d.customer_state, d.customer_country].filter(Boolean).join(", "), d.customer_phone, d.customer_email)}</Text></View>
      <View style={{ width: 180 }}><Kv k={inv ? "Invoice date" : "Date"} v={date(inv ? d.invoice_date : d.quote_date)} />{inv ? <><Kv k="Due date" v={date(d.due_date)} /><Kv k="Order" v={d.order_no} /></> : <Kv k="Valid until" v={date(d.valid_until)} />}</View></View>
    <View style={s.th} fixed><Text style={{ flex: 1 }}>Product</Text><Text style={{ width: 70, textAlign: "right" }}>Quantity</Text><Text style={{ width: 85, textAlign: "right" }}>Price</Text><Text style={{ width: 75, textAlign: "right" }}>Discount</Text><Text style={{ width: 95, textAlign: "right" }}>Amount</Text></View>
    {items.map((i, n) => <View key={n} style={s.tr} wrap={false}><Text style={{ flex: 1, paddingRight: 8 }}>{i.description}</Text><Text style={{ width: 70, textAlign: "right" }}>{qty(i.quantity, i.unit_code)}</Text><Text style={{ width: 85, textAlign: "right" }}>{money(i.unit_price)}</Text><Text style={{ width: 75, textAlign: "right" }}>{Number(i.discount) ? money(i.discount) : ""}</Text><Text style={{ width: 95, textAlign: "right" }}>{money(i.line_total)}</Text></View>)}
    <View style={[s.row, { marginTop: 14, gap: 24, alignItems: "flex-start" }]} wrap={false}>
      <View style={{ flex: 1 }}>{(biz.bank_account_number || biz.bank_extra) && <View style={{ backgroundColor: "#f2f6f1", padding: 12, borderRadius: 4 }}><Text style={{ fontWeight: 700, marginBottom: 3 }}>How to pay</Text>{biz.bank_account_number && <Text>{lines(biz.bank_name, biz.bank_account_name, biz.bank_account_number)}</Text>}{biz.bank_extra && <Text style={{ marginTop: 4 }}>{biz.bank_extra}</Text>}<Text style={[s.soft, { marginTop: 4 }]}>Use {no} as the payment reference.</Text></View>}</View>
      <View style={{ width: 225 }}><Kv k="Subtotal" v={money(d.subtotal)} />{Number(d.discount) > 0 && <Kv k="Discount" v={`-${money(d.discount)}`} />}{Number(d.delivery_charge) > 0 && <Kv k="Delivery" v={money(d.delivery_charge)} />}{Number(d.adjustment ?? 0) !== 0 && <Kv k="Adjustment" v={money(d.adjustment)} />}<Kv big k="Total" v={money(d.total_amount)} />{fx && <Kv k={`About, at ${money(d.display_rate)} per ${d.display_currency}`} v={fx} />}{inv && Number(d.credited_amount) > 0 && <Kv k="Credits" v={`-${money(d.credited_amount)}`} />}{inv && Number(d.amount_paid) > 0 && <Kv k="Paid" v={`-${money(d.amount_paid)}`} />}{inv && <Kv big k="Balance due" v={money(d.balance)} />}</View>
    </View>
    {(d.notes || biz.invoice_notes) && <View style={{ marginTop: 22 }} wrap={false}>{d.notes && <Text>{d.notes}</Text>}{biz.invoice_notes && biz.invoice_notes !== d.notes && <Text style={[s.soft, { marginTop: 4 }]}>{biz.invoice_notes}</Text>}</View>}
    <Foot left={`${biz.name}, ${no}`} />
  </Page></Document>;
}
export const saleDoc = (d: DocData) => renderToBuffer(<SaleDoc {...d} />);

function ReportDoc({ r, biz, from, to, at }: { r: Report; biz: string; from: string; to: string; at: string }) {
  const wide = r.sections.some((x) => x.cols.length > 7);
  return <Document title={`${r.title}, ${from} to ${to}`} author={biz}><Page size="A4" orientation={wide ? "landscape" : "portrait"} style={[s.page, wide ? { fontSize: 8 } : {}]}><View style={s.bar} fixed />
    <Text style={{ fontSize: 20, fontWeight: 700, lineHeight: 1.25 }}>{r.title}</Text><Text style={[s.soft, { marginBottom: 16 }]}>{biz}, {date(from)} to {date(to)}</Text>
    <View style={{ flexDirection: "row", flexWrap: "wrap", gap: 10, marginBottom: 10 }}>{r.stats.map((x) => <View key={x.label} style={{ flexGrow: 1, flexBasis: 110, borderWidth: 0.7, borderColor: LINE, borderRadius: 4, padding: 9 }}><Text style={s.soft}>{x.label}</Text><Text style={{ fontWeight: 700, fontSize: 12 }}>{show(x.value, x.kind)}</Text></View>)}</View>
    {r.sections.filter((x) => x.rows.length).map((x) => <View key={x.title} style={{ marginTop: 14 }}><View minPresenceAhead={110}><Text style={{ fontWeight: 700, fontSize: 11.5, marginBottom: x.note ? 0 : 5 }}>{x.title}</Text>{x.note && <Text style={[s.soft, { marginBottom: 5 }]}>{x.note}</Text>}</View>
      <View style={s.th}>{x.cols.map((c, i) => <Text key={c.key} style={{ flex: i === 0 ? 1.7 : 1, textAlign: isNum(c.kind) ? "right" : "left", paddingHorizontal: 2 }}>{c.label}</Text>)}</View>
      {[...x.rows, ...(x.total ? [{ ...x.total, strong: true }] : [])].map((row, n) => <View key={n} style={[s.tr, { paddingVertical: 4.5 }, (row as Row).strong ? { fontWeight: 700, backgroundColor: "#f2f6f1" } : {}]} wrap={false}>{x.cols.map((c, i) => <Text key={c.key} style={{ flex: i === 0 ? 1.7 : 1, textAlign: isNum(c.kind) ? "right" : "left", paddingHorizontal: 2 }}>{(row as Row).strong && !(c.key in row) ? "" : show((row as Row)[c.key], c.kind)}</Text>)}</View>)}</View>)}
    <Foot left={`Prepared ${at}`} />
  </Page></Document>;
}
export const reportDoc = (p: { r: Report; biz: string; from: string; to: string; at: string }) => renderToBuffer(<ReportDoc {...p} />);

/** Shown to customers: names, sizes and prices only. Costs are never passed in. */
export type Catalogue = { biz: Row; logo?: { data: Buffer; format: "png" | "jpg" }; on: string; note?: string; lists: { key: string; name: string }[]; products: { name: string; about?: string | null; image?: { data: Buffer; format: "png" | "jpg" }; sizes: { label: string; prices: Record<string, number> }[] }[] };
function CatalogueDoc({ biz, logo, on, note, lists, products }: Catalogue) {
  return <Document title={`${biz.name} price list, ${on}`} author={biz.name}><Page size="A4" style={s.page}><View style={s.bar} fixed />
    <View style={[s.row, { alignItems: "center", marginBottom: 22, gap: 20 }]}><View style={{ flexDirection: "row", alignItems: "center", gap: 14, flex: 1 }}>{logo && <Image src={logo} style={{ maxHeight: 70, maxWidth: 120, objectFit: "contain" }} />}<View style={{ flex: 1 }}><Text style={{ fontSize: 17, fontWeight: 700, lineHeight: 1.25 }}>{biz.name}</Text>{biz.tagline && <Text style={s.soft}>{biz.tagline}</Text>}</View></View><View style={{ alignItems: "flex-end" }}><Text style={{ fontSize: 20, fontWeight: 700, lineHeight: 1.25, color: BEAN }}>Price list</Text><Text style={s.soft}>From {date(on)}</Text></View></View>
    {products.map((p) => <View key={p.name} wrap={false} style={{ flexDirection: "row", gap: 16, paddingVertical: 13, borderTopWidth: 0.7, borderTopColor: LINE }}>{p.image && <Image src={p.image} style={{ width: 104, height: 104, objectFit: "cover", borderRadius: 6 }} />}<View style={{ flex: 1 }}><Text style={{ fontSize: 13, fontWeight: 700, marginBottom: 6 }}>{p.name}</Text>
      <View style={[s.th, { paddingVertical: 4.5 }]}><Text style={{ flex: 1 }}>Size</Text>{lists.map((l) => <Text key={l.key} style={{ width: 96, textAlign: "right" }}>{l.name}</Text>)}</View>{p.sizes.map((z) => <View key={z.label} style={[s.tr, { paddingVertical: 4.5 }]}><Text style={{ flex: 1, fontWeight: 600 }}>{z.label}</Text>{lists.map((l) => <Text key={l.key} style={{ width: 96, textAlign: "right" }}>{z.prices[l.key] ? money(z.prices[l.key]) : "Ask us"}</Text>)}</View>)}</View></View>)}
    <View wrap={false} style={{ marginTop: 20, padding: 12, borderRadius: 4, backgroundColor: "#f2f6f1" }}><Text style={{ fontWeight: 700 }}>To order</Text><Text>{lines([biz.phone, biz.email, biz.website].filter(Boolean).join("   "), [biz.address, biz.city, biz.state].filter(Boolean).join(", "), note)}</Text></View>
    <Foot left={`${biz.name}, prices from ${date(on)}`} />
  </Page></Document>;
}
export const catalogueDoc = (p: Catalogue) => renderToBuffer(<CatalogueDoc {...p} />);
