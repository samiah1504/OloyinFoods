"use client";
import Link from "next/link";
import type { ReactNode } from "react";
export function NoteLink({ id, href, unread, children }: { id: string; href: string; unread: boolean; children: ReactNode }) {
  return <Link href={href} onClick={() => { if (unread) void fetch("/api/rpc", { method: "POST", keepalive: true, headers: { "Content-Type": "application/json" }, body: JSON.stringify({ action: "notifications_read", payload: { id }, key: crypto.randomUUID() }) }); }} className="flex gap-3 px-4 py-3.5 hover:bg-ground/70 sm:px-5"><span aria-hidden className={`mt-2 size-2 shrink-0 rounded-full ${unread ? "bg-mango-500" : "bg-transparent"}`} /><span className="min-w-0">{unread && <span className="sr-only">Unread: </span>}{children}</span></Link>;
}
