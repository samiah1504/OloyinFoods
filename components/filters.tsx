"use client";
import { Search } from "lucide-react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import type { Option } from "@/lib/types";

function useParams2() {
  const sp = useSearchParams(), router = useRouter(), path = usePathname();
  return { sp, set: (patch: Record<string, string>) => { const n = new URLSearchParams(sp); n.delete("page"); for (const [k, v] of Object.entries(patch)) { if (v) n.set(k, v); else n.delete(k); } router.replace(`${path}?${n}`, { scroll: false }); } };
}
export function Filters({ search, selects = [], dates }: { search?: string; selects?: { name: string; label: string; options: Option[] }[]; dates?: boolean }) {
  const { sp, set } = useParams2(), [q, setQ] = useState(sp.get("q") ?? ""), t = useRef<ReturnType<typeof setTimeout>>(undefined);
  useEffect(() => () => clearTimeout(t.current), []);
  return <div className="grid grid-cols-2 gap-2 p-4 sm:flex sm:flex-wrap sm:px-5">
    {search && <div className="relative col-span-2 min-w-48 flex-1"><Search className="absolute top-1/2 left-3 size-4 -translate-y-1/2 text-ink-2" aria-hidden /><input type="search" aria-label={search} placeholder={search} className="input pl-9" value={q} onChange={(e) => { const v = e.target.value; setQ(v); clearTimeout(t.current); t.current = setTimeout(() => set({ q: v }), 350); }} /></div>}
    {selects.map((s) => <select key={s.name} aria-label={s.label} className="input w-full min-w-0 sm:w-auto sm:max-w-full" value={sp.get(s.name) ?? ""} onChange={(e) => set({ [s.name]: e.target.value })}><option value="">{s.label}: all</option>{s.options.map((o) => <option key={o.value} value={o.value}>{o.label}</option>)}</select>)}
    {dates && <><input type="date" aria-label="From date" title="From date" className="input w-full min-w-0 px-2 sm:w-auto" value={sp.get("from") ?? ""} onChange={(e) => set({ from: e.target.value })} /><input type="date" aria-label="To date" title="To date" className="input w-full min-w-0 px-2 sm:w-auto" value={sp.get("to") ?? ""} onChange={(e) => set({ to: e.target.value })} /></>}
  </div>;
}
export function RangePicker({ current, from, to }: { current: string; from: string; to: string }) {
  const { set } = useParams2(), [custom, setCustom] = useState(current === "custom"), [a, setA] = useState(from), [b, setB] = useState(to);
  return <div className="no-print flex flex-wrap items-center gap-2">
    <select aria-label="Period" className="input w-auto font-medium" value={custom ? "custom" : current} onChange={(e) => { if (e.target.value === "custom") { setCustom(true); return; } setCustom(false); set({ range: e.target.value, month: "", from: "", to: "" }); }}>{[["today", "Today"], ["week", "This week"], ["month", "This month"], ["last_month", "Last month"], ["year", "This year"], ["custom", "Choose dates"]].map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select>
    {custom && <form className="flex flex-wrap items-center gap-2" onSubmit={(e) => { e.preventDefault(); if (a && b) set({ range: "custom", month: "", from: a <= b ? a : b, to: a <= b ? b : a }); }}><input type="date" aria-label="From" className="input w-auto" value={a} onChange={(e) => setA(e.target.value)} /><input type="date" aria-label="To" className="input w-auto" value={b} onChange={(e) => setB(e.target.value)} /><button className="btn btn-plain">Show</button></form>}
  </div>;
}
