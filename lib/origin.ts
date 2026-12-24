import type { NextRequest } from "next/server";
/** Blocks cross-site form posts. Browsers always send Origin on POST. */
export function sameOrigin(r: NextRequest) {
  const o = r.headers.get("origin");
  if (!o) return false;
  try { return new URL(o).host === (r.headers.get("x-forwarded-host") ?? r.headers.get("host")); } catch { return false; }
}
