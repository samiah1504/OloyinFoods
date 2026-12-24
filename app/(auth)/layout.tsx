import { Mark } from "@/components/icons";
export default function AuthLayout({ children }: { children: React.ReactNode }) {
  return <main className="grid min-h-dvh bg-bean-900 lg:grid-cols-[1.1fr_1fr]">
    <div className="hidden flex-col justify-between p-12 text-white lg:flex"><div className="flex items-center gap-3"><Mark className="size-10" /><span className="font-display text-2xl font-bold">Oloyin Foods</span></div><p className="max-w-md font-display text-4xl leading-tight font-semibold">From the farm gate to the customer, and every naira in between.</p><span /></div>
    <div className="flex items-start justify-center px-4 pt-[max(3rem,env(safe-area-inset-top))] pb-10 sm:items-center lg:bg-ground lg:pt-10"><div className="w-full max-w-sm"><div className="mb-8 flex items-center gap-3 text-white lg:hidden"><Mark className="size-9" /><span className="font-display text-xl font-bold">Oloyin Foods</span></div><div className="rounded-xl bg-white p-6 lg:border">{children}</div></div></div>
  </main>;
}
