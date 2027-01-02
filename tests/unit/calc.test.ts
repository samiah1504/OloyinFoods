import { describe, expect, it } from "vitest";
import { lineTotal, marginOf, markupOf, orderTotal, round2, suggestPrice, toNum } from "@/lib/calc";
import { money, money0, qty } from "@/lib/format";
import { ACTIONS, OFFLINE_ACTIONS } from "@/lib/actions";

describe("price arithmetic", () => {
  it("markup and margin are different sums", () => {
    expect(suggestPrice(1600, "markup", 25)).toBe(2000);
    expect(suggestPrice(1600, "margin", 25)).toBe(2133.33);
    expect(markupOf(1600, 2000)).toBeCloseTo(25); expect(marginOf(1600, 2000)).toBeCloseTo(20);
  });
  it("never divides by zero", () => { expect(suggestPrice(100, "margin", 100)).toBeNaN(); expect(markupOf(0, 5)).toBe(0); expect(marginOf(5, 0)).toBe(0); });
  it("rounds halves up and reads typed amounts", () => { expect(round2(1.005)).toBe(1.01); expect(round2(-1.005)).toBe(-1.01); expect(toNum("1,250.50")).toBe(1250.5); expect(toNum("abc")).toBe(0); });
  it("adds an order", () => {
    expect(lineTotal({ quantity: 3, unit_price: 333.33, discount: 10 })).toBe(989.99);
    expect(orderTotal([{ quantity: 2, unit_price: 2600 }, { quantity: 1, unit_price: 1750 }], 500, 2500)).toEqual({ subtotal: 6950, total: 8950 });
  });
});
describe("display", () => {
  it("naira and quantities", () => { expect(money(1234.5)).toBe("₦1,234.50"); expect(money(-5)).toBe("-₦5.00"); expect(money0(1999.6)).toBe("₦2,000"); expect(qty(1250, "kg")).toBe("1,250 kg"); expect(money(null)).toBe("–"); });
});
describe("request validation", () => {
  const id = "3f1b7f8e-6f0c-4c55-9a53-0d1f0c0a1b2c";
  it("no action accepts something that is not a form", () => { for (const [name, schema] of Object.entries(ACTIONS)) for (const bad of [null, "x", 5, []]) expect(schema.safeParse(bad).success, name).toBe(false); });
  it("refuses negative, zero and non-numeric quantities and amounts", () => {
    const sale = (quantity: unknown) => ACTIONS.order_create.safeParse({ customer_id: id, items: [{ item_id: id, quantity }] }).success;
    expect(sale(2)).toBe(true); for (const q of [0, -1, "abc", NaN, Infinity]) expect(sale(q), String(q)).toBe(false);
    const pay = (amount: unknown) => ACTIONS.customer_refund.safeParse({ customer_id: id, amount, account_id: id, reason: "Overpaid" }).success;
    expect(pay(10)).toBe(true); expect(pay(-10)).toBe(false);
  });
  it("only safe actions can wait on a phone; money and approvals never can", () => { expect(OFFLINE_ACTIONS.filter((a) => /pay|decide|money|invoice|staff|role|settings|price/.test(a))).toEqual([]); });
});

describe("prices that look wrong", () => {
  it("catches the price of all the bags typed for one kilogram, and leaves normal prices alone", async () => {
    const { oddPrice } = await import("../../lib/calc"), { bags } = await import("../../lib/format");
    expect(oddPrice(500000, "kg")).toContain("too high"); expect(oddPrice(1000, "kg")).toBeNull(); expect(oddPrice(500000, "pcs")).toBeNull(); expect(oddPrice(50000, "kg", 1000)).toContain("about"); expect(oddPrice(1400, "kg", 1000)).toBeNull(); expect(oddPrice(20, "kg", 1000)).toContain("about");
    expect(bags(500, 50, "kg")).toBe("10 bags (500 kg)"); expect(bags(475, 50, "kg")).toBe("9 bags and 25 kg (475 kg)"); expect(bags(50, 50, "kg")).toBe("1 bag (50 kg)"); expect(bags(30, 50, "kg")).toBe("30 kg"); expect(bags(30, undefined, "kg")).toBe("30 kg");
  });
});
