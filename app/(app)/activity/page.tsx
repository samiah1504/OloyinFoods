import type { Metadata } from "next";
import { Filters } from "@/components/filters";
import { Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { dateTime, words } from "@/lib/format";
import { list, rows } from "@/lib/list";
import { requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Activity log" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  await requireMe("audit.view"); const sp = await searchParams, [r, people] = await Promise.all([list("v_audit", sp, { search: ["summary"], filters: ["user_id", "entity_type"], order: "id", dateCol: "created_at", size: 50 }), rows("v_people", {}, "full_name")]);
  return <><PageHeader title="Activity log" sub="Who did what, and when. Nobody can edit or delete this." /><Card flush><Filters search="Search activity" dates selects={[{ name: "user_id", label: "Staff", options: people.filter((p) => p.profile_id).map((p) => ({ value: p.profile_id, label: p.full_name })) }, { name: "entity_type", label: "Area", options: [["purchases", "Purchases"], ["production_batches", "Production"], ["stock_adjustments", "Stock changes"], ["sales_orders", "Orders"], ["invoices", "Invoices"], ["customer_payments", "Payments"], ["expenses", "Expenses"], ["assets", "Equipment"], ["financial_transactions", "Accounts"], ["staff", "Staff"], ["roles", "Roles"], ["businesses", "Settings"]].map(([value, label]) => ({ value, label })) }]} /><DataTable rows={r.rows} empty={<Empty title="Nothing found" />} cols={[{ key: "summary", label: "What happened" }, { key: "staff", label: "Who", cell: (x) => x.staff ?? "System" }, { key: "entity_type", label: "Area", cell: (x) => words(x.entity_type) }, { key: "created_at", label: "When", cell: (x) => dateTime(x.created_at) }]} /><Pager {...r} sp={sp} /></Card></>;
}
