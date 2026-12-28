import Link from "next/link";
import { Stat, Stats } from "./ui";
import type { Bridge } from "@/lib/money";
import { money0 } from "@/lib/format";

const Line = ({ label, amount, strong, sign = true }: { label: string; amount: number; strong?: boolean; sign?: boolean }) => <li className={`flex justify-between gap-4 py-2.5 ${strong ? "font-semibold" : ""}`}><span className={strong ? "" : "text-ink-2"}>{label}</span><span className={`num shrink-0 font-medium ${strong ? "font-semibold" : ""} ${strong && amount < 0 ? "text-bad" : ""}`}>{sign && amount > 0 ? "+" : ""}{money0(amount)}</span></li>;

/** Profit and real money side by side, and the steps from one to the other. */
export function MoneyCard({ b, label, now }: { b: Bridge; label: string; now: boolean }) {
  const profit = b.before - b.wear, gear = Math.abs(b.equipment) >= 0.5;
  return <section className="card mb-6 p-5 sm:p-6" aria-label="Profit and money">
    <h2 className="font-semibold">Profit is not the same as money in hand</h2>
    <div className="mt-4 grid grid-cols-2 gap-3"><div className="rounded-lg bg-ground p-4"><p className="text-sm text-ink-2">Profit {label}</p><p className={`num mt-1 font-display text-xl font-bold sm:text-2xl ${profit < 0 ? "text-bad" : "text-good"}`}>{money0(profit)}</p><p className="mt-1 text-sm text-ink-2">What the business earned</p></div>
      <Link href="/finance" className="rounded-lg bg-mango-100 p-4 hover:bg-mango-400/40"><p className="text-sm text-ink-2">{now ? "Money you have now" : "Money at the end"}</p><p className={`num mt-1 font-display text-xl font-bold sm:text-2xl ${b.closing < 0 ? "text-bad" : ""}`}>{money0(b.closing)}</p><p className="mt-1 text-sm text-ink-2">Bank and cash, what you can spend</p></Link></div>
    <h3 className="mt-6 text-sm font-semibold">Where the profit went</h3>
    <ul className="mt-1 divide-y text-sm">
      <Line label={gear || b.wear ? "Profit before equipment" : "Profit"} amount={b.before} strong sign={false} />
      {gear && <><Line label={b.equipment < 0 ? "Equipment bought" : "Equipment sold"} amount={b.equipment} /><Line label="Left after equipment" amount={b.after} strong sign={false} /></>}
      {b.steps.map((s) => <Line key={s.label} {...s} />)}
      <Line label={`Money you started with`} amount={b.opening} /><Line label={now ? "Money you have now" : "Money at the end"} amount={b.closing} strong sign={false} />
    </ul>
    {b.wear > 0 && <p className="mt-3 text-sm text-ink-2">Profit counts only {money0(b.wear)} for equipment {label}, because equipment lasts for years. The full price leaves your account on the day you pay.</p>}
  </section>;
}

const change = (n: number, label: string) => (Math.abs(n) < 0.5 ? `No change ${label}` : `${n > 0 ? "Up" : "Down"} ${money0(Math.abs(n))} ${label}`);
/** The four figures the owner checks every day, straight from the ledger. */
export function Position({ b, label, now, owedToYou, youOwe }: { b: Bridge; label: string; now: boolean; owedToYou: number; youOwe: number }) {
  const profit = b.before - b.wear, big = [
    { name: "Available cash", value: b.closing, sub: "Bank and cash, what you can spend", move: change(b.closing - b.opening, label), href: "/finance" },
    { name: `Net profit ${label}`, value: profit, sub: "What the business earned", move: "See where it went", href: "/reports/pnl", good: true },
    { name: "Inventory value", value: b.stock.value, sub: "Materials and products in store", move: change(b.stock.change, label), href: "/inventory/raw-materials" },
    { name: "Equipment value", value: b.gear.value, sub: "Price paid, less wear", move: change(b.gear.change, label), href: "/assets" },
  ];
  return <section aria-label="Business position">
    <h2 className="mb-3 text-lg font-semibold">{now ? "Your business right now" : `Your business at the end of ${label}`}</h2>
    <ul className="mb-3 grid grid-cols-1 gap-3 min-[360px]:grid-cols-2 lg:grid-cols-4">{big.map((x) => <li key={x.name} className="min-w-0"><Link href={x.href} className="card block h-full p-4 hover:border-mango-500"><p className="text-sm font-medium">{x.name}</p><p className={`num mt-1 font-display text-xl font-bold sm:text-2xl ${x.value < 0 ? "text-bad" : x.good && x.value > 0 ? "text-good" : ""}`}>{money0(x.value)}</p><p className="mt-1 text-sm text-ink-2">{x.sub}</p><p className="num mt-2 border-t pt-2 text-sm text-ink-2">{x.move}</p></Link></li>)}</ul>
    <Stats><Stat label="Customers owe you" value={money0(owedToYou)} sub={now ? "On invoices sent" : "On invoices, as of today"} href="/invoices?status=overdue" /><Stat label="You owe suppliers" value={money0(youOwe)} sub={now ? undefined : "As of today"} href="/suppliers" /></Stats>
  </section>;
}
