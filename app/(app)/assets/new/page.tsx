import type { Metadata } from "next";
import { ActionForm } from "@/components/forms";
import { PageHeader } from "@/components/ui";
import { requireMe } from "@/lib/session";
import { assetFields } from "../fields";
import { assetOptions } from "../options";
export const metadata: Metadata = { title: "Add equipment" };
export default async function Page() { const me = await requireMe("assets.manage"); return <><PageHeader title="Add equipment" sub="If you buy it from a supplier on credit, record it as a purchase instead and it is added here when it arrives." back={{ href: "/assets", label: "Equipment" }} /><div className="card max-w-2xl p-4 sm:p-5"><ActionForm action="asset_save" fields={assetFields(await assetOptions(me.today))} submit="Add equipment" success="Equipment added." to="/assets/{id}" /></div></>; }
