"use client";
import { ArrowLeft, CloudOff, RefreshCw } from "lucide-react";
import { useCallback, useEffect, useState } from "react";
import { discard, enqueue, queued, readReference, saveReference, sync, type Queued } from "@/lib/offline";
import { dateTime } from "@/lib/format";
import { ActionForm } from "./forms";
import { BatchForm, SaleForm, type ItemOpt } from "./line-forms";
import { toast } from "./toast";

type Ref = {
  userId: string; name: string; permissions: string[]; savedAt: number;
  items: { id: string; name: string; item_type: string; unit: string }[]; stores: { id: string; name: string; is_default: boolean }[]; categories: { id: string; name: string; production: boolean }[]; departments: { id: string; name: string }[];
  customers: { id: string; name: string; phone: string | null; category: string }[]; prices: Record<string, Record<string, number>>; recipes?: Record<string, { item_id: string; quantity: number }[]>;
};
const FORMS = [{ k: "expense", label: "Submit an expense", perm: "expenses.submit" }, { k: "damage", label: "Report damaged stock", perm: "inventory.adjust" }, { k: "batch", label: "Start a production batch", perm: "production.manage" }, { k: "order", label: "Take a customer order", perm: "sales.manage" }];
const today = () => new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Lagos" }).format(new Date());
const opt = (r: { id: string; name: string }[]) => r.map((x) => ({ value: x.id, label: x.name }));

