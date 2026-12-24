import { NextResponse, type NextRequest } from "next/server";
import { z } from "zod";
import { validate } from "@/lib/actions";
import { friendly } from "@/lib/errors";
import { sameOrigin } from "@/lib/origin";
import { can, getMe } from "@/lib/session";
import { adminDb, db } from "@/lib/supabase/server";

const Body = z.object({ mode: z.enum(["save", "password"]), key: z.uuid(), payload: z.record(z.string(), z.unknown()), email: z.union([z.email(), z.literal("")]).optional(), password: z.string().max(72).optional() });
const no = (error: string, status = 400) => NextResponse.json({ ok: false, error }, { status });

/** Creating a login or changing its password needs the service key, so it happens here and nowhere else. */
export async function POST(request: NextRequest) {
  if (!sameOrigin(request)) return no("Request blocked.", 403);
  const me = await getMe();
  if (!me || !can(me, "staff.manage")) return no("You do not have permission to manage staff.", 403);
  const b = Body.safeParse(await request.json().catch(() => null));
  if (!b.success) return no("Please check the email address and the form.");
  const user = await db(), { mode, key, payload, email, password } = b.data;

  if (mode === "password") {
    if (!password || password.length < 8) return no("The password needs at least 8 characters.");
    const { data } = await user.from("v_staff").select("profile_id,is_owner,full_name,role_id").eq("id", String(payload.id)).maybeSingle();
    if (!data?.profile_id) return no("This person does not have a login.");
    if (data.is_owner && !me.is_owner) return no("Only the owner can change this password.", 403);
    if (!me.is_owner) { // otherwise a manager could sign in as someone with more access than their own
      const [r, o] = await Promise.all([user.from("role_permissions").select("permission_code").eq("role_id", data.role_id), user.from("user_permission_overrides").select("permission_code").eq("user_id", data.profile_id).eq("allowed", true)]);
      if (r.error || o.error || [...r.data, ...o.data].some((x) => !can(me, x.permission_code))) return no("Only the owner can change this password.", 403);
    }
    const { error } = await adminDb().auth.admin.updateUserById(data.profile_id, { password });
    if (error) return no(error.message);
    await adminDb().from("audit_logs").insert({ business_id: me.business.id, user_id: me.id, action: "update", entity_type: "staff", entity_id: payload.id, summary: `Password changed for ${data.full_name}` });
    return NextResponse.json({ ok: true, data: { id: payload.id } });
  }

  const v = validate("staff_save", payload);
  if ("error" in v) return no(v.error, 422);
  let created: string | undefined;
  if (email) {
    if (!password || password.length < 8) return no("The password needs at least 8 characters.");
    if (!payload.role_id) return no("Choose a role for this login.");
    const { data, error } = await adminDb().auth.admin.createUser({ email, password, email_confirm: true });
    if (error) return no(/registered|exists/i.test(error.message) ? "That email already has a login." : error.message);
    created = data.user.id;
  }
  const { data, error } = await user.rpc("staff_save", { p: { ...v.data, ...(created ? { user_id: created } : {}) }, p_key: key });
  if (error) { if (created) await adminDb().auth.admin.deleteUser(created); return no(friendly(error).error, 409); }
  // The database already refuses inactive staff; the ban also ends their sessions
  const { data: s } = await user.from("v_staff").select("profile_id,is_active").eq("id", data.id).maybeSingle();
  if (s?.profile_id && payload.id) await adminDb().auth.admin.updateUserById(s.profile_id, { ban_duration: s.is_active ? "none" : "876000h" });
  return NextResponse.json({ ok: true, data });
}
