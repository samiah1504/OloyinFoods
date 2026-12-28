import { describe, expect, it } from "vitest";
import { bridge } from "@/lib/money";
const sheet = (x: Record<string, number>) => ({ lines: Object.entries(x).map(([code, amount]) => ({ code, amount })) });
describe("where the profit went", () => {
  it("adds up from profit to cash", () => {
    const b = bridge({ pnl: { net_profit: 590_000, depreciation: 10_000 }, start: sheet({ "1200": 50_000, "3000": 150_000 }), end: sheet({ "1200": 250_000, "1100": 30_000, "1500": 600_000, "1590": -10_000, "2000": 80_000, "3000": 150_000, "3100": -40_000 }), cash: { opening: 200_000, closing: 10_000, categories: [] }, ownedAssets: 0 });
    expect([b.before, b.equipment, b.after]).toEqual([600_000, -600_000, 0]);
    expect(b.steps.map((s) => s.amount)).toEqual([-200_000, -30_000, 80_000, -40_000]);
    expect(b.opening + b.after + b.steps.reduce((s, x) => s + x.amount, 0)).toBe(b.closing);
    expect(b.stock).toEqual({ value: 250_000, change: 200_000 }); expect(b.gear).toEqual({ value: 590_000, change: 590_000 });
  });
  it("does not count things already owned as money spent", () => {
    const b = bridge({ pnl: { net_profit: 0, depreciation: 0 }, start: sheet({}), end: sheet({ "1210": 50_000, "1500": 120_000, "3000": 170_000 }), cash: { opening: 0, closing: 0, categories: [] }, ownedAssets: 120_000 });
    expect(b.steps).toEqual([]); expect(b.equipment).toBe(0); expect(Object.is(b.after, 0)).toBe(true);
  });
});
