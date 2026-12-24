"use client";
import { openDB, type DBSchema } from "idb";
import { browserDb } from "./supabase/client";
import type { ActionName } from "./actions";

export type Queued = { key: string; userId: string; action: ActionName; payload: Record<string, unknown>; files: File[]; label: string; createdAt: number; error?: string };
export type Result = { ok: true; data: Record<string, unknown> } | { ok: false; error: string; code?: string };
interface Schema extends DBSchema { queue: { key: string; value: Queued }; cache: { key: string; value: unknown } }

const store = () => openDB<Schema>("oloyin", 1, { upgrade(d) { d.createObjectStore("queue", { keyPath: "key" }); d.createObjectStore("cache"); } });
const changed = () => window.dispatchEvent(new Event("oloyin-queue"));

export const enqueue = async (q: Queued) => { await (await store()).put("queue", q); changed(); };
export const queued = async () => (await (await store()).getAll("queue")).sort((a, b) => a.createdAt - b.createdAt);
export const discard = async (key: string) => { await (await store()).delete("queue", key); changed(); };
export const saveReference = async (v: unknown) => (await store()).put("cache", v, "reference");
export const readReference = async <T,>() => (await (await store()).get("cache", "reference")) as T | undefined;
/** Called on sign-out: shared phones must not show the last person's lists. Unsent work stays, tied to its owner. */
export const clearReference = async () => { await (await store()).delete("cache", "reference"); };

async function shrink(f: File): Promise<File> {
  if (!f.type.startsWith("image/") || f.size < 600_000) return f;
  try {
    const b = await createImageBitmap(f), s = Math.min(1, 1800 / Math.max(b.width, b.height)), c = document.createElement("canvas");
    c.width = b.width * s; c.height = b.height * s; c.getContext("2d")!.drawImage(b, 0, 0, c.width, c.height);
    const blob = await new Promise<Blob | null>((r) => c.toBlob(r, "image/jpeg", 0.82));
    return blob && blob.size < f.size ? new File([blob], f.name.replace(/\.\w+$/, "") + ".jpg", { type: "image/jpeg" }) : f;
  } catch { return f; }
}
export async function upload(files: File[], key: string) {
  if (!files.length) return [];
  const db = browserDb(), { data } = await db.auth.getClaims();
  const me = document.documentElement.dataset.business;
  if (!data?.claims || !me) throw new Error("Please sign in again to upload files.");
  const out = [];
  for (const [i, raw] of files.entries()) {
    if (raw.size > 10_485_760 && !raw.type.startsWith("image/")) throw new Error(`${raw.name} is larger than 10 MB.`);
    const f = await shrink(raw), ext = f.type === "application/pdf" ? "pdf" : f.type.split("/")[1] || "jpg";
    // The name comes from the request key, so a retry finds the file already there
    const path = `${me}/${data.claims.sub}/${key}-${i}.${ext}`;
    const { error } = await db.storage.from("documents").upload(path, f, { contentType: f.type });
    if (error && !/exists/i.test(error.message)) { if (error instanceof TypeError || /fetch/i.test(error.message)) throw new TypeError(error.message); throw new Error(/mime/i.test(error.message) ? "Only photos and PDF files can be attached." : "The file could not be uploaded."); }
    out.push({ path, name: raw.name, mime: f.type, size: f.size });
  }
  return out;
}

/** Sends one action. A TypeError means the network failed and the caller may queue it. */
export async function send(action: ActionName, payload: Record<string, unknown>, key: string, files: File[] = []): Promise<Result> {
  try {
    const attachments = await upload(files, key);
    const r = await fetch("/api/rpc", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ action, key, payload: attachments.length ? { ...payload, attachments } : payload }) });
    if (r.status >= 502) throw new TypeError("offline");
    return await r.json();
  } catch (e) {
    if (e instanceof TypeError || e instanceof SyntaxError) throw new TypeError("offline");
    return { ok: false, error: e instanceof Error ? e.message : "Something went wrong." };
  }
}

let running = false;
/** Sends waiting items in order with their original keys, so nothing is ever recorded twice. */
export async function sync(userId: string): Promise<{ sent: number; failed: number }> {
  if (running) return { sent: 0, failed: 0 };
  running = true;
  let sent = 0, failed = 0;
  try {
    for (const q of (await queued()).filter((x) => x.userId === userId && !x.error)) {
      let r: Result;
      try { r = await send(q.action, q.payload, q.key, q.files); } catch { break; }
      if (r.ok) { await discard(q.key); sent++; }
      else if (r.code === "signed_out") break;
      else { await enqueue({ ...q, error: r.error }); failed++; }
    }
  } finally { running = false; }
  return { sent, failed };
}
