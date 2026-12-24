import type { Metadata } from "next";
import Link from "next/link";
import { Icon } from "@/components/icons";
import { InstallCard } from "@/components/pwa";
import { Badge, Card, Notice } from "@/components/ui";
import { date } from "@/lib/format";
import { rows } from "@/lib/list";
import { visibleNav } from "@/lib/nav";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Home" };

const START = [
  { href: "/production/new", label: "Start a batch", icon: "factory", perm: "production.manage" }, { href: "/purchases?status=approved", label: "Receive a delivery", icon: "truck", perm: "purchases.receive" }, { href: "/purchases/new", label: "Record a purchase", icon: "cart", perm: "purchases.create" },
  { href: "/orders/new", label: "New order", icon: "bag", perm: "sales.manage" }, { href: "/orders?status=ready", label: "Dispatch orders", icon: "truck", perm: "sales.dispatch" }, { href: "/inventory/adjustments?new=1", label: "Report damaged stock", icon: "box", perm: "inventory.adjust" }, { href: "/expenses/new", label: "Submit an expense", icon: "wallet", perm: "expenses.submit" },
];
/** Factory staff start here: a few large buttons and the work that is waiting. */
export default async function Home({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe(), sp = await searchParams;
  const start = START.filter((s) => can(me, s.perm)).slice(0, 4), more = visibleNav(me.permissions).flatMap((g) => g.items).filter((i) => i.task);
  const [batches, orders, deliveries] = await Promise.all([can(me, "production.manage") ? rows("v_batches", { status: ["draft", "in_progress"] }, "production_date", false, 5) : [], can(me, "sales.dispatch") ? rows("v_orders", { status: ["confirmed", "processing", "ready", "partially_dispatched"] }, "order_date", true, 5) : [], can(me, "purchases.receive") ? rows("v_purchases", { status: ["approved", "partially_received"] }, "purchase_date", true, 5) : []]);
  const work = [...batches.map((b) => ({ id: b.id, href: `/production/${b.id}`, t: b.products, s: `${b.batch_number}, ${date(b.production_date)}`, b: b.status })), ...orders.map((o) => ({ id: o.id, href: `/orders/${o.id}`, t: `Order for ${o.customer}`, s: `${o.order_no}, ${date(o.order_date)}`, b: o.status })), ...deliveries.map((p) => ({ id: p.id, href: `/purchases/${p.id}`, t: `Delivery from ${p.supplier}`, s: `${p.purchase_no}: ${p.items}`, b: p.status }))];
  return <>
    <InstallCard />{sp.denied && <Notice tone="bad">You do not have access to that page. Ask the owner if you need it.</Notice>}
    <h1 className="text-2xl font-bold">Hello, {me.full_name.split(" ")[0]}</h1><p className="mt-1 mb-5 text-ink-2">What are you doing now?</p>
    <div className="mb-6 grid gap-3 sm:grid-cols-2">{start.map((s) => <Link key={s.href} href={s.href} className="flex min-h-20 items-center gap-4 rounded-xl bg-honey-400 px-5 font-display text-lg font-semibold text-bean-950 hover:bg-honey-500"><Icon name={s.icon} className="size-7" />{s.label}</Link>)}</div>
    {work.length > 0 && <Card title="Waiting for you" flush className="mb-6"><ul className="divide-y border-t">{work.map((w) => <li key={w.id}><Link href={w.href} className="flex min-h-16 items-center justify-between gap-3 px-4 py-3 hover:bg-ground/70 sm:px-5"><span className="min-w-0"><span className="block truncate font-medium">{w.t}</span><span className="block truncate text-sm text-ink-2">{w.s}</span></span><Badge s={w.b} label={w.b === "approved" ? "To receive" : w.b === "draft" ? "Issue materials" : undefined} /></Link></li>)}</ul></Card>}
    <div className="grid gap-x-6 sm:grid-cols-2">{more.map((i) => <Link key={i.href} href={i.href} className="flex min-h-14 items-center gap-4 border-b font-medium hover:text-honey-600"><Icon name={i.icon} className="size-5.5 text-bean-700" />{i.task}</Link>)}</div>
  </>;
}
