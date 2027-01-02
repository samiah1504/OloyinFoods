"use client";
import { Check, ChevronsUpDown, LoaderCircle, Paperclip, Plus, X } from "lucide-react";
import { useRouter } from "next/navigation";
import { createPortal } from "react-dom";
import { Fragment, useEffect, useId, useMemo, useRef, useState, useSyncExternalStore, type ReactNode } from "react";
import type { ActionName } from "@/lib/actions";
import type { Option } from "@/lib/types";
import { useAction } from "@/lib/use-action";

export function Field({ label, hint, required, children, className = "" }: { label: string; hint?: ReactNode; required?: boolean; children: (id: string) => ReactNode; className?: string }) {
  const id = useId();
  return <div className={`min-w-0 ${className}`}><label htmlFor={id} className="mb-1.5 block text-sm font-medium">{label}{!required && <span className="font-normal text-ink-2"> (optional)</span>}</label>{children(id)}{hint && <p className="mt-1 text-sm text-ink-2">{hint}</p>}</div>;
}
export function ErrorText({ children }: { children?: ReactNode }) { return children ? <p role="alert" className="rounded-md bg-bad-bg px-3 py-2.5 text-sm text-bad">{children}</p> : null; }
/** A figure that looks wrong. Nothing is saved until it is changed or confirmed. */
export const Ask = ({ message, onYes }: { message: string | null; onYes: () => void }) => message ? <div role="alert" className="rounded-md bg-mango-100 px-3 py-3 text-sm"><p className="font-medium">{message}</p><button type="button" className="btn btn-plain mt-3" onClick={onYes}>It is right, save it</button></div> : null;
const quiet = () => () => {};
/** False until the page's scripts are running. A form sent before then would only reload the page and lose what was typed. */
export const useReady = () => useSyncExternalStore(quiet, () => true, () => false);
export function Submit({ busy, children, className = "btn-primary" }: { busy: boolean; children: ReactNode; className?: string }) { const ready = useReady(); return <button type="submit" disabled={busy || !ready} className={`btn ${className}`}>{busy && <LoaderCircle className="size-4 animate-spin" aria-hidden />}{children}</button>; }

/** Type-to-find picker for long lists; behaves as an ARIA combobox. */
export function Picker({ id, options, value, onChange, placeholder = "Search…", label }: { id?: string; options: Option[]; value: string; onChange: (v: string) => void; placeholder?: string; label?: string }) {
  const [open, setOpen] = useState(false), [q, setQ] = useState(""), [at, setAt] = useState(0), box = useRef<HTMLDivElement>(null), lid = useId();
  const picked = options.find((o) => o.value === value);
  const found = useMemo(() => { const t = q.trim().toLowerCase(); return (t ? options.filter((o) => `${o.label} ${o.hint ?? ""}`.toLowerCase().includes(t)) : options).slice(0, 60); }, [q, options]);
  useEffect(() => { const f = (e: PointerEvent) => { if (!box.current?.contains(e.target as Node)) setOpen(false); }; document.addEventListener("pointerdown", f); return () => document.removeEventListener("pointerdown", f); }, []);
  const choose = (v: string) => { onChange(v); setOpen(false); setQ(""); };
  return <div ref={box} className="relative">
    <input id={id} role="combobox" aria-label={label} aria-expanded={open} aria-controls={lid} aria-autocomplete="list" aria-activedescendant={open && found[at] ? `${lid}-${at}` : undefined} autoComplete="off" className="input pr-9" placeholder={picked ? picked.label : placeholder}
      value={open ? q : (picked?.label ?? "")} onFocus={() => { setOpen(true); setQ(""); setAt(0); }} onChange={(e) => { setQ(e.target.value); setOpen(true); setAt(0); }}
      onKeyDown={(e) => {
        if (e.key === "ArrowDown") { e.preventDefault(); setOpen(true); setAt((a) => Math.min(a + 1, found.length - 1)); } else if (e.key === "ArrowUp") { e.preventDefault(); setAt((a) => Math.max(a - 1, 0)); }
        else if (e.key === "Enter" && open) { e.preventDefault(); if (found[at]) choose(found[at].value); } else if (e.key === "Escape" && open) { e.stopPropagation(); e.preventDefault(); setOpen(false); } else if (e.key === "Tab") setOpen(false);
      }} />
    <ChevronsUpDown className="pointer-events-none absolute top-1/2 right-3 size-4 -translate-y-1/2 text-ink-2" aria-hidden />
    {open && <ul id={lid} role="listbox" className="absolute z-50 mt-1 max-h-64 w-full min-w-56 overflow-auto rounded-md border bg-white py-1 shadow-lg">
      {found.length ? found.map((o, i) => <li key={o.value} id={`${lid}-${i}`} role="option" aria-selected={o.value === value} onPointerDown={(e) => { e.preventDefault(); choose(o.value); }} className={`flex min-h-11 cursor-pointer items-center justify-between gap-2 px-3 py-2 text-sm ${i === at ? "bg-ground" : ""}`}><span>{o.label}{o.hint && <span className="block text-ink-2">{o.hint}</span>}</span>{o.value === value && <Check className="size-4 shrink-0 text-mango-600" aria-hidden />}</li>) : <li className="px-3 py-3 text-sm text-ink-2">No match</li>}
    </ul>}
  </div>;
}

