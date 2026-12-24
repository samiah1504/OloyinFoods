import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { RoleEditor } from "@/components/admin-forms";
import { PageHeader } from "@/components/ui";
import { row, rows } from "@/lib/list";
import { requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Role" };
export default async function Page({ params }: { params: Promise<{ id: string }> }) { const me = await requireMe("staff.manage"), { id } = await params; if (!me.is_owner) redirect("/staff/roles"); const role = id === "new" ? null : await row("roles", id); if (id !== "new" && (!role || role.is_owner)) notFound(); const [perms, on] = await Promise.all([rows("permissions", {}, "sort"), role ? rows("role_permissions", { role_id: role.id }) : []]); return <><PageHeader title={role ? role.name : "New role"} back={{ href: "/staff/roles", label: "Roles and access" }} /><RoleEditor role={role ?? undefined} perms={perms as never} granted={on.map((x) => x.permission_code)} /></>; }
