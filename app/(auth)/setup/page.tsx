import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { SetupForm } from "@/components/auth-forms";
import { db } from "@/lib/supabase/server";
export const metadata: Metadata = { title: "Set up" };
export const dynamic = "force-dynamic";
export default async function Page() { const { data } = await (await db()).rpc("setup_needed"); if (data !== true) redirect("/login"); return <SetupForm />; }