export function NumberInput({ value, onChange, money, ...rest }: { value: string; onChange: (v: string) => void; money?: boolean } & Omit<React.InputHTMLAttributes<HTMLInputElement>, "value" | "onChange">) {
  // Grouped digits make large naira amounts readable while typing
  const group = (x: string) => x.replace(/^(-?\d+)/, (d) => d.replace(/\B(?=(\d{3})+(?!\d))/g, ",")), show = group(value);
  return <div className="relative">{money && <span className="pointer-events-none absolute top-1/2 left-3 -translate-y-1/2 text-ink-2" aria-hidden>₦</span>}<input {...rest} placeholder={rest.placeholder && group(rest.placeholder)} inputMode="decimal" autoComplete="off" className={`input num ${money ? "pl-7" : ""} ${rest.className ?? ""}`} value={show} onChange={(e) => { const v = e.target.value.replace(/,/g, ""); if (/^\d*\.?\d*$/.test(v)) onChange(v); }} /></div>;
}

export function Files({ files, onChange, label = "Receipt or invoice" }: { files: File[]; onChange: (f: File[]) => void; label?: string }) {
  const id = useId();
  return <div><label htmlFor={id} className="btn btn-plain w-full cursor-pointer border-dashed sm:w-auto"><Paperclip className="size-4" aria-hidden />{label}</label><input id={id} type="file" multiple accept="image/jpeg,image/png,image/webp,image/heic,application/pdf" className="sr-only" onChange={(e) => { onChange([...files, ...Array.from(e.target.files ?? [])].slice(0, 6)); e.target.value = ""; }} />
    {files.length > 0 && <ul className="mt-2 space-y-1">{files.map((f, i) => <li key={i} className="flex items-center justify-between gap-2 rounded bg-ground px-3 py-1.5 text-sm"><span className="truncate">{f.name}</span><button type="button" aria-label={`Remove ${f.name}`} className="p-1" onClick={() => onChange(files.filter((_, j) => j !== i))}><X className="size-4" aria-hidden /></button></li>)}</ul>}</div>;
}

export type FieldDef = {
  name: string; label: string; type?: "text" | "number" | "money" | "date" | "select" | "search" | "textarea" | "check" | "email" | "tel" | "files"; options?: Option[];
  required?: boolean; value?: string | number | boolean | null; hint?: string; half?: boolean; max?: number; showIf?: { field: string; in: string[] }; placeholder?: string;
  /** starts a titled group */ heading?: string; note?: string; /** not part of the record itself: left out of the request and handed to `after` */ extra?: boolean;
};
export type Values = Record<string, string | boolean>;
export type FormProps = {
  action: ActionName; fields: FieldDef[]; fixed?: Record<string, unknown>; submit: string; success?: string; danger?: boolean;
  /** go here afterwards; {id} is replaced with the new record */ to?: string; /** nest the fields under "data" for master records */ nest?: boolean; label?: string;
  /** wording of the button that goes ahead after a warning */ confirmLabel?: string;
};

