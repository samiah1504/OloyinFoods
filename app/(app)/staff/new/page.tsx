import type { Metadata } from "next";
import { StaffForm } from "@/components/admin-forms";
import { PageHeader } from "@/components/ui";
import { pick } from "@/lib/list";
import { requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Add staff" };
export default async function Page() { const me = await requireMe("staff.manage"), [roles, departments] = await Promise.all([pick("roles", me.is_owner ? {} : { is_owner: false }), pick("departments", { is_active: true })]); return <div className="max-w-3xl"><PageHeader title="Add staff" back={{ href: "/staff", label: "Staff" }} /><StaffForm roles={roles} departments={departments} canRole today={me.today} /></div>; }
