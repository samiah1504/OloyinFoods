import "server-only";
import { cache } from "react";
import { redirect } from "next/navigation";
import { db } from "./supabase/server";
import type { Me } from "./types";

export const getMe = cache(async (): Promise<Me | null> => {
  const { data, error } = await (await db()).rpc("get_me");
  if (error) throw new Error(error.message);
  return data as Me | null;
});

export const can = (me: Me, ...perms: string[]) => perms.some((p) => me.permissions.includes(p));

/** Any one of the permissions opens the page. The database enforces the same rule on the data. */
export async function requireMe(...perms: string[]): Promise<Me> {
  const me = await getMe();
  if (!me) redirect("/no-access");
  if (perms.length && !can(me, ...perms)) redirect("/home?denied=1");
  return me;
}
