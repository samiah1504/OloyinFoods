import { Download } from "lucide-react";
import type { Metadata } from "next";
import { Empty, PageHeader } from "@/components/ui";
import { catalogueData } from "@/lib/catalogue";
import { money } from "@/lib/format";
import { requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Price list" };
export default async function Page() {
  const me = await requireMe("pricing.view", "pricing.manage"), { products, lists } = await catalogueData(), used = lists.filter((l) => products.some((p) => p.sizes.some((z) => z.prices[l.key])));
  return <><PageHeader title="Price list for customers" sub="A PDF to print or send on WhatsApp. It always uses today's prices and never shows what anything cost you." back={{ href: "/pricing", label: "Prices" }} />
    {products.length ? <form action="/api/catalogue" method="get" target="_blank" className="space-y-5"><section className="card p-4 sm:p-5"><h2 className="mb-3 text-base font-semibold">Which prices?</h2><div className="flex flex-wrap gap-x-6 gap-y-1">{used.map((l) => <label key={l.key} className="flex min-h-11 items-center gap-3 font-medium"><input type="checkbox" name="list" value={l.key} defaultChecked={l.key === "retail" || used.length === 1} className="size-5 accent-mango-600" />{l.name}</label>)}</div></section>
      <section className="card p-4 sm:p-5"><h2 className="mb-1 text-base font-semibold">Which products?</h2><ul className="divide-y">{products.map((p) => <li key={p.id}><label className="flex min-h-14 items-center gap-3 py-2"><input type="checkbox" name="product" value={p.id} defaultChecked className="size-5 shrink-0 accent-mango-600" /><span><span className="block font-medium">{p.name}</span><span className="num block text-sm text-ink-2">{p.sizes.map((z) => `${z.label}${z.prices.retail ? ` ${money(z.prices.retail)}` : ""}`).join(", ")}{p.image_path ? "" : ". No picture yet"}</span></span></label></li>)}</ul></section>
      <section className="card grid gap-4 p-4 sm:grid-cols-2 sm:p-5"><label className="text-sm font-medium">Date on the list<input type="date" name="on" defaultValue={me.today} required className="input mt-1.5" /></label><label className="text-sm font-medium">Message at the bottom<input name="note" maxLength={200} placeholder="Delivery across Ibadan on Fridays" className="input mt-1.5" /></label></section>
      <div className="flex flex-wrap gap-2"><button className="btn btn-primary">Open the price list</button><button name="download" value="1" className="btn btn-plain"><Download className="size-4" aria-hidden />Download</button></div></form>
    : <div className="card"><Empty title="No prices to show yet">Set a price for at least one pack size first.</Empty></div>}</>;
}
