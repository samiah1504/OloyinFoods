"use client";
import { Bell, LogOut, Menu, UserRound, X } from "lucide-react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState } from "react";
import { clearReference, queued } from "@/lib/offline";
import { browserDb } from "@/lib/supabase/client";
import { visibleNav, type NavItem } from "@/lib/nav";
import { Icon, Mark } from "./icons";

type Props = { name: string; role: string; business: string; perms: string[]; unread: number; approvals: number; userId: string };

async function signOut(userId: string) {
  const left = (await queued().catch(() => [])).filter((q) => q.userId === userId).length;
  if (left && !confirm(`${left} saved ${left === 1 ? "entry has" : "entries have"} not been sent yet. They stay on this phone until you sign in here again. Sign out anyway?`)) return;
  await clearReference().catch(() => {});
  await browserDb().auth.signOut();
  location.href = "/login";
}

export function Shell({ name, role, business, perms, unread, approvals, userId }: Props) {
  const path = usePathname(), [open, setOpen] = useState(false), groups = visibleNav(perms), all = groups.flatMap((g) => g.items);
  const active = all.filter((i) => path === i.href || path.startsWith(i.href + "/")).sort((a, b) => b.href.length - a.href.length)[0]?.href;
  // eslint-disable-next-line react-hooks/set-state-in-effect -- close the menu after navigating
  useEffect(() => setOpen(false), [path]);
  useEffect(() => { const k = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false); window.addEventListener("keydown", k); return () => window.removeEventListener("keydown", k); }, []);
  const tabs = [all.find((i) => i.href === "/dashboard" || i.href === "/home")!, ...["/orders", "/production", "/purchases", "/inventory/raw-materials", "/expenses", "/invoices", "/reports"].map((h) => all.find((i) => i.href === h)).filter(Boolean) as NavItem[]].slice(0, 4);
  const count = (i: NavItem) => (i.href === "/approvals" ? approvals : 0);
  const links = groups.map((g) => <div key={g.group || "top"} className="mb-4">{g.group && <div className="px-3 pb-1 text-xs font-medium text-leaf-300">{g.group}</div>}{g.items.map((i) => <Link key={i.href} href={i.href} aria-current={active === i.href ? "page" : undefined} className={`flex min-h-10 items-center gap-3 rounded-md px-3 text-sm font-medium ${active === i.href ? "bg-mango-400 text-leaf-950" : "text-white/85 hover:bg-white/8 hover:text-white"}`}><Icon name={i.icon} className="size-4.5" /><span className="flex-1">{i.label}</span>{count(i) > 0 && <span className={`num rounded px-1.5 text-xs font-bold ${active === i.href ? "bg-leaf-900 text-white" : "bg-mango-400 text-leaf-950"}`}>{count(i)}</span>}</Link>)}</div>);
  const brand = <div className="flex items-center gap-2.5"><Mark className="size-7" /><span className="font-display text-lg leading-tight font-bold text-white">{business}</span></div>;
  const me = <div className="border-t border-white/12 p-3"><Link href="/profile" className="flex items-center gap-3 rounded-md p-2 text-white hover:bg-white/8"><UserRound className="size-5 text-leaf-300" aria-hidden /><span className="min-w-0 text-sm"><span className="block truncate font-medium">{name}</span><span className="block truncate text-leaf-300">{role}</span></span></Link><button onClick={() => signOut(userId)} className="flex min-h-10 w-full items-center gap-3 rounded-md px-2 text-sm text-white/85 hover:bg-white/8"><LogOut className="size-5 text-leaf-300" aria-hidden />Sign out</button></div>;
  const bell = <Link href="/notifications" aria-label={unread ? `Notifications, ${unread} unread` : "Notifications"} className="relative flex size-11 items-center justify-center rounded-md hover:bg-white/8"><Bell className="size-5" aria-hidden />{unread > 0 && <span className="num absolute top-1 right-0.5 min-w-5 rounded-full bg-mango-400 px-1 text-center text-xs leading-5 font-bold text-leaf-950">{unread > 99 ? "99+" : unread}</span>}</Link>;
  return <>
    <aside className="fixed inset-y-0 left-0 z-30 hidden w-60 flex-col bg-leaf-900 lg:flex">
      <div className="flex items-center justify-between py-4 pr-2 pl-5 text-white">{brand}{bell}</div>
      <nav aria-label="Main" className="flex-1 overflow-y-auto px-2 [scrollbar-color:var(--color-leaf-700)_transparent] [scrollbar-width:thin]">{links}</nav>{me}
    </aside>
    <header className="app sticky top-0 z-30 flex items-center justify-between bg-leaf-900 pt-[env(safe-area-inset-top)] pr-2 pl-4 text-white lg:hidden"><div className="py-2.5">{brand}</div>{bell}</header>
    <nav aria-label="Quick" className="fixed inset-x-0 bottom-0 z-30 grid auto-cols-fr grid-flow-col border-t bg-white pb-[env(safe-area-inset-bottom)] lg:hidden">
      {tabs.map((i) => <Link key={i.href} href={i.href} aria-current={active === i.href ? "page" : undefined} className={`relative flex h-16 flex-col items-center justify-center gap-1 text-xs font-medium ${active === i.href ? "text-mango-600" : "text-ink-2"}`}><Icon name={i.icon} className="size-5.5" /><span className="max-w-full truncate px-1">{i.label}</span>{count(i) > 0 && <span className="num absolute top-1.5 left-[calc(50%+6px)] rounded-full bg-mango-400 px-1.5 text-xs font-bold text-leaf-950">{count(i)}</span>}</Link>)}
      <button onClick={() => setOpen(true)} aria-label={approvals ? `More, ${approvals} waiting for approval` : undefined} className="relative flex h-16 flex-col items-center justify-center gap-1 text-xs font-medium text-ink-2"><Menu className="size-5.5" aria-hidden />More{approvals > 0 && <span className="num absolute top-1.5 left-[calc(50%+6px)] rounded-full bg-mango-400 px-1.5 text-xs font-bold text-leaf-950">{approvals}</span>}</button>
    </nav>
    {open && <div className="fixed inset-0 z-50 flex flex-col bg-leaf-900 pt-[env(safe-area-inset-top)] lg:hidden" role="dialog" aria-modal="true" aria-label="Menu"><div className="flex items-center justify-between py-2.5 pr-2 pl-4">{brand}<button autoFocus onClick={() => setOpen(false)} aria-label="Close menu" className="flex size-11 items-center justify-center text-white"><X className="size-5" aria-hidden /></button></div><div className="flex-1 overflow-y-auto px-3 pt-2">{links}</div>{me}</div>}
  </>;
}
