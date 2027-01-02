import { ChevronLeft, ChevronRight, Inbox } from "lucide-react";
import Link from "next/link";
import type { ReactNode } from "react";
import type { Row } from "@/lib/types";
import { words } from "@/lib/format";

export function PageHeader({ title, sub, back, actions, badge }: { title: string; sub?: ReactNode; back?: { href: string; label: string }; actions?: ReactNode; badge?: ReactNode }) {
  return (
    <div className="mb-6">
      {back && <Link href={back.href} className="mb-2 inline-flex items-center gap-1 text-sm text-ink-2 hover:text-ink"><ChevronLeft className="size-4" aria-hidden />{back.label}</Link>}
      <div className="flex flex-wrap items-start justify-between gap-x-6 gap-y-3">
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-3"><h1 className="text-2xl font-bold tracking-tight sm:text-[1.75rem]">{title}</h1>{badge}</div>
          {sub && <p className="mt-1 text-sm text-ink-2">{sub}</p>}
        </div>
        {actions && <div className="flex flex-wrap gap-2">{actions}</div>}
      </div>
    </div>
  );
}

export function Card({ title, action, children, className = "", flush }: { title?: ReactNode; action?: ReactNode; children: ReactNode; className?: string; flush?: boolean }) {
  return (
    <section className={`card min-w-0 ${className}`}>
      {title && <div className="flex min-h-13 items-center justify-between gap-3 px-4 pt-3 sm:px-5"><h2 className="text-base font-semibold">{title}</h2>{action}</div>}
      <div className={flush ? (title ? "pt-2" : "") : title ? "px-4 pt-2 pb-4 sm:px-5 sm:pb-5" : "p-4 sm:p-5"}>{children}</div>
    </section>
  );
}

export function Stat({ label, value, sub, tone, href }: { label: string; value: ReactNode; sub?: ReactNode; tone?: "good" | "bad"; href?: string }) {
  const body = <>
    <div className="text-sm text-ink-2">{label}</div>
    <div className={`num mt-1 text-xl font-bold tracking-tight [overflow-wrap:anywhere] sm:text-2xl ${tone === "bad" ? "text-bad" : tone === "good" ? "text-good" : ""}`}>{value}</div>
    {sub && <div className="mt-1 text-sm text-ink-2">{sub}</div>}
  </>;
  return href ? <Link href={href} className="card block p-4 transition-colors hover:border-mango-500">{body}</Link> : <div className="card p-4">{body}</div>;
}
export const Stats = ({ children }: { children: ReactNode }) => <div className="mb-6 grid grid-cols-2 gap-3 lg:grid-cols-4">{children}</div>;

const TONE: Record<string, string> = {};
for (const s of ["approved", "received", "paid", "delivered", "active", "ok", "completed", "accepted", "converted", "good", "new_condition"]) TONE[s] = "bg-good-bg text-good";
for (const s of ["rejected", "cancelled", "overdue", "out", "broken_down", "reversed", "expired", "faulty", "poor", "disposed", "inactive", "unpaid"]) TONE[s] = "bg-bad-bg text-bad";
for (const s of ["pending", "clarification", "submitted", "low", "partially_paid", "part_paid", "partially_received", "partially_dispatched", "under_repair", "fair"]) TONE[s] = "bg-mango-100 text-mango-600";
for (const s of ["sent", "confirmed", "processing", "ready", "dispatched", "in_progress", "new", "part_packed"]) TONE[s] = "bg-info-bg text-info";
const LABEL: Record<string, string> = { pending: "Waiting for approval", submitted: "Waiting for approval", clarification: "Needs reply", out: "Out of stock", low: "Low stock", ok: "In stock", part_paid: "Part paid", partially_paid: "Part paid", partially_received: "Part received", partially_dispatched: "Part dispatched", ready: "Ready to dispatch", approved: "Approved" };
export function Badge({ s, label }: { s: string | null | undefined; label?: string }) {
  if (!s || s === "none") return null;
  return <span className={`inline-flex shrink-0 items-center rounded px-2 py-0.5 text-xs font-semibold ${TONE[s] ?? "bg-black/6 text-ink-2"}`}>{label ?? LABEL[s] ?? words(s)}</span>;
}

export function Empty({ title, children }: { title: string; children?: ReactNode }) {
  return <div className="flex flex-col items-center px-6 py-12 text-center"><Inbox className="mb-3 size-7 text-leaf-300" aria-hidden /><p className="font-semibold">{title}</p>{children && <div className="mt-1 max-w-sm text-sm text-ink-2">{children}</div>}</div>;
}

