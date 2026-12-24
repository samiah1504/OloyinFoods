import { NextResponse, type NextRequest } from "next/server";
import { z } from "zod";
import { validate } from "@/lib/actions";
import { friendly } from "@/lib/errors";
import { sameOrigin } from "@/lib/origin";
import { db } from "@/lib/supabase/server";

const Body = z.object({ action: z.string(), payload: z.unknown(), key: z.uuid() });

export async function POST(request: NextRequest) {
  if (!sameOrigin(request)) return NextResponse.json({ ok: false, error: "Request blocked." }, { status: 403 });
  const body = Body.safeParse(await request.json().catch(() => null));
  if (!body.success) return NextResponse.json({ ok: false, error: "The request was not understood." }, { status: 400 });
  const v = validate(body.data.action, body.data.payload);
  if ("error" in v) return NextResponse.json({ ok: false, error: v.error, code: "invalid" }, { status: 422 });
  const { data, error } = await (await db()).rpc(body.data.action, { p: v.data, p_key: body.data.key });
  if (error) return NextResponse.json({ ok: false, ...friendly(error) }, { status: error.code === "42501" ? 403 : 409 });
  return NextResponse.json({ ok: true, data });
}
