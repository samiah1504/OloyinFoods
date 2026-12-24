import { NextResponse, type NextRequest } from "next/server";
import { db } from "@/lib/supabase/server";
/** Landing point for the password reset email. */
export async function GET(request: NextRequest) {
  const q = request.nextUrl.searchParams, supabase = await db(), code = q.get("code"), hash = q.get("token_hash");
  const { error } = code ? await supabase.auth.exchangeCodeForSession(code) : hash ? await supabase.auth.verifyOtp({ type: "recovery", token_hash: hash }) : { error: true };
  return NextResponse.redirect(new URL(error ? "/login?link=bad" : "/auth/reset", request.url));
}
