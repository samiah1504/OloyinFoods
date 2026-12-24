import type { Metadata } from "next";
import { PrefsForm } from "@/components/admin-forms";
import { RunButton } from "@/components/forms";
import { Card, Empty, PageHeader, Pager } from "@/components/ui";
import { dateTime } from "@/lib/format";
import { list, rows } from "@/lib/list";
import { requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
import { NoteLink } from "./note-link";
export const metadata: Metadata = { title: "Notifications" };
const TYPES = [["pending_approval", "Approvals and decisions"], ["new_purchase", "Purchases and deliveries"], ["new_expense", "Expenses"], ["low_inventory", "Low, expiring or finished stock"], ["stock_discrepancy", "Stock count differences"], ["production_completed", "Production completed"], ["high_wastage", "High production loss"], ["cost_increase", "Product cost increases"], ["new_order", "Orders"], ["payment_received", "Payments received"], ["overdue_invoice", "Overdue invoices"], ["equipment_maintenance", "Equipment maintenance"], ["monthly_report", "Monthly report ready"]].map(([value, label]) => ({ value, label }));
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe(), sp = await searchParams, [r, prefs] = await Promise.all([list("notifications", sp, { order: "created_at" }), rows("notification_preferences", { enabled: false })]);
  return <><PageHeader title="Notifications" actions={me.unread > 0 && <RunButton action="notifications_read" payload={{}}>Mark all as read</RunButton>} /><div className="grid gap-5 lg:grid-cols-[2fr_1fr]"><Card flush className="self-start">{r.rows.length ? <ul className="-mt-2 divide-y">{r.rows.map((n) => <li key={n.id}><NoteLink id={n.id} href={n.link ?? "/notifications"} unread={!n.read_at}><span className={`block ${n.read_at ? "" : "font-semibold"}`}>{n.title}</span>{n.body && <span className="block text-sm text-ink-2">{n.body}</span>}<span className="mt-0.5 block text-sm text-ink-2">{dateTime(n.created_at)}</span></NoteLink></li>)}</ul> : <Empty title="No notifications yet" />}<Pager {...r} sp={sp} /></Card><Card title="Tell me about" className="self-start"><PrefsForm types={TYPES} off={prefs.map((p) => p.type)} /></Card></div></>;
}
