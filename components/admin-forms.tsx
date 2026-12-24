"use client";
import { useRouter } from "next/navigation";
import { useRef, useState } from "react";
import { browserDb } from "@/lib/supabase/client";
import type { Option, Row } from "@/lib/types";
import { useAction } from "@/lib/use-action";
import { toast } from "./toast";
import { ErrorText, Field, NumberInput, Submit } from "./forms";

type Perm = { code: string; module: string; label: string };
const byModule = (p: Perm[]) => Object.entries(p.reduce<Record<string, Perm[]>>((a, x) => { (a[x.module] ??= []).push(x); return a; }, {}));

export function StaffForm({ staff, roles, departments, canRole, today }: { staff?: Row; roles: Option[]; departments: Option[]; canRole: boolean; today: string }) {
  const [v, setV] = useState<Record<string, string>>(() => Object.fromEntries(["full_name", "phone", "email", "job_title", "department_id", "date_hired", "address", "emergency_contact", "notes", "role_id"].map((k) => [k, staff?.[k] ?? (k === "date_hired" ? today : "")])));
  const [login, setLogin] = useState(!staff), [pw, setPw] = useState(""), [active, setActive] = useState(staff?.is_active ?? true), [busy, setBusy] = useState(false), [error, setError] = useState(""), key = useRef(""), router = useRouter(), has = Boolean(staff?.profile_id);
  const f = (k: string, label: string, o: { type?: string; req?: boolean; opts?: Option[]; hint?: string } = {}) => <Field label={label} required={o.req} hint={o.hint}>{(id) => o.opts ? <select id={id} className="input" required={o.req} value={v[k]} onChange={(e) => setV({ ...v, [k]: e.target.value })}><option value="">Choose…</option>{o.opts.map((x) => <option key={x.value} value={x.value}>{x.label}</option>)}</select> : <input id={id} type={o.type ?? "text"} className="input" required={o.req} value={v[k]} onChange={(e) => setV({ ...v, [k]: e.target.value })} />}</Field>;
  return <form className="card grid gap-4 p-4 sm:grid-cols-2 sm:p-5" onSubmit={async (e) => {
    e.preventDefault(); setBusy(true); setError(""); key.current ||= crypto.randomUUID();
    const make = login && !has;
    try {
      const r = await fetch("/api/staff", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ mode: "save", key: key.current, email: make ? v.email : "", password: make ? pw : undefined, payload: { ...v, role_id: make || has ? v.role_id : "", id: staff?.id ?? "", is_active: active } }) }), d = await r.json();
      key.current = ""; if (!d.ok) setError(d.error); else { toast(staff ? "Staff record saved." : "Staff member added."); router.push(`/staff/${d.data.id}`); router.refresh(); }
    } catch { setError("No internet connection. Nothing was saved."); } finally { setBusy(false); }
  }}>
    {f("full_name", "Full name", { req: true })}{f("job_title", "Job title")}{f("phone", "Phone", { type: "tel" })}{f("department_id", "Department", { opts: departments })}{f("date_hired", "Date hired", { type: "date" })}{f("emergency_contact", "Emergency contact")}{f("address", "Home address")}{f("notes", "Notes")}
    {!has && <label className="flex items-start gap-3 text-sm sm:col-span-2"><input type="checkbox" className="mt-0.5 size-5 accent-honey-600" checked={login} onChange={(e) => setLogin(e.target.checked)} /><span><b className="font-medium">Give this person a login</b><span className="block text-ink-2">Leave this off for staff who do not use the app.</span></span></label>}
    {!has && login && <>{f("email", "Login email", { type: "email", req: true })}<Field label="First password" required hint="At least 8 characters. Ask them to change it after signing in.">{(id) => <input id={id} className="input" minLength={8} required autoComplete="off" value={pw} onChange={(e) => setPw(e.target.value)} />}</Field></>}
    {((!has && login) || (has && canRole)) && f("role_id", "Role", { req: true, opts: roles, hint: "The role decides which parts of the app they can open." })}
    {staff && <label className="flex items-start gap-3 text-sm sm:col-span-2"><input type="checkbox" className="mt-0.5 size-5 accent-honey-600" checked={active} onChange={(e) => setActive(e.target.checked)} /><span><b className="font-medium">Active</b><span className="block text-ink-2">Turning this off blocks their login straight away. Their past records stay.</span></span></label>}
    <div className="space-y-3 sm:col-span-2"><ErrorText>{error}</ErrorText><Submit busy={busy}>{staff ? "Save changes" : "Add staff member"}</Submit></div>
  </form>;
}
export function PasswordReset({ staffId }: { staffId: string }) {
  const [pw, setPw] = useState(""), [busy, setBusy] = useState(false), [error, setError] = useState("");
  return <form className="space-y-3" onSubmit={async (e) => { e.preventDefault(); setBusy(true); setError(""); try { const d = await (await fetch("/api/staff", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ mode: "password", key: crypto.randomUUID(), payload: { id: staffId }, password: pw }) })).json(); if (d.ok) { setPw(""); toast("Password changed."); } else setError(d.error); } catch { setError("No internet connection."); } setBusy(false); }}><Field label="New password" required hint="Tell them in person or by phone.">{(id) => <input id={id} className="input" minLength={8} required autoComplete="off" value={pw} onChange={(e) => setPw(e.target.value)} />}</Field><ErrorText>{error}</ErrorText><Submit busy={busy} className="btn-plain">Change password</Submit></form>;
}
export function ChangeMyPassword() {
  const [pw, setPw] = useState(""), [busy, setBusy] = useState(false), [error, setError] = useState("");
  return <form className="space-y-3" onSubmit={async (e) => { e.preventDefault(); setBusy(true); setError(""); const { error: x } = await browserDb().auth.updateUser({ password: pw }); if (x) setError(x.message); else { setPw(""); toast("Password changed."); } setBusy(false); }}><Field label="New password" required hint="At least 8 characters.">{(id) => <input id={id} type="password" autoComplete="new-password" className="input" minLength={8} required value={pw} onChange={(e) => setPw(e.target.value)} />}</Field><ErrorText>{error}</ErrorText><Submit busy={busy} className="btn-plain">Change password</Submit></form>;
}