export function ActionForm({ action, fields, fixed = {}, submit, success, danger, to, nest, label, confirmLabel, onDone, onCancel, check, after, warn, preview }: FormProps & { /** something that looks wrong but may be right: asks once before saving */ warn?: (v: Values) => string | null; preview?: (v: Values) => ReactNode; onDone?: () => void; onCancel?: () => void; check?: (v: Values) => string | null; after?: (saved: Record<string, unknown>, v: Values) => Promise<void> }) {
  const initial = () => Object.fromEntries(fields.map((f) => [f.name, f.type === "check" ? Boolean(f.value) : f.value === null || f.value === undefined ? "" : String(f.value)])) as Record<string, string | boolean>;
  // a field that appears after the form has opened starts with its own default
  const [typed, setV] = useState(initial), v = { ...initial(), ...typed }, [files, setFiles] = useState<File[]>([]);
  const { run, busy, error: failed } = useAction(action), router = useRouter(), [wrong, setWrong] = useState<string | null>(null), error = wrong ? { message: wrong, code: "" } : failed;
  const [ask, setAsk] = useState<string | null>(null), set = (k: string, x: string | boolean) => { setAsk(null); setV((s) => ({ ...s, [k]: x })); };
  const shown = fields.filter((f) => !f.showIf || f.showIf.in.includes(String(v[f.showIf.field])));
  const go = async (extra: Record<string, unknown> = {}, sure = false) => {
    const bad = check?.(v) ?? null; setWrong(bad); if (bad) return;
    const odd = sure ? null : (warn?.(v) ?? null); setAsk(odd); if (odd) return;
    const data = Object.fromEntries(shown.filter((f) => f.type !== "files" && !f.extra).map((f) => [f.name, f.type === "number" || f.type === "money" ? (v[f.name] === "" ? null : Number(v[f.name])) : v[f.name]]));
    await run(nest ? { ...fixed, data: { ...(fixed.data as object), ...data } } : { ...fixed, ...data, ...extra }, { success, files, label: label ?? submit, onDone: async (d) => { await after?.(d, v); if (to) router.push(to.replace(/\{(\w+)\}/, (_, k) => String(d[k]))); else setV(initial()); setFiles([]); onDone?.(); }, onQueued: () => { setV(initial()); setFiles([]); onDone?.(); } });
  };
  return <form className="grid gap-4 sm:grid-cols-2" onSubmit={(e) => { e.preventDefault(); e.stopPropagation(); void go(); }}>
    {shown.map((f) => {
      const wide = f.half ? "" : "sm:col-span-2", s = String(v[f.name] ?? "");
      if (f.type === "check") return <label key={f.name} className={`flex min-h-11 items-start gap-3 text-sm ${wide}`}><input type="checkbox" className="mt-0.5 size-5 accent-mango-600" checked={Boolean(v[f.name])} onChange={(e) => set(f.name, e.target.checked)} /><span><span className="font-medium">{f.label}</span>{f.hint && <span className="block text-ink-2">{f.hint}</span>}</span></label>;
      if (f.type === "files") return <div key={f.name} className={wide}><Files files={files} onChange={setFiles} label={f.label} /></div>;
      return <Fragment key={f.name}>{f.heading && <div className="border-t pt-4 sm:col-span-2"><h3 className="font-semibold">{f.heading}</h3>{f.note && <p className="mt-0.5 text-sm text-ink-2">{f.note}</p>}</div>}<Field label={f.label} hint={f.hint} required={f.required} className={wide}>{(id) =>
        f.type === "select" ? <select id={id} className="input" required={f.required} value={s} onChange={(e) => set(f.name, e.target.value)}><option value="">{f.placeholder ?? "Choose…"}</option>{f.options?.map((o) => <option key={o.value} value={o.value}>{o.label}</option>)}</select>
        : f.type === "search" ? <Picker id={id} options={f.options ?? []} value={s} onChange={(x) => set(f.name, x)} />
        : f.type === "textarea" ? <textarea id={id} className="input" required={f.required} rows={3} value={s} placeholder={f.placeholder} onChange={(e) => set(f.name, e.target.value)} />
        : f.type === "number" || f.type === "money" ? <><NumberInput id={id} money={f.type === "money"} required={f.required} value={s} placeholder={f.placeholder} onChange={(x) => set(f.name, x)} />{f.max !== undefined && s !== String(f.max) && <button type="button" className="link mt-1 text-sm" onClick={() => set(f.name, String(f.max))}>Use full amount</button>}</>
        : <input id={id} className="input" type={f.type ?? "text"} required={f.required} value={s} placeholder={f.placeholder} onChange={(e) => set(f.name, e.target.value)} />}</Field></Fragment>;
    })}
    <div className="space-y-3 sm:col-span-2">
      {preview?.(v)}<Ask message={ask} onYes={() => void go({}, true)} /><ErrorText>{error?.message}</ErrorText>
      {error?.code === "duplicate" && <button type="button" className="btn btn-plain" onClick={() => go({ confirm_duplicate: true })}>{confirmLabel ?? "It is a different one, submit anyway"}</button>}
      <div className="flex flex-wrap gap-2"><Submit busy={busy} className={danger ? "btn-danger" : "btn-primary"}>{submit}</Submit>{onCancel && <button type="button" className="btn btn-quiet" onClick={onCancel}>Close</button>}</div>
    </div>
  </form>;
}

