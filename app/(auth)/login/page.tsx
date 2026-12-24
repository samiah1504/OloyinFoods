import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { LoginForm } from "@/components/auth-forms";
import { db } from "@/lib/supabase/server";
import type { SearchParams } from "@/lib/types";
export const metadata: Metadata = { title: "Sign in" };
export default async function Login({ searchParams }: { searchParams: SearchParams }) {
  const sp = await searchParams, { data } = await (await db()).rpc("setup_needed");
  if (data === true) redirect("/setup");
  return <LoginForm next={typeof sp.next === "string" ? sp.next : undefined} notice={sp.link === "bad" ? "That link has expired. Request a new one." : undefined} />;
}