export function RoleEditor({ role, perms, granted }: { role?: Row; perms: Perm[]; granted: string[] }) {
  const [on, setOn] = useState(new Set(granted)), [name, setName] = useState(role?.name ?? ""), [desc, setDesc] = useState(role?.description ?? ""), { run, busy, error } = useAction("role_save"), router = useRouter();
  const flip = (c: string) => setOn((s) => { const x = new Set(s); if (x.has(c)) x.delete(c); else x.add(c); return x; });
  return <form className="space-y-5" onSubmit={(e) => { e.preventDefault(); void run({ id: role?.id ?? "", name, description: desc, permissions: [...on] }, { success: "Role saved.", onDone: () => router.push("/staff/roles") }); }}>
    <div className="card grid gap-4 p-4 sm:grid-cols-2 sm:p-5"><Field label="Role name" required>{(id) => <input id={id} className="input" required value={name} onChange={(e) => setName(e.target.value)} />}</Field><Field label="Description">{(id) => <input id={id} className="input" value={desc} onChange={(e) => setDesc(e.target.value)} />}</Field></div>
    <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">{byModule(perms).map(([m, list]) => <fieldset key={m} className="card p-4"><legend className="float-left mb-2 w-full font-display font-semibold">{m}</legend><div className="clear-both">{list.map((p) => <label key={p.code} className="flex min-h-10 items-center gap-3 text-sm"><input type="checkbox" className="size-5 accent-honey-600" checked={on.has(p.code)} onChange={() => flip(p.code)} />{p.label}</label>)}</div></fieldset>)}</div>
    <ErrorText>{error?.message}</ErrorText><Submit busy={busy}>Save role</Submit>
  </form>;
}
export function AccessEditor({ userId, perms, role, overrides }: { userId: string; perms: Perm[]; role: string[]; overrides: Record<string, boolean> }) {
  const [o, setO] = useState<Record<string, string>>(Object.fromEntries(perms.map((p) => [p.code, p.code in overrides ? (overrides[p.code] ? "yes" : "no") : ""]))), { run, busy, error } = useAction("staff_access");
  return <form className="space-y-4" onSubmit={(e) => { e.preventDefault(); void run({ user_id: userId, overrides: Object.fromEntries(Object.entries(o).filter(([, v]) => v).map(([k, v]) => [k, v === "yes"])) }, { success: "Access saved." }); }}>
    {byModule(perms).map(([m, list]) => <details key={m} className="rounded-md border px-3 py-2" open={list.some((p) => o[p.code])}><summary className="py-1 text-sm font-semibold">{m}</summary>{list.map((p) => <label key={p.code} className="flex items-center justify-between gap-3 border-t py-2 text-sm first-of-type:border-0"><span>{p.label}</span><select className="input h-10 w-44" value={o[p.code]} onChange={(e) => setO({ ...o, [p.code]: e.target.value })}><option value="">From role ({role.includes(p.code) ? "yes" : "no"})</option><option value="yes">Always allow</option><option value="no">Never allow</option></select></label>)}</details>)}
    <ErrorText>{error?.message}</ErrorText><Submit busy={busy} className="btn-plain">Save access</Submit>
  </form>;
}

