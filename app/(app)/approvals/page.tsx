import type { Metadata } from "next";
import { Decide } from "@/components/bits";
import { Badge, Card, DataTable, Empty, PageHeader } from "@/components/ui";
import { dateTime, money, words } from "@/lib/format";
import { rows } from "@/lib/list";
import { requireMe } from "@/lib/session";
import type { Row } from "@/lib/types";
import { Reject } from "./decisions";
export const metadata: Metadata = { title: "Approvals" };
export default async function Page() {
  const me = await requireMe("purchases.approve", "production.approve", "expenses.approve", "inventory.approve", "costs.approve"), list = await rows("v_approvals", {}, "created_at");
  const mine = (r: Row) => r.staff_id === me.id && !me.is_owner;
  return <><PageHeader title="Approvals" sub="Nothing reaches stock or the accounts until it is approved here." /><Card flush><DataTable rows={list} empty={<Empty title="All caught up">New requests from staff will appear here.</Empty>} cols={[
    { key: "title", label: "Request", m: "title", cell: (r) => <><a href={r.link} className="font-semibold hover:underline">{r.title}</a><span className="block text-sm font-normal text-ink-2">{r.ref}</span></> }, { key: "kind", label: "Type", cell: (r) => <Badge s="kind" label={{ job: "Finished work", write_down: "Write-down" }[r.kind as string] ?? words(r.kind)} /> }, { key: "staff", label: "From" }, { key: "created_at", label: "Sent", cell: (r) => dateTime(r.created_at) }, { key: "amount", label: "Amount", num: true, m: "side", cell: (r) => (r.amount === null ? "" : money(r.amount)) },
    { key: "act", label: "Decision", cell: (r) => mine(r) ? <span className="text-sm text-ink-2">Someone else must approve yours</span> : r.kind === "adjustment" ? <span className="flex flex-wrap gap-2"><Decide action="adjustment_decide" id={r.id} /></span> : r.kind === "expense" ? <Reject id={r.id} /> : r.kind === "packing" ? <span className="flex flex-wrap gap-2"><Decide action="packing_decide" id={r.id} /></span> : r.kind === "write_down" ? <span className="flex flex-wrap gap-2"><Decide action="writedown_decide" id={r.id} /></span> : r.kind === "purchase" ? <span className="flex flex-wrap gap-2"><Decide action="purchase_decide" id={r.id} /></span> : <a href={r.link} className="btn btn-primary">Review</a> }]} /></Card></>;
}
