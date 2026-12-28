"use client";
import { useRouter } from "next/navigation";
import { useCallback, useRef, useState, useTransition } from "react";
import { OFFLINE_ACTIONS, type ActionName } from "./actions";
import { enqueue, send, type Result } from "./offline";
import { toast } from "@/components/toast";

type Opts = { success?: string; label?: string; files?: File[]; refresh?: boolean; /** awaited, so the button stays busy until any follow-up is saved */ onDone?: (data: Record<string, unknown>) => void | Promise<void>; onQueued?: () => void };

/**
 * One request key per form fill. Double taps and retries reuse it, so the
 * server records the action once; it changes after success or an edit.
 */
export function useAction(action: ActionName) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [refreshing, start] = useTransition();
  const [error, setError] = useState<{ message: string; code?: string } | null>(null);
  const last = useRef<{ key: string; body: string } | null>(null), lock = useRef(false);

  const run = useCallback(async (payload: Record<string, unknown>, o: Opts = {}): Promise<Result | null> => {
    if (lock.current) return null;
    lock.current = true; setBusy(true); setError(null);
    const body = JSON.stringify(payload);
    if (last.current?.body !== body) last.current = { key: crypto.randomUUID(), body };
    const key = last.current.key;
    try {
      const r = await send(action, payload, key, o.files);
      if (r.ok) { last.current = null; if (o.success) toast(o.success); await o.onDone?.(r.data); if (o.refresh !== false) start(() => router.refresh()); }
      else { setError({ message: r.error, code: r.code }); if (r.code === "signed_out") router.push("/login"); }
      return r;
    } catch {
      const userId = document.documentElement.dataset.user;
      if (OFFLINE_ACTIONS.includes(action) && userId) {
        await enqueue({ key, userId, action, payload, files: o.files ?? [], label: o.label ?? "Entry", createdAt: Date.now() });
        last.current = null; toast("No internet. Saved on this phone and will be sent when you are back online."); o.onQueued?.();
      } else setError({ message: "No internet connection. Nothing was saved. Try again when you are online." });
      return null;
    } finally { lock.current = false; setBusy(false); }
  }, [action, router]);
  return { run, busy: busy || refreshing, error, clear: () => setError(null) };
}
