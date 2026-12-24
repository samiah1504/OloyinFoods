import { NextResponse, type NextRequest } from "next/server";
import { adminDb } from "@/lib/supabase/server";
/** Called once a day by Vercel Cron: overdue invoices, maintenance, expiry, depreciation, monthly reports. */
export async function GET(request: NextRequest) {
  const secret = process.env.CRON_SECRET;
  if (!secret || request.headers.get("authorization") !== `Bearer ${secret}`) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  const { data, error } = await adminDb().rpc("run_daily_jobs");
  if (error) { console.error("daily jobs", error); return NextResponse.json({ error: "Daily jobs failed" }, { status: 500 }); }
  return NextResponse.json({ ok: true, ...data });
}