const DOC: Record<string, string> = { invoice: "Invoice", quotation: "Quotation", order: "Order", purchase: "Purchase", batch: "Production batch", customer_payment: "Payment receipt", delivery: "Delivery note", expense: "Expense", receipt: "Goods received", supplier_payment: "Supplier payment", credit: "Credit note", adjustment: "Stock adjustment", transfer: "Transfer", count: "Stock count", asset: "Asset", customer: "Customer", staff: "Staff" };
type G = { key: string; label: string; type?: "text" | "num" | "check" | "money" | "area"; hint?: string };
export function SettingsForm({ business, groups, sequences }: { business: Row; groups: { title: string; sub?: string; fields: G[] }[]; sequences?: Row[] }) {
  const [v, setV] = useState<Record<string, string | boolean>>(Object.fromEntries(groups.flatMap((g) => g.fields).map((f) => [f.key, f.type === "check" ? Boolean(business[f.key]) : String(business[f.key] ?? "")])));
  const [seq, setSeq] = useState((sequences ?? []).map((s) => ({ doc_type: s.doc_type as string, prefix: s.prefix as string, next_number: String(s.next_number), padding: String(s.padding) }))), { run, busy, error } = useAction("settings_save"), fields = groups.flatMap((g) => g.fields);
  return <form className="space-y-5" onSubmit={(e) => { e.preventDefault(); void run({ ...Object.fromEntries(fields.map((f) => [f.key, f.type === "num" || f.type === "money" ? Number(v[f.key] || 0) : v[f.key]])), ...(sequences ? { sequences: seq.map((s) => ({ ...s, next_number: Number(s.next_number), padding: Number(s.padding) })) } : {}) }, { success: "Settings saved." }); }}>
    {groups.map((g) => <section key={g.title} className="card p-4 sm:p-5"><h2 className="text-base font-semibold">{g.title}</h2>{g.sub && <p className="mt-0.5 text-sm text-ink-2">{g.sub}</p>}<div className="mt-4 grid gap-4 sm:grid-cols-2">{g.fields.map((f) => f.type === "check" ? <label key={f.key} className="flex items-start gap-3 text-sm sm:col-span-2"><input type="checkbox" className="mt-0.5 size-5 accent-honey-600" checked={Boolean(v[f.key])} onChange={(e) => setV({ ...v, [f.key]: e.target.checked })} /><span><b className="font-medium">{f.label}</b>{f.hint && <span className="block text-ink-2">{f.hint}</span>}</span></label> : <Field key={f.key} label={f.label} hint={f.hint} required={f.key === "name" || f.type === "num"} className={f.type === "area" ? "sm:col-span-2" : ""}>{(id) => f.type === "num" || f.type === "money" ? <NumberInput id={id} money={f.type === "money"} value={String(v[f.key])} onChange={(x) => setV({ ...v, [f.key]: x })} /> : f.type === "area" ? <textarea id={id} className="input" value={String(v[f.key])} onChange={(e) => setV({ ...v, [f.key]: e.target.value })} /> : <input id={id} className="input" required={f.key === "name"} value={String(v[f.key])} onChange={(e) => setV({ ...v, [f.key]: e.target.value })} />}</Field>)}</div></section>)}
    {sequences && <section className="card p-4 sm:p-5"><h2 className="text-base font-semibold">Document numbers</h2><p className="mt-0.5 text-sm text-ink-2">Numbers can move forward but never back, so no two documents share one.</p><ul className="mt-4 divide-y">{seq.map((s, i) => { const up = (p: Partial<typeof s>) => setSeq(seq.map((x, j) => (j === i ? { ...x, ...p } : x))), name = DOC[s.doc_type] ?? s.doc_type; return <li key={s.doc_type} className="grid grid-cols-3 items-center gap-3 py-2.5 sm:grid-cols-[1fr_9rem_9rem_12rem]"><span className="col-span-3 text-sm font-medium sm:col-span-1">{name}</span><input aria-label={`${name} prefix`} className="input" value={s.prefix} onChange={(e) => up({ prefix: e.target.value })} /><NumberInput aria-label={`${name} next number`} value={s.next_number} onChange={(x) => up({ next_number: x })} /><span className="num text-sm text-ink-2">{s.prefix}{s.next_number.padStart(Number(s.padding), "0")}</span></li>; })}</ul></section>}
    <ErrorText>{error?.message}</ErrorText><Submit busy={busy}>Save settings</Submit>
  </form>;
}
export function LogoUpload({ path }: { path: string | null }) {
  const { run, busy, error } = useAction("settings_save"), [err, setErr] = useState("");
  return <div className="flex flex-wrap items-center gap-4">{path && /* eslint-disable-next-line @next/next/no-img-element -- private, short-lived URL */ <img src={`/api/files?path=${encodeURIComponent(path)}`} alt="Business logo" className="h-16 max-w-40 rounded border object-contain p-1" />}<label className="btn btn-plain cursor-pointer">{busy ? "Uploading…" : path ? "Change logo" : "Upload logo"}<input type="file" accept="image/png,image/jpeg" className="sr-only" onChange={async (e) => { const f = e.target.files?.[0]; if (!f) return; setErr(""); const { userId, biz } = { userId: document.documentElement.dataset.user, biz: document.documentElement.dataset.business }, p = `${biz}/${userId}/logo-${Date.now()}.${f.type === "image/png" ? "png" : "jpg"}`; const { error: x } = await browserDb().storage.from("documents").upload(p, f); if (x) { setErr("The logo could not be uploaded. Use a PNG or JPG under 10 MB."); return; } await run({ logo_path: p }, { success: "Logo saved." }); }} /></label><ErrorText>{err || error?.message}</ErrorText></div>;
}
export function PrefsForm({ types, off }: { types: Option[]; off: string[] }) {
  const [v, setV] = useState<Record<string, boolean>>(Object.fromEntries(types.map((t) => [t.value, !off.includes(t.value)]))), { run, busy, error } = useAction("notification_prefs_save");
  return <form className="space-y-3" onSubmit={(e) => { e.preventDefault(); void run({ prefs: v }, { success: "Preferences saved." }); }}>{types.map((t) => <label key={t.value} className="flex min-h-10 items-center gap-3 text-sm"><input type="checkbox" className="size-5 accent-honey-600" checked={v[t.value]} onChange={(e) => setV({ ...v, [t.value]: e.target.checked })} />{t.label}</label>)}<ErrorText>{error?.message}</ErrorText><Submit busy={busy} className="btn-plain">Save preferences</Submit></form>;
}