export function Dialog({ open, onClose, title, sub, children, wide }: { open: boolean; onClose: () => void; title: string; sub?: ReactNode; children: ReactNode; wide?: boolean }) {
  const ref = useRef<HTMLDialogElement>(null), tid = useId();
  useEffect(() => { const d = ref.current; if (open && d && !d.open) d.showModal(); }, [open]);
  if (!open) return null;
  // Rendered on the body: a dialog opened from inside a form must not nest one form in another
  return createPortal(<dialog ref={ref} aria-labelledby={tid} onClose={onClose} onCancel={onClose} onPointerDown={(e) => { if (e.target === ref.current) onClose(); }} className={`m-0 mt-auto max-h-[92dvh] w-full max-w-none overflow-visible rounded-t-xl bg-transparent p-0 text-ink backdrop:bg-leaf-950/50 sm:m-auto sm:rounded-xl ${wide ? "sm:max-w-3xl" : "sm:max-w-lg"}`}>
    <div className="max-h-[92dvh] overflow-y-auto rounded-t-xl bg-white p-5 pb-[max(1.25rem,env(safe-area-inset-bottom))] sm:rounded-xl sm:p-6">
      <div className="mb-4 flex items-start justify-between gap-4"><div><h2 id={tid} className="text-lg font-bold">{title}</h2>{sub && <p className="mt-1 text-sm text-ink-2">{sub}</p>}</div><button type="button" onClick={onClose} aria-label="Close" className="-m-2 p-2 text-ink-2"><X className="size-5" aria-hidden /></button></div>
      {children}
    </div>
  </dialog>, document.body);
}

/** A button that opens a form. Most day-to-day actions in the app use this. */
export function ActionButton({ button, title, sub, variant = "btn-plain", icon, wide, ...form }: FormProps & { button: string; title?: string; sub?: string; variant?: string; icon?: "plus"; wide?: boolean }) {
  const [open, setOpen] = useState(false);
  return <><button type="button" className={`btn ${variant}`} onClick={() => setOpen(true)}>{icon === "plus" && <Plus className="size-4" aria-hidden />}{button}</button><Dialog open={open} onClose={() => setOpen(false)} title={title ?? button} sub={sub} wide={wide}><ActionForm {...form} onDone={() => setOpen(false)} /></Dialog></>;
}

/** One tap, no form. */
export function RunButton({ action, payload, children, success, variant = "btn-plain", to }: { action: ActionName; payload: Record<string, unknown>; children: ReactNode; success?: string; variant?: string; to?: string }) {
  const { run, busy, error } = useAction(action), router = useRouter();
  return <span className="inline-flex flex-col gap-1"><button type="button" disabled={busy} className={`btn ${variant}`} onClick={() => run(payload, { success, onDone: (d) => { if (to) router.push(to.replace(/\{(\w+)\}/, (_, k) => String(d[k]))); } })}>{busy && <LoaderCircle className="size-4 animate-spin" aria-hidden />}{children}</button>{error && <span role="alert" className="max-w-64 text-sm text-bad">{error.message}</span>}</span>;
}

