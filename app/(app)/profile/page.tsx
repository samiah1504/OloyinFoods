import type { Metadata } from "next";
import { ChangeMyPassword } from "@/components/admin-forms";
import { Card, Facts, PageHeader } from "@/components/ui";
import { requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "My account" };
export default async function Page() { const me = await requireMe(); return <><PageHeader title="My account" /><div className="grid max-w-3xl gap-5 sm:grid-cols-2"><Card title="Details"><Facts cols={1} items={[["Name", me.full_name], ["Email", me.email], ["Role", me.role], ["Business", me.business.name]]} /></Card><Card title="Password"><ChangeMyPassword /></Card></div></>; }
