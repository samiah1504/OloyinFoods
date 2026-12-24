import type { Metadata } from "next";
import Link from "next/link";
import { PageHeader } from "@/components/ui";
import { mayRead, REPORTS } from "@/lib/reports";
import { requireMe } from "@/lib/session";
export const metadata: Metadata = { title: "Reports" };
export default async function Page() {
  const me = await requireMe("reports.operations", "reports.financial");
  return <><PageHeader title="Reports" sub="Open a report, choose the dates, then download it as PDF or Excel." /><ul className="card divide-y">{REPORTS.filter((r) => mayRead(r.type, me.permissions)).map((r) => <li key={r.type}><Link href={`/reports/${r.type}`} className="flex min-h-16 flex-col justify-center px-4 py-3 hover:bg-ground/70 sm:px-5"><span className="font-semibold">{r.title}</span><span className="text-sm text-ink-2">{r.about}</span></Link></li>)}</ul></>;
}
