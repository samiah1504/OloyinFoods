import type { Metadata } from "next";
import Link from "next/link";
import { Card, DataTable, PageHeader } from "@/components/ui";
import { rows } from "@/lib/list";
import { requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Roles" };
export default async function Page() { const me = await requireMe("staff.view", "staff.manage"), [roles, rp, staff] = await Promise.all([rows("roles", {}, "sort"), rows("role_permissions", {}, undefined, true, 1000), rows("v_staff", {}, undefined, true, 1000)]); return <><PageHeader title="Roles and access" sub="A role is a set of permissions. Change one and everyone with it changes." back={{ href: "/staff", label: "Staff" }} actions={me.is_owner && <Link href="/staff/roles/new" className="btn btn-primary">New role</Link>} /><Card flush><DataTable rows={roles} href={(r) => (r.is_owner || !me.is_owner ? null : `/staff/roles/${r.id}`)} cols={[{ key: "name", label: "Role" }, { key: "description", label: "What they do" }, { key: "n", label: "Permissions", num: true, cell: (r) => (r.is_owner ? "All" : rp.filter((x) => x.role_id === r.id).length) }, { key: "s", label: "People", num: true, m: "side", cell: (r) => staff.filter((x) => x.role_id === r.id && x.is_active).length }]} /></Card></>; }
