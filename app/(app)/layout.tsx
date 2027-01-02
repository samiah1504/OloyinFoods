import { after } from "next/server";
import { Shell } from "@/components/shell";
import { OfflineBar } from "@/components/pwa";
import { Toaster } from "@/components/toast";
import { can, requireMe } from "@/lib/session";
import { db } from "@/lib/supabase/server";

export default async function AppLayout({ children }: { children: React.ReactNode }) {
  const me = await requireMe(), supabase = await db();
  let approvals = 0;
  if (can(me, "purchases.approve", "production.approve", "expenses.approve", "inventory.approve", "costs.approve")) approvals = (await supabase.from("v_approvals").select("id", { count: "exact", head: true })).count ?? 0;
  after(async () => { await supabase.rpc("touch_seen"); });
  return <div className="lg:pl-60">
    <a href="#main" className="sr-only z-50 rounded bg-white px-4 py-2 focus:not-sr-only focus:fixed focus:top-2 focus:left-2">Skip to content</a>
    <Shell name={me.full_name} role={me.role} business={me.business.name} perms={me.permissions} unread={me.unread} approvals={approvals} userId={me.id} />
    <OfflineBar userId={me.id} businessId={me.business.id} />
    <main id="main" className="mx-auto max-w-7xl px-4 pt-5 pb-28 sm:px-6 lg:px-8 lg:pt-8 lg:pb-12">{children}</main>
    <Toaster />
  </div>;
}