export function OfflineDesk() {
  const [ref, setRef] = useState<Ref | null | undefined>(undefined), [list, setList] = useState<Queued[]>([]), [online, setOnline] = useState(true), [form, setForm] = useState(""), [n, setN] = useState(0), [busy, setBusy] = useState(false);
  const load = useCallback(async () => { let r = (await readReference<Ref>().catch(() => undefined)) ?? null; if (!r && navigator.onLine) { r = await fetch("/api/reference").then((x) => (x.ok ? x.json() : null)).catch(() => null); if (r) await saveReference(r).catch(() => {}); } setRef(r); if (r) document.documentElement.dataset.user = r.userId; setList(r ? (await queued().catch(() => [])).filter((q) => q.userId === r.userId) : []); }, []);
  useEffect(() => {
    const net = () => setOnline(navigator.onLine), q = () => void load();
    net(); q();
    window.addEventListener("online", net); window.addEventListener("offline", net); window.addEventListener("oloyin-queue", q);
    return () => { window.removeEventListener("online", net); window.removeEventListener("offline", net); window.removeEventListener("oloyin-queue", q); };
  }, [load]);
  const flush = async (retry = false) => {
    if (!ref) return;
    setBusy(true);
    if (retry) for (const x of list.filter((i) => i.error)) await enqueue({ ...x, error: undefined });
    const r = await sync(ref.userId).catch(() => ({ sent: 0, failed: 0 }));
    setBusy(false); await load();
    toast(r.sent ? `${r.sent} ${r.sent === 1 ? "entry was" : "entries were"} sent.` : r.failed ? "Some entries need your attention." : "Nothing could be sent yet. You may need to sign in again.", !r.sent);
  };
  const done = () => { setForm(""); setN((x) => x + 1); };
  if (ref === undefined) return <main className="p-6 text-ink-2">Loading…</main>;
  const day = today(), may = FORMS.filter((f) => ref?.permissions.includes(f.perm));
  const stores = ref ? opt([...ref.stores].sort((a, b) => Number(b.is_default) - Number(a.is_default))) : [], items: ItemOpt[] = (ref?.items ?? []).map((i) => ({ value: i.id, label: i.name, type: i.item_type, unit_id: "", unit: i.unit, available: -1 })), prod = (ref?.categories ?? []).filter((c) => c.production).map((c) => c.id);
  return <main className="mx-auto max-w-3xl px-4 pt-6 pb-16">
    {/* A full load, not a client transition: the app itself cannot open until the network is back */}
    {/* eslint-disable-next-line @next/next/no-html-link-for-pages */}
    <a href="/" className="mb-4 inline-flex items-center gap-2 text-sm text-ink-2"><ArrowLeft className="size-4" aria-hidden />{online ? "Back to the app" : "Try opening the app again"}</a>
    <div className="mb-6 flex items-start gap-4"><CloudOff className="mt-1 size-7 shrink-0 text-mango-600" aria-hidden /><div><h1 className="text-2xl font-bold">{online ? "Offline entries" : "You are offline"}</h1><p className="mt-1 text-ink-2">{ref ? "You can still record the things below. They are kept on this phone and sent once, when the internet returns." : "Connect to the internet and sign in once on this phone. After that you can record work here without internet."}</p></div></div>
    {list.length > 0 && <section className="card mb-6"><div className="flex items-center justify-between gap-3 px-4 pt-4"><h2 className="font-semibold">Waiting to be sent</h2>{online && <button className="btn btn-primary" disabled={busy} onClick={() => flush(true)}><RefreshCw className={`size-4 ${busy ? "animate-spin" : ""}`} aria-hidden />Send now</button>}</div>
      <ul className="mt-3 divide-y border-t">{list.map((q) => <li key={q.key} className="px-4 py-3"><div className="flex items-start justify-between gap-3"><div><div className="font-medium">{q.label}{typeof q.payload.description === "string" ? `: ${q.payload.description}` : typeof q.payload.reason === "string" ? `: ${q.payload.reason}` : ""}</div><div className="text-sm text-ink-2">Saved {dateTime(new Date(q.createdAt).toISOString())}{q.files.length ? `, ${q.files.length} attached` : ""}</div></div><button className="btn btn-quiet px-2 text-sm" onClick={() => { if (confirm("Delete this entry from the phone? It has not been sent.")) void discard(q.key); }}>Delete</button></div>{q.error && <p className="mt-2 rounded bg-bad-bg px-3 py-2 text-sm text-bad">Not saved: {q.error}</p>}</li>)}</ul></section>}
    {ref && !form && (may.length ? <div className="grid gap-3 sm:grid-cols-2">{may.map((f) => <button key={f.k} className="min-h-16 rounded-xl bg-mango-400 px-5 text-left font-display text-lg font-semibold text-leaf-950 hover:bg-mango-500" onClick={() => setForm(f.k)}>{f.label}</button>)}</div> : <p className="card p-4 text-sm text-ink-2">Your role has no work that can be recorded without internet.</p>)}
    {ref && form && <section key={form + n}><div className="mb-4 flex items-center justify-between"><h2 className="text-lg font-bold">{FORMS.find((f) => f.k === form)?.label}</h2><button className="btn btn-quiet" onClick={() => setForm("")}>Close</button></div>
      {form === "expense" && <div className="card p-4 sm:p-5"><ActionForm action="expense_create" submit="Save expense" label="Expense" success="Expense submitted." onDone={done} fields={[{ name: "description", label: "What was it for?", required: true }, { name: "amount", label: "Amount", type: "money", required: true, half: true }, { name: "category_id", label: "Category", type: "select", options: opt(ref.categories), required: true, half: true }, ...(prod.length ? [{ name: "charged_to_production", label: "This cost is already in a production batch", type: "check" as const, value: true, showIf: { field: "category_id", in: prod } }] : []), { name: "expense_date", label: "Date", type: "date", value: day, required: true, half: true }, { name: "department_id", label: "Department", type: "select", options: opt(ref.departments), half: true }, { name: "payee", label: "Paid to" }, { name: "attachments", label: "Attach receipt", type: "files" }]} /></div>}
      {form === "damage" && <div className="card p-4 sm:p-5"><ActionForm action="adjustment_create" submit="Save report" label="Damaged stock" success="Stock change submitted." onDone={done} fields={[{ name: "item_id", label: "Item", type: "search", options: ref.items.map((i) => ({ value: i.id, label: i.name, hint: `Counted in ${i.unit}` })), required: true }, { name: "kind", label: "What happened?", type: "select", required: true, value: "damage", options: [{ value: "damage", label: "Damaged" }, { value: "expired", label: "Expired" }, { value: "decrease", label: "Missing or used up" }] }, { name: "quantity", label: "Quantity", type: "number", required: true, half: true }, { name: "warehouse_id", label: "Store", type: "select", options: stores, value: stores[0]?.value, required: true, half: true }, { name: "adjustment_date", label: "Date", type: "date", value: day, required: true }, { name: "reason", label: "Explain what happened", type: "textarea", required: true }, { name: "attachments", label: "Attach a photo", type: "files" }]} /></div>}
      {form === "batch" && <BatchForm items={items} recipes={ref.recipes ?? {}} stores={stores} people={[]} today={day} me={ref.userId} onQueued={done} />}
      {form === "order" && <SaleForm kind="order" customers={ref.customers.map((c) => ({ value: c.id, label: c.name, hint: c.phone ?? "", category: c.category }))} products={ref.items.filter((i) => i.item_type === "finished_good").map((i) => ({ value: i.id, label: i.name, unit: i.unit, available: -1, prices: ref.prices[i.id] ?? {} }))} stores={stores} today={day} canDiscount={false} canAddCustomer={false} onQueued={done} />}
    </section>}
    {ref && <p className="mt-8 text-sm text-ink-2">Lists saved for {ref.name}, {dateTime(new Date(ref.savedAt).toISOString())}. Stock and prices are checked again when an entry is sent.</p>}
  </main>;
}
