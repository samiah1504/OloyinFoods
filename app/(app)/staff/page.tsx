import type { Metadata } from "next";
import Link from "next/link";
import { Filters } from "@/components/filters";
import { Badge, Card, DataTable, Empty, PageHeader, Pager } from "@/components/ui";
import { dateTime } from "@/lib/format";
import { list, pick } from "@/lib/list";
import { can, requireMe } from "@/lib/session";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Staff" };
export default async function Page({ searchParams }: { searchParams: SearchParams }) {
  const me = await requireMe("staff.view", "staff.manage"), sp = await searchParams, [r, roles] = await Promise.all([list("v_staff", sp, { search: ["full_name", "phone", "job_title", "staff_no"], filters: ["role_id", "is_active"], order: "full_name", asc: true }), pick("roles")]);
  return <><PageHeader title="Staff" actions={<><Link href="/staff/roles" className="btn btn-plain">Roles and access</Link>{can(me, "staff.manage") && <Link href="/staff/new" className="btn btn-primary">Add staff</Link>}</>} />
    <Card flush><Filters search="Search staff" selects={[{ name: "role_id", label: "Role", options: roles }, { name: "is_active", label: "Status", options: [{ value: "true", label: "Active" }, { value: "false", label: "Inactive" }] }]} /><DataTable rows={r.rows} href={(x) => `/staff/${x.id}`} empty={<Empty title="No staff found" />} cols={[{ key: "full_name", label: "Name" }, { key: "job_title", label: "Job" }, { key: "department", label: "Department" }, { key: "phone", label: "Phone" }, { key: "role", label: "Role", cell: (x) => x.role ?? "No login" }, { key: "last_seen_at", label: "Last used the app", cell: (x) => (x.profile_id ? (x.last_seen_at ? dateTime(x.last_seen_at) : "Not yet") : "–") }, { key: "is_active", label: "Status", m: "side", cell: (x) => <Badge s={x.is_active ? "active" : "inactive"} /> }]} /><Pager {...r} sp={sp} /></Card></>;
}
