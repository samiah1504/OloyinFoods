"use client";
import { CloudOff, RefreshCw, Smartphone, X } from "lucide-react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useState } from "react";
import { queued, saveReference, sync } from "@/lib/offline";
import { toast } from "./toast";

export function RegisterSW() {
  useEffect(() => { if ("serviceWorker" in navigator && process.env.NODE_ENV === "production") navigator.serviceWorker.register(`/sw.js?v=${process.env.NEXT_PUBLIC_BUILD}`).catch(() => {}); }, []);
  return null;
}

/** Keeps the phone's copy of lists fresh, sends queued work and shows connection state. */
export function OfflineBar({ userId, businessId }: { userId: string; businessId: string }) {
  const [online, setOnline] = useState(true), [waiting, setWaiting] = useState(0), [bad, setBad] = useState(0), [busy, setBusy] = useState(false);
  const router = useRouter();
  const count = useCallback(async () => { const q = (await queued().catch(() => [])).filter((x) => x.userId === userId); setWaiting(q.filter((x) => !x.error).length); setBad(q.filter((x) => x.error).length); }, [userId]);
  const flush = useCallback(async () => {
    setBusy(true);
    const r = await sync(userId).catch(() => ({ sent: 0, failed: 0 }));
    setBusy(false); await count();
    if (r.sent) { toast(`${r.sent} saved ${r.sent === 1 ? "entry was" : "entries were"} sent.`); router.refresh(); }
    if (r.failed) toast(`${r.failed} saved ${r.failed === 1 ? "entry needs" : "entries need"} your attention.`, true);
  }, [userId, count, router]);
  useEffect(() => {
    document.documentElement.dataset.user = userId; document.documentElement.dataset.business = businessId;
    const up = () => { setOnline(true); void flush(); }, down = () => setOnline(false), tick = () => void count();
    // eslint-disable-next-line react-hooks/set-state-in-effect -- the browser is the source of truth for connection state
    setOnline(navigator.onLine);
    void flush();
    fetch("/api/reference").then((r) => (r.ok ? r.json() : null)).then((d) => d && saveReference(d)).catch(() => {});
    window.addEventListener("online", up); window.addEventListener("offline", down); window.addEventListener("oloyin-queue", tick);
    return () => { window.removeEventListener("online", up); window.removeEventListener("offline", down); window.removeEventListener("oloyin-queue", tick); };
  }, [userId, businessId, flush, count]);
  if (online && !waiting && !bad) return null;
  return (
    <div role="status" className="no-print flex flex-wrap items-center gap-x-4 gap-y-1 border-b bg-honey-100 px-4 py-2 text-sm text-bean-900 lg:px-8">
      {!online && <span className="flex items-center gap-2"><CloudOff className="size-4" aria-hidden />You are offline.</span>}
      {waiting > 0 && <span>{waiting} {waiting === 1 ? "entry" : "entries"} waiting to be sent.</span>}
      {bad > 0 && <span className="font-semibold">{bad} could not be saved.</span>}
      {online && waiting > 0 && <button className="link inline-flex items-center gap-1" onClick={flush} disabled={busy}><RefreshCw className={`size-3.5 ${busy ? "animate-spin" : ""}`} aria-hidden />Send now</button>}
      <Link href="/offline" prefetch={false} className="link">Open offline entries</Link>
    </div>
  );
}

type InstallEvent = Event & { prompt: () => Promise<void>; userChoice: Promise<{ outcome: string }> };
export function InstallCard() {
  const [ev, setEv] = useState<InstallEvent | null>(null), [ios, setIos] = useState(false), [hidden, setHidden] = useState(true);
  useEffect(() => {
    const standalone = matchMedia("(display-mode: standalone)").matches || (navigator as { standalone?: boolean }).standalone;
    if (standalone || localStorage.getItem("oloyin-install") === "no") return;
    // eslint-disable-next-line react-hooks/set-state-in-effect -- platform detection only exists in the browser
    if (/iphone|ipad/i.test(navigator.userAgent)) { setIos(true); setHidden(false); }
    const on = (e: Event) => { e.preventDefault(); setEv(e as InstallEvent); setHidden(false); };
    window.addEventListener("beforeinstallprompt", on);
    return () => window.removeEventListener("beforeinstallprompt", on);
  }, []);
  if (hidden || (!ev && !ios)) return null;
  return (
    <div className="card mb-6 flex items-center gap-4 p-4">
      <Smartphone className="size-6 shrink-0 text-honey-600" aria-hidden />
      <p className="flex-1 text-sm">{ios ? <>Add Oloyin Foods to your phone: tap <b>Share</b>, then <b>Add to Home Screen</b>.</> : <>Put Oloyin Foods on your home screen so it opens like any other app.</>}</p>
      {ev && <button className="btn btn-primary" onClick={async () => { await ev.prompt(); await ev.userChoice; setHidden(true); }}>Install</button>}
      <button className="btn btn-quiet px-2" aria-label="Do not show again" onClick={() => { localStorage.setItem("oloyin-install", "no"); setHidden(true); }}><X className="size-4" aria-hidden /></button>
    </div>
  );
}

/** Real-time view for the owner: re-reads the page while it is on screen. */
export function AutoRefresh({ seconds = 45 }: { seconds?: number }) {
  const router = useRouter();
  useEffect(() => {
    const go = () => { if (document.visibilityState === "visible" && navigator.onLine && !document.querySelector("dialog[open]")) router.refresh(); };
    const t = setInterval(go, seconds * 1000);
    document.addEventListener("visibilitychange", go);
    return () => { clearInterval(t); document.removeEventListener("visibilitychange", go); };
  }, [router, seconds]);
  return null;
}
