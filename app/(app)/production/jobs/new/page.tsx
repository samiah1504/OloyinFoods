import type { Metadata } from "next";
import Link from "next/link";
import { RunForm } from "@/components/factory-forms";
import { Icon } from "@/components/icons";
import { Empty, PageHeader } from "@/components/ui";
import { qty } from "@/lib/format";
import { one, rows } from "@/lib/list";
import { factoryOptions, storeOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
import type { Row, SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Start production" };
const Tile = ({ href, name, what, sub, icon }: { href: string; name: string; what: string; sub?: string; icon: string }) => <Link href={href} className="card flex min-h-24 items-center gap-4 p-4 transition-colors hover:border-mango-500"><span className="grid size-12 shrink-0 place-items-center rounded-lg bg-mango-100 text-leaf-800"><Icon name={icon} className="size-6" /></span><span className="min-w-0"><span className="block font-display text-lg font-semibold">{name}</span><span className="block text-sm">{what}</span>{sub && <span className="block text-sm text-ink-2">{sub}</span>}</span></Link>;
/** First the product, then only the questions that product needs. */
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("production.manage", "inventory.adjust"), sp = await searchParams, [products, lots] = await Promise.all([rows("v_products", { is_active: true }, "name"), rows("v_raw_lots", {}, "received_on", true, 2000)]);
  const stage = one(sp.stage), p = products.find((x) => x.stages.length && (x.id === one(sp.product) || (stage && x.stages.some((s: Row) => s.id === stage))));
  if (p) {
    const ids = p.stages.map((s: Row) => s.id as string), [o, stores, past, units, conv] = await Promise.all([factoryOptions(), storeOptions(), rows("v_runs", { stage_id: ids }, "created_at", true, 200), rows("units"), rows("item_unit_conversions", { item_id: [...new Set(p.stages.flatMap((s: Row) => s.inputs))] as string[] })]), bag = units.find((u) => /^bags?$/i.test(u.code) || /^bag/i.test(u.name))?.id;
    const counted = Object.fromEntries(past.filter((r) => r.bag_size).map((r) => [r.stage_id, Number(r.bag_size)])), items = Object.fromEntries(conv.filter((c) => c.unit_id === bag).map((c) => [c.item_id, Number(c.factor)]));
    return <><PageHeader title={p.name} sub="Today's batch: how much, and who does it." back={{ href: "/production/jobs/new", label: "Start production" }} /><RunForm key={p.id} product={p} stage={stage || undefined} sizes={{ counted, items }} lots={lots} workers={o.workers} machines={o.machines} mats={o.mats} stores={stores} today={me.today} /></>;
  }
  const have = (ids: string[]) => { const l = lots.filter((x) => ids.includes(x.item_id)); return l.length ? `${qty(l.filter((x) => x.item_id === l[0].item_id).reduce((t, x) => t + Number(x.available), 0), l[0].unit)} of ${String(l[0].item).toLowerCase()} in store` : "No material in store"; };
  return <><PageHeader title="Start production" sub="What are you making today?" back={{ href: "/production", label: "Production" }} />
    {products.length ? <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">{products.map((x) => x.stages.length ? <Tile key={x.id} href={`/production/jobs/new?product=${x.id}`} name={x.name} what={x.stages.map((s: Row) => s.name).join(", then ")} sub={have(x.stages[0].inputs)} icon="factory" /> : can(me, "production.manage") && <Tile key={x.id} href={`/packing/new?product=${x.id}`} name={x.name} what={`Straight to packing: ${String(x.packing_type ?? "packing").toLowerCase()}`} sub={have([x.base_item_id])} icon="package" />)}
      {can(me, "production.manage") && <Tile href="/production/new" name="A recipe" what="Mixes several materials in one go" icon="clipboard" />}</div>
      : <div className="card"><Empty title="No products set up yet">{can(me, "production.setup") ? <Link href="/production/setup/new" className="btn btn-primary mt-3">Set up a product</Link> : "Ask the owner to set up products and stages."}</Empty></div>}
    {products.length > 0 && can(me, "production.setup") && <p className="mt-5 text-sm">Making something that is not here? <Link className="link" href="/production/setup/new">Add the product</Link></p>}</>;
}
