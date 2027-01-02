import type { Metadata } from "next";
import { PageHeader } from "@/components/ui";
import { requireMe } from "@/lib/session";
import { ProductEditor } from "../load";
export const metadata: Metadata = { title: "New product" };
export default async function Page() { await requireMe("production.setup"); return <><PageHeader title="New product" back={{ href: "/production/setup", label: "Products and stages" }} /><ProductEditor /></>; }
