import type { Metadata } from "next";
import Link from "next/link";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { date, qty } from "@/lib/format";
import { list, rows } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Packing" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("production.view", "production.manage", "inventory.view"), sp = await searchParams, [r, products] = await Promise.all([list("v_packing", sp, { search: ["session_no", "product", "source_lot", "worker"], filters: ["product_id", "status", "kind"], order: "created_at", dateCol: "pack_date" }), rows("v_products", {}, "name")]), act = can(me, "production.manage", "inventory.adjust");
  return <><PageHeader title="Packing" sub="Every time bulk stock went into packs, and packs opened to make other sizes." actions={act && <><Link href="/packing/new?kind=repack" className="btn btn-plain">Repack</Link><Link href="/packing/new" className="btn btn-primary">Pack stock</Link></>} />
    <Card flush><Filters search="Search number, batch or worker" dates selects={[{ name: "product_id", label: "Product", options: products.map((p) => ({ value: p.id, label: p.name })) }, { name: "status", label: "Status", options: [["submitted", "Waiting for approval"], ["completed", "Completed"], ["reversed", "Reversed"], ["rejected", "Rejected"]].map(([value, label]) => ({ value, label })) }, { name: "kind", label: "Type", options: [{ value: "pack", label: "Packing" }, { value: "repack", label: "Repacking" }] }]} />
      <DataTable rows={r.rows} href={(x) => `/packing/${x.id}`} empty={<Empty title="No packing yet">Record it each time you pack. You can pack one batch over many days.</Empty>} cols={[{ key: "product", label: "Product", m: "title", cell: (x) => <>{x.product}<span className="block text-sm font-normal text-ink-2">{x.summary}</span></> }, { key: "session_no", label: "Number" }, { key: "pack_date", label: "Date", cell: (x) => date(x.pack_date) }, { key: "source_lot", label: "From batch", cell: (x) => x.source_lot ?? "–" }, { key: "worker", label: "Packed by", cell: (x) => x.worker ?? "–" }, { key: "material_qty", label: "Used", num: true, m: "side", cell: (x) => qty(x.material_qty, x.unit) }, { key: "remaining_after", label: "Left", num: true, cell: (x) => qty(x.remaining_after, x.unit) }, { key: "status", label: "Status", cell: (x) => <span className="inline-flex gap-1"><Badge s={x.status} />{x.kind === "repack" && <Badge s="kind" label="Repacked" />}</span> }]} /><Pager {...r} sp={sp} /></Card></>;
}
