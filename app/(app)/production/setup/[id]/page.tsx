import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { Badge, PageHeader } from "@/components/ui";
import { row } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import { ProductEditor } from "../load";
export const metadata: Metadata = { title: "Product" };
export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireMe("production.setup"), p = await row("v_products", (await params).id); if (!p) notFound();
  return <><PageHeader title={p.name} badge={!p.is_active && <Badge s="inactive" />} sub={`Made from ${p.raw_item}. What is packed: ${p.base_item}.`} back={{ href: "/production/setup", label: "Products and stages" }} actions={can(me, "pricing.manage", "pricing.view") && <Link href={`/pricing/${p.id}`} className="btn btn-plain">Pack sizes and prices</Link>} /><ProductEditor key={JSON.stringify(p.stages)} product={p} /></>;
}
