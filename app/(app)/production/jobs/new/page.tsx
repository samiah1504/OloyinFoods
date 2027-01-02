import type { Metadata } from "next";
import Link from "next/link";
import { JobForm } from "@/components/factory-forms";
import { Empty, PageHeader } from "@/components/ui";
import { one, rows } from "@/lib/list";
import { factoryOptions, storeOptions } from "@/lib/pickers";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Give out a bag" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("production.manage", "inventory.adjust"), sp = await searchParams, [products, lots, o, stores] = await Promise.all([rows("v_products", { is_active: true }, "name"), rows("v_raw_lots", {}, "received_on", true, 2000), factoryOptions(), storeOptions()]), staged = products.filter((p) => p.stages.length);
  return <><PageHeader title="Give out a bag" sub="Or start any other stage of work, like grinding or frying." back={{ href: "/production", label: "Production" }} />
    {staged.length ? <JobForm products={staged} lots={lots} workers={o.workers} machines={o.machines} mats={o.mats} stores={stores} today={me.today} stage={one(sp.stage) || undefined} /> : <div className="card"><Empty title="No product has stages yet">{can(me, "production.setup") ? <Link href="/production/setup/new" className="btn btn-primary mt-3">Set up a product</Link> : "Ask the owner to set up products and stages."}</Empty></div>}</>;
}