export type LineDef = { id: string; label: string; sub?: string; value?: string; max?: number; unit?: string; fixed?: Record<string, unknown> };
/** A list of known lines where the person only types quantities: receiving, dispatching, returning, counting. */
export function LinesForm({ action, lines, idKey, qtyKey, qtyLabel, fields = [], fixed = {}, submit, success, onDone, to, allowBlank }: { action: ActionName; lines: LineDef[]; idKey: string; qtyKey: string; qtyLabel: string; fields?: FieldDef[]; fixed?: Record<string, unknown>; submit: string; success?: string; onDone?: () => void; to?: string; allowBlank?: boolean; listKey?: string }) {
  const [q, setQ] = useState<Record<string, string>>(() => Object.fromEntries(lines.map((l) => [l.id, l.value ?? ""])));
  const [v, setV] = useState<Record<string, string | boolean>>(() => Object.fromEntries(fields.map((f) => [f.name, f.type === "check" ? Boolean(f.value) : String(f.value ?? "")])));
  const { run, busy, error } = useAction(action), router = useRouter();
  return <form className="space-y-5" onSubmit={(e) => { e.preventDefault(); void run({ ...fixed, ...v, items: lines.filter((l) => allowBlank || q[l.id] !== "").map((l) => ({ ...l.fixed, [idKey]: l.id, [qtyKey]: q[l.id] === "" ? null : Number(q[l.id]) })) }, { success, onDone: () => { onDone?.(); if (to) router.push(to); } }); }}>
    <ul className="divide-y rounded-lg border">{lines.map((l) => <li key={l.id} className="flex items-center justify-between gap-4 px-4 py-3"><div className="min-w-0"><div className="font-medium">{l.label}</div>{l.sub && <div className="text-sm text-ink-2">{l.sub}</div>}</div><div className="flex w-36 shrink-0 items-center gap-2"><NumberInput aria-label={`${qtyLabel}: ${l.label}`} value={q[l.id]} onChange={(x) => setQ((s) => ({ ...s, [l.id]: x }))} className="text-right" />{l.unit && <span className="w-9 text-sm text-ink-2">{l.unit}</span>}</div></li>)}</ul>
    {fields.length > 0 && <div className="grid gap-4 sm:grid-cols-2">{fields.map((f) => f.type === "check" ? <label key={f.name} className="flex items-center gap-3 text-sm font-medium sm:col-span-2"><input type="checkbox" className="size-5 accent-mango-600" checked={Boolean(v[f.name])} onChange={(e) => setV({ ...v, [f.name]: e.target.checked })} />{f.label}</label> : <Field key={f.name} label={f.label} required={f.required} className={f.half ? "" : "sm:col-span-2"}>{(id) => f.type === "select" ? <select id={id} className="input" required={f.required} value={String(v[f.name])} onChange={(e) => setV({ ...v, [f.name]: e.target.value })}><option value="">Choose…</option>{f.options?.map((o) => <option key={o.value} value={o.value}>{o.label}</option>)}</select> : <input id={id} type={f.type ?? "text"} className="input" required={f.required} value={String(v[f.name])} onChange={(e) => setV({ ...v, [f.name]: e.target.value })} />}</Field>)}</div>}
    <ErrorText>{error?.message}</ErrorText>
    <Submit busy={busy}>{submit}</Submit>
  </form>;
}
export function LinesButton({ button, title, sub, variant = "btn-plain", ...rest }: { button: string; title?: string; sub?: string; variant?: string } & React.ComponentProps<typeof LinesForm>) {
  const [open, setOpen] = useState(false);
  return <><button type="button" className={`btn ${variant}`} onClick={() => setOpen(true)}>{button}</button><Dialog open={open} onClose={() => setOpen(false)} title={title ?? button} sub={sub} wide><LinesForm {...rest} onDone={() => setOpen(false)} /></Dialog></>;
}
