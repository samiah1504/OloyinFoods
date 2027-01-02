import type { Metadata } from "next";
import Link from "next/link";
import { ProcessButton } from "@/components/factory-forms";
import { Badge, Card, DataTable, Empty, PageHeader } from "@/components/ui";
import { rows } from "@/lib/list";
import { requireMe } from "@/lib/session";
import type { Row } from "@/lib/types";
export const metadata: Metadata = { title: "Products and stages" };
export default async function Page() {
  await requireMe("production.setup"); const [products, types] = await Promise.all([rows("v_products", {}, "name"), rows("process_types", {}, "sort")]);
  const asks = (t: Row) => [t.one_at_a_time && "one bag at a time", t.needs_worker && !t.one_at_a_time && "worker", t.needs_equipment && "machine", t.records_loss && "waste", t.uses_consumables && "oil and seasoning", ...(t.fields as Row[]).map((f) => f.label.toLowerCase())].filter(Boolean).join(", ");
  return <><PageHeader title="Products and stages" sub="What you make, what it is made from, and the steps it goes through." back={{ href: "/production", label: "Production" }} actions={<Link href="/production/setup/new" className="btn btn-primary">New product</Link>} />
    <Card flush className="mb-6"><DataTable rows={products} href={(p) => `/production/setup/${p.id}`} empty={<Empty title="No products yet">Add one, for example picked beans or palm oil.</Empty>} cols={[{ key: "name", label: "Product", m: "title", cell: (p) => <>{p.name} {!p.is_active && <Badge s="inactive" />}</> }, { key: "raw_item", label: "Made from" }, { key: "stages", label: "Stages", cell: (p) => [...p.stages.map((s: Row) => s.name), p.packing_type ?? "Packaging"].join(" → ") }, { key: "packs", label: "Pack sizes", cell: (p) => p.packs.filter((k: Row) => k.is_active).map((k: Row) => `${Number(k.quantity)}${p.unit}`).join(", ") || "None yet" }]} /></Card>
    <Card title="Kinds of work" flush action={<ProcessButton />}><DataTable rows={types} cols={[{ key: "name", label: "Name", m: "title", cell: (t) => <>{t.name} {!t.is_active && <Badge s="inactive" />}</> }, { key: "kind", label: "Used for", cell: (t) => (t.kind === "packing" ? "Packing" : "Working on material") }, { key: "asks", label: "Asks for", cell: (t) => ((a) => a[0].toUpperCase() + a.slice(1))(asks(t) || "output only") }, { key: "act", label: "", cell: (t) => <ProcessButton type={t} /> }]} /></Card></>;
}
