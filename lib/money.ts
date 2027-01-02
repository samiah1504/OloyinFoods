import type { Row } from "./types";

export type Bridge = { steps: { label: string; amount: number }[]; before: number; equipment: number; after: number; wear: number; opening: number; closing: number; /** what is held at the end, and its change over the period */ stock: Held; gear: Held };
type Held = { value: number; change: number };
const STOCK = ["1200", "1210", "1220", "1225", "1230", "1240"], GEAR = ["1500", "1590"];
const r2 = (n: number) => Math.round(n * 100) / 100 + 0; // + 0 turns -0 into 0

/**
 * Explains why profit is not the money in the bank. Every step is the movement of a group of ledger
 * accounts, so the steps always add up to the change in cash. Stock and equipment that were already owned
 * when the app was set up are left out (`ownedStock` and `ownedAssets`): no money was spent on them here.
 */
export function bridge({ pnl, start, end, cash, ownedAssets }: { pnl: Row; /** balance sheets the day before and on the last day */ start: Row; end: Row; cash: Row; ownedAssets: number }): Bridge {
  const at = (b: Row, codes: string[]) => ((b.lines ?? []) as Row[]).filter((l) => codes.includes(l.code)).reduce((s, l) => s + Number(l.amount), 0);
  const moved = (...codes: string[]) => at(end, codes) - at(start, codes), wear = Number(pnl.depreciation), profit = Number(pnl.net_profit);
  const ownerCash = Number(((cash.categories ?? []) as Row[]).find((c) => c.category === "owner_capital")?.amount ?? 0), ownedStock = moved("3000") - ownerCash - ownedAssets;
  const equipment = r2(ownedAssets - moved(...GEAR) - wear), before = r2(profit + wear), after = r2(before + equipment), opening = Number(cash.opening), closing = Number(cash.closing);
  const pick = (n: number, up: string, down: string) => ({ label: n > 0 ? up : down, amount: r2(n) });
  const steps = [
    pick(ownedStock - moved(...STOCK), "Sold from stock bought earlier", "Still in your store as materials and products"),
    pick(moved("2100", "2150") - moved("1100"), "Customers paid earlier debts or in advance", "Customers have not paid you yet"),
    pick(moved("2000", "2200", "2300"), "Bills you have not paid yet", "Paid earlier bills, or goods not yet delivered"),
    pick(moved("2400"), "Loans received", "Loans repaid"), pick(ownerCash, "Money the owner put in", "Owner's money returned"), pick(moved("3100"), "Owner's money returned", "Money the owner took out"),
  ];
  steps.push({ label: "Other", amount: r2(closing - opening - after - steps.reduce((s, x) => s + x.amount, 0)) });
  const held = (codes: string[]) => ({ value: r2(at(end, codes)), change: r2(moved(...codes)) });
  return { stock: held(STOCK), gear: held(GEAR), steps: steps.filter((s) => Math.abs(s.amount) >= 0.5), before, equipment, after, wear, opening, closing };
}