export type Col = { key: string; label: string; cell?: (r: Row) => ReactNode; num?: boolean; /** on phones: title = headline, side = right of headline, hide = desktop only */ m?: "title" | "side" | "hide" };
/** Table on wide screens, stacked rows on phones. */
export function DataTable({ cols, rows, href, empty, foot }: { cols: Col[]; rows: Row[]; href?: (r: Row) => string | null; empty?: ReactNode; foot?: ReactNode[] }) {
  if (!rows.length) return <>{empty ?? <Empty title="Nothing here yet" />}</>;
  const val = (c: Col, r: Row) => (c.cell ? c.cell(r) : (r[c.key] ?? "–"));
  const title = cols.find((c) => c.m === "title") ?? cols[0], side = cols.find((c) => c.m === "side"), rest = cols.filter((c) => c !== title && c !== side && c.m !== "hide");
  return <>
    <div className="hidden overflow-x-auto md:block">
      <table className="w-full text-sm">
        <thead><tr className="border-y bg-ground/70 text-left text-ink-2">{cols.map((c) => <th key={c.key} scope="col" className={`px-3 py-2.5 font-medium whitespace-nowrap first:pl-5 last:pr-5 ${c.num ? "text-right" : ""}`}>{c.label}</th>)}</tr></thead>
        <tbody>{rows.map((r, i) => {
          const h = href?.(r);
          return <tr key={r.id ?? i} className={`relative border-b last:border-0 ${h ? "hover:bg-ground/70" : ""}`}>{cols.map((c) => <td key={c.key} className={`px-3 py-3 align-middle first:pl-5 last:pr-5 ${c.num ? "num text-right whitespace-nowrap" : ""}`}>{c === title && h ? <Link href={h} className="font-semibold after:absolute after:inset-0">{val(c, r)}</Link> : val(c, r)}</td>)}</tr>;
        })}</tbody>
        {foot && <tfoot><tr className="border-t-2 bg-ground/50 font-semibold">{foot.map((f, i) => <td key={i} className={`px-3 py-3 first:pl-5 last:pr-5 ${cols[i]?.num ? "num text-right whitespace-nowrap" : ""}`}>{f}</td>)}</tr></tfoot>}
      </table>
    </div>
    <ul className="border-t md:hidden">{rows.map((r, i) => {
      const h = href?.(r);
      return <li key={r.id ?? i} className="relative border-b px-4 py-3.5 last:border-0">
        <div className="flex items-start justify-between gap-3">
          <div className="min-w-0 font-semibold">{h ? <Link href={h} className="after:absolute after:inset-0">{val(title, r)}</Link> : val(title, r)}</div>
          {side && <div className="num max-w-[55%] shrink-0 text-right font-semibold">{val(side, r)}</div>}
        </div>
        <dl className="mt-1.5 grid grid-cols-2 gap-x-4 gap-y-1 text-sm">{rest.map((c) => <div key={c.key} className={c.key === "act" ? "col-span-2 empty:hidden [&_dd]:mt-1" : "min-w-0"}><dt className="sr-only">{c.label}</dt><dd className={`text-ink-2 ${c.num ? "num" : ""}`}>{c.num && <span aria-hidden>{c.label}: </span>}{c.num ? <span className="inline-block max-w-full">{val(c, r)}</span> : val(c, r)}</dd></div>)}</dl>
      </li>;
    })}{foot && <li className="bg-ground/60 px-4 py-3.5 text-sm font-semibold">{foot.map((f, i) => (f === "" || f === null || f === undefined ? null : <span key={i} className="num flex justify-between gap-3">{cols[i].num && <span className="font-normal text-ink-2">{cols[i].label}</span>}{f}</span>))}</li>}</ul>
  </>;
}

export function Pager({ page, size, count, sp }: { page: number; size: number; count: number; sp: Record<string, string | string[] | undefined> }) {
  const pages = Math.ceil(count / size);
  if (pages <= 1) return null;
  const link = (p: number) => "?" + new URLSearchParams({ ...(Object.fromEntries(Object.entries(sp).filter(([, v]) => typeof v === "string")) as Record<string, string>), page: String(p) });
  return <nav aria-label="Pages" className="flex items-center justify-between border-t px-4 py-3 text-sm text-ink-2 sm:px-5">
    <span>{(page - 1) * size + 1} to {Math.min(page * size, count)} of {count}</span>
    <span className="flex gap-2">
      {page > 1 ? <Link className="btn btn-plain px-3" href={link(page - 1)} aria-label="Previous page"><ChevronLeft className="size-4" aria-hidden /></Link> : null}
      {page < pages ? <Link className="btn btn-plain px-3" href={link(page + 1)} aria-label="Next page"><ChevronRight className="size-4" aria-hidden /></Link> : null}
    </span>
  </nav>;
}

export function Facts({ items, cols = 2 }: { items: [string, ReactNode][]; cols?: 1 | 2 }) {
  return <dl className={`grid gap-x-6 gap-y-3 text-sm ${cols === 2 ? "sm:grid-cols-2" : ""}`}>{items.filter(([, v]) => v !== null && v !== undefined && v !== "" && v !== false).map(([k, v]) => <div key={k} className={cols === 1 ? "flex justify-between gap-4" : ""}><dt className="text-ink-2">{k}</dt><dd className={`num font-medium [overflow-wrap:anywhere] ${cols === 1 ? "text-right" : "mt-0.5"}`}>{v}</dd></div>)}</dl>;
}
export function Tabs({ items, active }: { items: { href: string; label: string; key: string }[]; active: string }) {
  return <nav className="mb-5 flex gap-1 overflow-x-auto border-b [scrollbar-width:none]">{items.map((t) => <Link key={t.key} href={t.href} aria-current={t.key === active ? "page" : undefined} className={`-mb-px border-b-2 px-3 py-2.5 text-sm font-medium whitespace-nowrap ${t.key === active ? "border-mango-500 text-ink" : "border-transparent text-ink-2 hover:text-ink"}`}>{t.label}</Link>)}</nav>;
}
export function Notice({ tone = "warn", children }: { tone?: "warn" | "bad" | "info" | "good"; children: ReactNode }) {
  return <div className={`mb-5 rounded-lg px-4 py-3 text-sm ${{ warn: "bg-mango-100 text-leaf-900", bad: "bg-bad-bg text-bad", info: "bg-info-bg text-info", good: "bg-good-bg text-good" }[tone]}`}>{children}</div>;
}
