import { timingSafeEqual } from "node:crypto";
import { NextResponse, type NextRequest } from "next/server";
import { z } from "zod";
import { sameOrigin } from "@/lib/origin";
import { adminDb } from "@/lib/supabase/server";

const Body = z.object({ business: z.string().trim().min(2).max(120), full_name: z.string().trim().min(2).max(120), email: z.email().trim(), password: z.string().min(8).max(72), token: z.string() });
const no = (error: string, status = 400) => NextResponse.json({ ok: false, error }, { status });

/** First-run only: creates the owner login and the business. */
export async function POST(request: NextRequest) {
  if (!sameOrigin(request)) return no("Request blocked.", 403);
  const want = process.env.SETUP_TOKEN;
  if (!want) return no("Set the SETUP_TOKEN environment variable first.", 503);
  const b = Body.safeParse(await request.json().catch(() => null));
  if (!b.success) return no("Please check the form.");
  const a = Buffer.from(b.data.token), w = Buffer.from(want);
  if (a.length !== w.length || !timingSafeEqual(a, w)) return no("The setup code is not correct.", 403);
  const db = adminDb();
  if ((await db.rpc("setup_needed")).data !== true) return no("This system has already been set up.", 409);
  const { data, error } = await db.auth.admin.createUser({ email: b.data.email, password: b.data.password, email_confirm: true });
  if (error) return no(error.message);
  const r = await db.rpc("bootstrap_business", { p_user: data.user.id, p_name: b.data.business, p_full_name: b.data.full_name });
  if (r.error) { await db.auth.admin.deleteUser(data.user.id); return no(r.error.message, 409); }
  return NextResponse.json({ ok: true });
}
