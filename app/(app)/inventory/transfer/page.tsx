import type { Metadata } from "next";
import { ItemLinesForm } from "@/components/line-forms";
import { PageHeader } from "@/components/ui";
import { itemOptions, storeOptions } from "@/lib/pickers";
import { requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Move stock" };
export default async function Page() { const me = await requireMe("inventory.adjust"), [items, stores] = await Promise.all([itemOptions((i) => i.on_hand > 0), storeOptions()]); return <><PageHeader title="Move stock between stores" back={{ href: "/inventory/adjustments", label: "Stock changes" }} /><div className="card max-w-2xl p-4 sm:p-5"><ItemLinesForm mode="transfer" items={items} stores={stores} today={me.today} /></div></>; }
