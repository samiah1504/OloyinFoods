import { Logo } from "@/components/icons";
export default function AuthLayout({ children }: { children: React.ReactNode }) {
  return <main className="grid min-h-dvh bg-leaf-900 lg:grid-cols-[1.1fr_1fr]">
    <div className="hidden flex-col justify-between p-12 text-white lg:flex"><span /><div><Logo className="size-80" /><p className="mt-10 max-w-md font-display text-3xl leading-tight font-semibold">From the farm gate to the customer, and every naira in between.</p></div><span /></div>
    <div className="flex items-start justify-center px-4 pt-[max(3rem,env(safe-area-inset-top))] pb-10 sm:items-center lg:bg-ground lg:pt-10"><div className="w-full max-w-sm"><Logo className="mx-auto mb-6 size-44 lg:hidden" /><div className="rounded-xl bg-white p-6 lg:border">{children}</div></div></div>
  </main>;
}
