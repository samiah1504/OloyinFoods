import { redirect } from "next/navigation";
import { can, getMe } from "@/lib/session";
export default async function Start() { const me = await getMe(); redirect(!me ? "/no-access" : can(me, "dashboard.view") ? "/dashboard" : "/home"); }
