import { beforeAll, describe, expect, it } from "vitest";
import { randomUUID } from "node:crypto";
import { checkBooks, daysAgo, makeBusiness, today, type Biz, type Json } from "./helpers";

/** The numbered scenarios of section 19 of the production enhancement. */
type Kit = { b: Biz; type: Record<string, string>; worker: (n: string) => Promise<string>; product: (name: string, raw: string, stages: Json[], extra?: Json) => Promise<{ id: string; base: string; stages: { id: string; output_item_id: string }[] }>; pack: (product: string, quantity: number, extra?: Json) => Promise<string>; job: (stage: string, quantity: number, extra?: Json) => Promise<string>; stock: (item: string) => Promise<{ on_hand: number; value: number; avg_cost: number; available: number }>; processed: (item: string) => Promise<Json[]> };
async function kit(): Promise<Kit> {
  const b = await makeBusiness(), o = b.owner;
  await o.ok("money_record", { kind: "capital", amount: 9000000, account_id: b.ref.cash["Bank account"], description: "Start-up capital" });
  const type = Object.fromEntries((await o.rows("process_types")).map((t) => [t.name, t.id]));
  return {
    b, type,
    worker: async (n) => (await o.ok("staff_save", { full_name: n })).id,
    product: async (name, raw, stages, extra = {}) => { const { id } = await o.ok("product_save", { name, raw_item_id: raw, stages, ...extra }); const p = await o.one("v_products", { id }); return { id, base: p.base_item_id, stages: p.stages }; },
    pack: async (product_id, quantity, extra = {}) => (await o.ok("pack_save", { product_id, quantity, ...extra })).item_id,
    job: async (stage_id, quantity, extra = {}) => (await o.ok("job_start", { stage_id, quantity, warehouse_id: b.ref.store, started_on: today, ...extra })).id,
    stock: async (id) => o.one("v_stock", { id }), processed: async (item_id) => o.rows("v_processed", { item_id }),
  };
}
const opening = (k: Kit, item_id: string, quantity: number, unit_cost: number) => k.b.owner.ok("adjustment_create", { item_id, warehouse_id: k.b.ref.store, kind: "opening", quantity, unit_cost, reason: "Opening stock" });

describe("tests 1, 2 and 5: three bags of beans", () => {
  let k: Kit, raw: string, p: Awaited<ReturnType<Kit["product"]>>, lots: Json[], jobs: string[], ada: string, bola: string, chidi: string;
  const entry = (job_id: string, output_qty: number, entry_date: string) => k.b.owner.ok("job_entry", { job_id, output_qty, entry_date });
  beforeAll(async () => {
    k = await kit(); raw = await k.b.item("Oloyin beans", "raw_material");
    for (let i = 0; i < 3; i++) await k.b.buy(raw, 50, 2000, { purchase_date: daysAgo(6) });
    p = await k.product("Picked beans", raw, [{ process_type_id: k.type.Picking, output_name: "Picked beans (bulk)" }], { expected_yield_pct: 75 });
    [ada, bola, chidi] = [await k.worker("Ada"), await k.worker("Bola"), await k.worker("Chidi")]; lots = await k.b.owner.rows("v_raw_lots", { item_id: raw });
  });

  it("each delivery is its own lot with its supplier, and a bag is given to each worker", async () => {
    expect(lots).toHaveLength(3); expect(lots.every((l) => l.supplier && l.unit_cost === 2000 && l.available === 50)).toBe(true);
    jobs = []; for (const [i, w] of [ada, bola, chidi].entries()) jobs.push(await k.job(p.stages[0].id, 50, { worker_id: w, lot_id: lots[i].lot_id, bag_ref: `BNS-00${i + 1}`, started_on: daysAgo(5) }));
    expect((await k.stock(raw)).on_hand).toBe(0); await checkBooks(k.b);
  });
  it("a worker cannot hold two bags, and a reference is used once", async () => {
    await opening(k, raw, 50, 2000);
    await k.b.owner.fail("job_start", { stage_id: p.stages[0].id, quantity: 50, worker_id: ada, warehouse_id: k.b.ref.store }, /Ada still has BNS-001 open/);
    const d = await k.worker("Dayo"); await k.b.owner.fail("job_start", { stage_id: p.stages[0].id, quantity: 50, worker_id: d, warehouse_id: k.b.ref.store, bag_ref: "bns-001" }, /already been used/);
    // two managers press at the same moment
    const two = await Promise.all([1, 2].map(() => k.b.owner.raw("job_start", { stage_id: p.stages[0].id, quantity: 10, worker_id: d, warehouse_id: k.b.ref.store })));
    expect(two.filter((r) => !r.error)).toHaveLength(1); await k.b.owner.ok("job_cancel", { id: two.find((r) => !r.error)!.data.id, reason: "Test only" });
    expect((await k.stock(raw)).on_hand).toBe(50); await checkBooks(k.b);
  });
  it("daily output enters processed stock while the bag stays open, traceable to it", async () => {
    await entry(jobs[0], 12, daysAgo(5)); await entry(jobs[0], 10, daysAgo(4));
    const j = await k.b.owner.one("v_jobs", { id: jobs[0] }); expect(j).toMatchObject({ status: "active", output_qty: 22, days_worked: 2, per_day: 11, remaining: 28, yield_pct: 44 });
    const s = await k.processed(p.base); expect(s).toHaveLength(1); expect(s[0]).toMatchObject({ quantity: 22, bag_ref: "BNS-001", worker: "Ada", ready: true, job_status: "active", supplier: lots[0].supplier });
    expect((await k.b.owner.rows("v_stock", { item_type: "finished_good" }))).toHaveLength(0);
    await k.b.owner.fail("job_entry", { job_id: jobs[0], output_qty: 29 }, /more than was given out/); await checkBooks(k.b);
  });
  it("a wrong day is crossed out, not erased", async () => {
    const { id } = await entry(jobs[1], 30, daysAgo(4)); await k.b.owner.ok("job_entry_void", { id, reason: "Typed 30 instead of 3" }); await entry(jobs[1], 3, daysAgo(4));
    expect((await k.b.owner.one("v_jobs", { id: jobs[1] })).output_qty).toBe(3); expect(await k.b.owner.rows("v_job_entries", { job_id: jobs[1] })).toHaveLength(2); await checkBooks(k.b);
  });
  it("40 + 37 + 33 = 110kg, and ₦325,000 over it is ₦2,954.55 a kg", async () => {
    await entry(jobs[0], 18, daysAgo(3)); await entry(jobs[1], 34, daysAgo(3)); await entry(jobs[2], 33, daysAgo(3));
    await k.b.owner.ok("job_cost_add", { job_ids: [jobs[0], jobs[1]], amount: 15000, description: "Sacks and water", account_id: k.b.ref.cash["Bank account"] });
    for (const id of jobs) await k.b.owner.ok("job_finish", { id, completed_on: daysAgo(3) });
    let s = await k.stock(p.base); expect(s.on_hand).toBe(110); expect(Number(s.value)).toBe(315000); await checkBooks(k.b);
    await k.b.owner.ok("job_cost_add", { job_ids: [jobs[2]], amount: 10000, description: "Late bill for the last bag", account_id: k.b.ref.cash["Bank account"] }); // after the bag was finished
    s = await k.stock(p.base); expect(Number(s.value)).toBe(325000); expect(Number(s.avg_cost)).toBeCloseTo(2954.5455, 3);
    expect((await k.b.owner.one("v_jobs", { id: jobs[1] }))).toMatchObject({ yield_pct: 74, loss_qty: 13, status: "completed", days: 3 }); await checkBooks(k.b);
  });
  it("the standard cost is a weighted average, approved separately, and old bags keep their cost", async () => {
    const r = (await k.b.owner.db.rpc("get_cost_review", { p_product: p.id, p_method: "last_30" })).data;
    expect(r).toMatchObject({ records: 3, input_cost: 325000, output_qty: 110, unit_cost: 2954.5455 });
    await k.b.owner.ok("standard_cost_approve", { product_id: p.id, method: "last_30", seen_cost: r.unit_cost }); await k.b.owner.ok("standard_cost_approve", { product_id: p.id, method: "manual", unit_cost: 3100, note: "Rainy season" });
    const v = await k.b.owner.rows("v_standard_costs", { product_id: p.id }); expect(v).toHaveLength(2); expect(v.find((x) => !x.effective_to)).toMatchObject({ unit_cost: 3100, previous_cost: 2954.5455 });
    expect(Number((await k.stock(p.base)).value)).toBe(325000); expect(Number((await k.b.owner.one("v_jobs", { id: jobs[0] })).unit_cost)).toBe(Number(((100000 + 7500) / 40).toFixed(4)));
  });
  it("productivity and yield reports agree, and hold no wages", async () => {
    const r = await k.b.owner.report("factory"); expect(r).toMatchObject({ assigned: 3, completed: 3, open: 0, yield_pct: 73.3 });
    expect(r.by_worker.find((w: Json) => w.name === "Ada")).toMatchObject({ assigned: 1, completed: 1, issued: 50, output: 40, yield_pct: 80, days: 3, per_day: 13.33, avg_days: 3 });
    expect(r.by_product[0]).toMatchObject({ output: 110, issued: 150 }); expect(r.by_month.reduce((s: number, x: Json) => s + Number(x.output), 0)).toBe(110); expect(r.entries).toHaveLength(6); expect(JSON.stringify(r)).not.toMatch(/wage|salary|cost/i);
    const c = await k.b.owner.report("costing"); expect(c.by_product[0]).toMatchObject({ material: 300000, other: 25000, total: 325000, average: 2954.55, standard: 3100, yield_variance: -1.7 });
  });
});

describe("tests 3 and 4: one batch packed on three days, the rest in a drum", () => {
  let k: Kit, p: Awaited<ReturnType<Kit["product"]>>, two: string, five: string, nylon: string, lot: string, drum: string;
  const pack = (lines: Json[], extra: Json = {}) => k.b.owner.ok("packing_record", { product_id: p.id, source_lot_id: lot, warehouse_id: k.b.ref.store, lines, ...extra });
  const left = async () => Number((await k.b.owner.one("v_processed", { lot_id: lot })).quantity);
  beforeAll(async () => {
    k = await kit(); const raw = await k.b.item("Beans", "raw_material"); nylon = await k.b.item("Nylon", "packaging", "pcs"); await k.b.buy(raw, 60, 1000); await k.b.buy(nylon, 100, 50);
    p = await k.product("Picked beans", raw, [{ process_type_id: k.type.Picking }]); two = await k.pack(p.id, 2, { materials: [{ item_id: nylon, quantity: 1 }] }); five = await k.pack(p.id, 5, { materials: [{ item_id: nylon, quantity: 1 }] });
    const j = await k.job(p.stages[0].id, 60, { worker_id: await k.worker("Ada"), bag_ref: "BNS-9" }); await k.b.owner.ok("job_entry", { job_id: j, output_qty: 50 }); await k.b.owner.ok("job_finish", { id: j });
    lot = (await k.b.owner.one("v_jobs", { id: j })).output_lot_id;
  });
  it("50 → 30 → 15 → 5, three activities on one batch", async () => {
    await pack([{ item_id: two, packs: 10 }]); expect(await left()).toBe(30); expect((await k.stock(two)).on_hand).toBe(10); await checkBooks(k.b);
    await pack([{ item_id: five, packs: 3 }]); expect(await left()).toBe(15); expect((await k.stock(five)).on_hand).toBe(3);
    await pack([{ item_id: two, packs: 5 }]); expect(await left()).toBe(5); expect((await k.stock(two)).on_hand).toBe(15);
    const s = await k.b.owner.rows("v_packing", { source_lot_id: lot }); expect(s).toHaveLength(3); expect(s.map((x) => x.remaining_after).sort((a, z) => a - z)).toEqual([5, 15, 30]); expect(s.every((x) => x.source_lot === "BNS-9")).toBe(true);
    expect(await k.b.owner.one("v_processed", { lot_id: lot })).toMatchObject({ quantity_produced: 50, packed: 45, quantity: 5, status: "part_packed" });
    expect(Number((await k.stock(two)).avg_cost)).toBe(2450); expect(Number((await k.stock(five)).avg_cost)).toBe(6050); expect((await k.stock(nylon)).on_hand).toBe(82); await checkBooks(k.b);
  });
  it("the last 5kg stand in a sealed drum, still bulk, still usable", async () => {
    drum = (await k.b.owner.ok("container_save", { warehouse_id: k.b.ref.store, kind: "Sealed drum", ref: "DR-01", location: "Store room B" })).id;
    await k.b.owner.fail("storage_put", { lot_id: lot, container_id: drum, quantity: 6 }, /Only 5/); await k.b.owner.ok("storage_put", { lot_id: lot, container_id: drum, quantity: 5 });
    expect((await k.b.owner.one("v_processed", { lot_id: lot }))).toMatchObject({ quantity: 5, loose: 0, places: [expect.objectContaining({ ref: "DR-01", location: "Store room B", quantity: 5 })] });
    expect((await k.b.owner.rows("v_stock", { item_type: "finished_good" })).reduce((s, x) => s + Number(x.on_hand), 0)).toBe(18);
    await k.b.owner.fail("packing_record", { product_id: p.id, source_lot_id: lot, warehouse_id: k.b.ref.store, lines: [{ item_id: two, packs: 3 }] }, /need 6 kg, but only 5 kg/);
    await pack([{ item_id: two, packs: 2 }], { container_id: drum }); expect(await left()).toBe(1); expect((await k.b.owner.one("v_containers", { id: drum })).holds).toBe(1); await checkBooks(k.b);
  });
  it("opens 2kg packs to make 5kg packs, with loss, leftover and new bags counted", async () => {
    const before = await k.stock(five); await k.b.owner.fail("packing_record", { kind: "repack", product_id: p.id, warehouse_id: k.b.ref.store, opened: [{ item_id: two, packs: 2 }], lines: [{ item_id: five, packs: 1 }] }, /need 5/);
    const r = await k.b.owner.ok("packing_record", { kind: "repack", product_id: p.id, warehouse_id: k.b.ref.store, opened: [{ item_id: two, packs: 6 }], recovered_qty: 11.5, wastage_reason: "Spilled while opening", lines: [{ item_id: five, packs: 2 }] });
    expect(await k.b.owner.one("v_packing", { id: r.id })).toMatchObject({ kind: "repack", opened_qty: 12, recovered_qty: 11.5, material_qty: 10, wastage_qty: 0.5, leftover_qty: 1.5, old_packaging_cost: 300 });
    expect((await k.stock(two)).on_hand).toBe(11); expect((await k.stock(five)).on_hand).toBe(Number(before.on_hand) + 2); expect(Number((await k.stock(p.base)).on_hand)).toBe(2.5); await checkBooks(k.b);
    const five2 = await k.b.owner.rows("v_packing_lines", { session_id: r.id }); expect(Number(five2[0].unit_cost)).toBe(6050); // 5kg × ₦1,200 + one new bag
  });
  it("a packing entered by mistake is reversed; one already sold is not", async () => {
    const r = await pack([], { lines: [], source_lot_id: lot }).catch((e) => e); expect(String(r)).toMatch(/number of packs/);
    const one = await k.pack(p.id, 1); const s = await k.b.owner.ok("packing_record", { product_id: p.id, source_lot_id: lot, warehouse_id: k.b.ref.store, lines: [{ item_id: one, packs: 1 }] }); expect(await left()).toBe(0);
    await k.b.owner.ok("packing_reverse", { id: s.id, reason: "Entered twice" }); expect(await left()).toBe(1); expect((await k.stock(one)).on_hand).toBe(0); await checkBooks(k.b);
    await k.b.owner.ok("adjustment_create", { item_id: five, warehouse_id: k.b.ref.store, kind: "damage", quantity: 5, reason: "Torn" });
    const all = await k.b.owner.rows("v_packing", { source_lot_id: lot }); await k.b.owner.fail("packing_reverse", { id: all.find((x) => x.summary.startsWith("3 ×"))!.id, reason: "Too late" }, /already been sold, moved or used/);
  });
  it("traces a pack back to its supplier and on to the customer", async () => {
    const t = (await k.b.owner.db.rpc("get_trace", { p_lot: lot })).data; expect(t.from[0]).toMatchObject({ item: "Beans", supplier: expect.stringContaining("Supplier") }); expect(t.from[0].purchase_no).toBeTruthy(); expect(t.into.length).toBeGreaterThanOrEqual(5);
  });
});

describe("tests 6, 7 and 8: pack prices and selling at a loss", () => {
  let k: Kit, p: Awaited<ReturnType<Kit["product"]>>, two: string, cust: string, old: Json, raw: string;
  const line = async (item: string) => k.b.owner.one("v_packs", { item_id: item });
  beforeAll(async () => { k = await kit(); raw = await k.b.item("Raw egusi", "raw_material"); p = await k.product("Egusi", raw, [{ process_type_id: k.type.Sorting, needs_worker: false }]); cust = await k.b.save("customers", { full_name: "Mama Tola", phone: "08035550000", category: "retail" }); });

  it("only the material grows with the pack: 2,000, 3,500 and 6,400", async () => {
    await k.b.owner.ok("standard_cost_approve", { product_id: p.id, method: "manual", unit_cost: 500, note: "Starting point" });
    const ids: string[] = []; for (const [q, packaging_cost, amount] of [[2, 500, 500], [5, 500, 500], [10, 700, 700]]) ids.push(await k.pack(p.id, q, { packaging_cost, other_costs: [{ name: "Handling", amount }] }));
    expect(await Promise.all(ids.map(async (i) => { const x = await line(i); return [x.material_cost, x.packaging_cost, x.other_cost, x.total_cost].map(Number); }))).toEqual([[1000, 500, 500, 2000], [2500, 500, 500, 3500], [5000, 700, 700, 6400]]);
    two = ids[0]; await k.b.owner.fail("pack_save", { product_id: p.id, quantity: 2 }, /already/);
    const id = (await line(ids[2])).id; await k.b.owner.ok("pack_save", { id, quantity: 10, is_active: false }); expect((await line(ids[2])).is_active).toBe(false); await k.b.owner.ok("pack_save", { id, quantity: 10, is_active: true });
  });
  it("one new price covers every batch and store; old invoices keep theirs", async () => {
    await k.b.owner.ok("prices_save", { items: [{ item_id: two, price_list_id: k.b.ref.list.retail, price: 2500 }, { item_id: two, price_list_id: k.b.ref.list.wholesale, price: 2300 }] });
    await opening(k, two, 60, 2000); await opening(k, two, 50, 2000);
    const shop = await k.b.save("warehouses", { name: "Shop", code: "SHOP" }); await k.b.owner.ok("stock_transfer", { from_warehouse_id: k.b.ref.store, to_warehouse_id: shop, items: [{ item_id: two, quantity: 20 }] });
    old = await k.b.owner.ok("order_create", { customer_id: cust, items: [{ item_id: two, quantity: 10 }] }); await k.b.owner.ok("order_confirm", { id: old.id }); const inv = await k.b.owner.ok("invoice_create", { order_id: old.id, issue: true }); await k.b.owner.ok("order_dispatch", { id: old.id });
    const cut = { items: [{ item_id: two, price_list_id: k.b.ref.list.retail, price: 1700 }] };
    await k.b.owner.fail("prices_save", cut, /costs ₦2,000.*₦1,700\.00 loses ₦300.*15\.0%/); await k.b.owner.fail("prices_save", { ...cut, confirm_duplicate: true }, /reason/i);
    await k.b.owner.ok("prices_save", { ...cut, confirm_duplicate: true, note: "Market price fell" });
    expect((await line(two)).prices).toEqual({ retail: 1700, wholesale: 2300 });
    for (const w of [k.b.ref.store, shop]) { const o = await k.b.owner.ok("order_create", { customer_id: cust, warehouse_id: w, items: [{ item_id: two, quantity: 1 }] }); expect((await k.b.owner.one("v_order_items", { order_id: o.id })).unit_price).toBe(1700); await k.b.owner.ok("order_cancel", { id: o.id, reason: "Test only" }); }
    expect((await k.b.owner.one("v_invoices", { id: inv.id })).total_amount).toBe(25000);
    const h = (await k.b.owner.rows("v_price_history", { item_id: two })).find((x) => Number(x.price) === 1700); expect(h).toMatchObject({ previous_price: 2500, note: "Market price fell", below_cost: true, stock_cost: 2000, profit: -300 });
    expect(Number((await k.stock(two)).avg_cost)).toBe(2000); // the cost is not touched
    const r = await k.b.owner.report("pricing"); expect(r.below_cost[0]).toMatchObject({ price: 1700, loss: 300, loss_pct: 15 }); expect(r.cuts[0]).toMatchObject({ previous: 2500, price: 1700 });
  });
  it("100 packs at ₦1,700 that cost ₦2,000 lose ₦30,000", async () => {
    await k.b.owner.ok("stock_transfer", { from_warehouse_id: (await k.b.owner.one("warehouses", { code: "SHOP" })).id, to_warehouse_id: k.b.ref.store, items: [{ item_id: two, quantity: 20 }] });
    const before = await k.b.owner.report("pnl"), o = await k.b.owner.ok("order_create", { customer_id: cust, items: [{ item_id: two, quantity: 100 }] }); await k.b.owner.ok("order_confirm", { id: o.id });
    expect(await k.stock(two)).toMatchObject({ on_hand: 100, available: 0 }); await k.b.owner.ok("invoice_create", { order_id: o.id, issue: true }); await k.b.owner.ok("order_dispatch", { id: o.id });
    const a = await k.b.owner.report("pnl"); expect([a.net_revenue - before.net_revenue, a.cogs - before.cogs, a.gross_profit - before.gross_profit]).toEqual([170000, 200000, -30000]); await checkBooks(k.b);
  });
  it("a write-down is its own approved record and leaves the original cost in the history", async () => {
    await opening(k, two, 10, 2000); const acc = await k.b.staff("general_manager"), w = await acc.ok("writedown_create", { item_id: two, unit_value: 1700, reason: "Market price fell" }); expect(w.amount).toBe(3000);
    await acc.fail("writedown_decide", { id: w.id, approve: true }, /own/); expect(Number((await k.stock(two)).value)).toBe(20000);
    await k.b.owner.ok("writedown_decide", { id: w.id, approve: true }); expect(Number((await k.stock(two)).value)).toBe(17000); expect((await k.stock(two)).on_hand).toBe(10);
    expect(await k.b.owner.one("v_writedowns", { id: w.id })).toMatchObject({ cost_before: 20000, amount: 3000, status: "approved" }); expect((await k.b.owner.report("pnl")).lines.find((l: Json) => l.code === "5300").amount).toBe(3000); await checkBooks(k.b);
  });
});

describe("tests 9, 10 and 11: liquids, several stages, integrity", () => {
  let k: Kit; beforeAll(async () => { k = await kit(); });
  it("100L of palm oil: 10 × 5L and 20 × 1L leave 30L", async () => {
    const oil = await k.b.item("Palm oil", "raw_material", "L"); await k.b.buy(oil, 100, 1500); const p = await k.product("Red palm oil", oil, [], { packing_type_id: k.type.Bottling });
    const five = await k.pack(p.id, 5), one = await k.pack(p.id, 1), half = await k.pack(p.id, 500, { unit_id: k.b.ref.unit.ml }); expect(Number((await k.b.owner.one("v_packs", { item_id: half })).quantity)).toBe(0.5);
    await k.b.owner.fail("packing_record", { product_id: p.id, warehouse_id: k.b.ref.store, lines: [{ item_id: five, packs: 21 }] }, /need 105 L, but only 100 L/);
    const s = await k.b.owner.ok("packing_record", { product_id: p.id, warehouse_id: k.b.ref.store, lines: [{ item_id: five, packs: 10 }, { item_id: one, packs: 20 }] });
    expect(await k.b.owner.one("v_packing", { id: s.id })).toMatchObject({ material_qty: 70, remaining_after: 30, packs: 30 }); expect((await k.stock(oil)).on_hand).toBe(30); expect((await k.processed(oil)).filter((x) => x.quantity === 30)).toHaveLength(1);
    await k.b.owner.ok("packing_record", { product_id: p.id, warehouse_id: k.b.ref.store, wastage_qty: 2, wastage_reason: "Spilled", lines: [{ item_id: one, packs: 8 }] }); expect((await k.stock(oil)).on_hand).toBe(20); await checkBooks(k.b);
  });
  it("sorting → grinding → packaging carries weight and cost, with oil for frying", async () => {
    const maize = await k.b.item("Maize", "raw_material"), salt = await k.b.item("Salt", "supply"), bag = await k.b.item("Flour bag", "packaging", "pcs"); await k.b.buy(maize, 100, 300); await k.b.buy(salt, 10, 100); await k.b.buy(bag, 100, 20);
    const p = await k.product("Maize flour", maize, [{ process_type_id: k.type.Sorting, needs_worker: false, stock_daily: false }, { process_type_id: k.type.Grinding, needs_worker: false, needs_equipment: false }]), kg = await k.pack(p.id, 1, { materials: [{ item_id: bag, quantity: 1 }] });
    const sort = await k.job(p.stages[0].id, 100); await k.b.owner.ok("job_entry", { job_id: sort, output_qty: 80, loss_qty: 15 }); expect((await k.stock(p.stages[0].output_item_id)).on_hand).toBe(0);
    await k.b.owner.ok("job_finish", { id: sort, leftover_qty: 5 }); expect((await k.stock(maize)).on_hand).toBe(5); expect(Number((await k.stock(p.stages[0].output_item_id)).value)).toBe(28500);
    // two grinding sessions from one load; part is packed before the cost is final
    const grind = await k.job(p.stages[1].id, 80, { materials: [{ item_id: salt, quantity: 5 }] }); await k.b.owner.ok("job_entry", { job_id: grind, output_qty: 40 });
    await k.b.owner.ok("packing_record", { product_id: p.id, warehouse_id: k.b.ref.store, wastage_qty: 1, wastage_reason: "Dust", lines: [{ item_id: kg, packs: 30 }] }); await checkBooks(k.b);
    await k.b.owner.ok("job_entry", { job_id: grind, output_qty: 35 }); await k.b.owner.ok("job_cost_add", { job_ids: [grind], amount: 1000, description: "Milling fee" }); await k.b.owner.ok("job_finish", { id: grind });
    const each = (28500 + 500 + 1000) / 75; expect(each).toBe(400); // everything spent, once, over what came out
    expect(Number((await k.stock(p.base)).avg_cost)).toBeCloseTo(each, 2); expect(Number((await k.stock(kg)).avg_cost)).toBeCloseTo(each + 20, 2); expect((await k.stock(p.base)).on_hand).toBe(44); await checkBooks(k.b);
  });
  it("the same request acts once; two people cannot use the same stock", async () => {
    const raw = await k.b.item("Rice", "raw_material"); await k.b.buy(raw, 20, 1000); const p = await k.product("Rice", raw, []), two = await k.pack(p.id, 2), key = randomUUID(), body = { product_id: p.id, warehouse_id: k.b.ref.store, lines: [{ item_id: two, packs: 3 }] };
    const same = await Promise.all([1, 2, 3].map(() => k.b.owner.raw("packing_record", body, key))); expect(new Set(same.filter((r) => !r.error).map((r) => r.data.id)).size).toBe(1); expect((await k.stock(raw)).on_hand).toBe(14);
    const race = await Promise.all([1, 2].map(() => k.b.owner.raw("packing_record", { ...body, lines: [{ item_id: two, packs: 5 }] }))); expect(race.filter((r) => !r.error)).toHaveLength(1); expect(race.find((r) => r.error)!.error!.message).toMatch(/only 4 kg/); expect((await k.stock(raw)).on_hand).toBe(4);
    await k.b.owner.ok("adjustment_create", { item_id: raw, warehouse_id: k.b.ref.store, kind: "increase", quantity: 6, reason: "Counted again" }); expect((await k.stock(raw)).on_hand).toBe(10); await checkBooks(k.b);
    const empty = await k.b.item("Labels", "packaging", "pcs"), l5 = await k.pack(p.id, 5, { materials: [{ item_id: empty, quantity: 1 }] }); await k.b.owner.fail("packing_record", { ...body, lines: [{ item_id: l5, packs: 1 }] }, /Labels/); expect((await k.stock(raw)).on_hand).toBe(10);
  });
  it("staff see their own bag without money; stages can need approval; odd process boxes are checked", async () => {
    const raw = await k.b.item("Cowpea", "raw_material"); await k.b.buy(raw, 100, 1000);
    const t = await k.b.owner.ok("process_type_save", { name: "Smoking", needs_worker: true, one_at_a_time: true, records_loss: true, fields: [{ label: "Wood used", type: "text", required: true }, { label: "Heat", type: "number" }] }); const f = (await k.b.owner.one("process_types", { id: t.id })).fields;
    const p = await k.product("Smoked cowpea", raw, [{ process_type_id: t.id, needs_approval: true }]), hand = await k.b.staff("production_staff"), other = await k.b.staff("production_staff"), boss = await k.b.staff("production_supervisor"), id = async (u: { id: string }) => (await k.b.owner.one("staff", { profile_id: u.id })).id;
    const j = (await boss.ok("job_start", { stage_id: p.stages[0].id, quantity: 50, worker_id: await id(hand), warehouse_id: k.b.ref.store })).id;
    await hand.fail("job_entry", { job_id: j, output_qty: 10 }, /Wood used is required/); await hand.ok("job_entry", { job_id: j, output_qty: 40, custom: { [f[0].key]: "Mango" } }); await other.fail("job_entry", { job_id: j, output_qty: 1, custom: { [f[0].key]: "x" } }, /your own work/);
    const mine = await hand.rows("v_jobs"); expect(mine).toHaveLength(1); expect([mine[0].input_cost, mine[0].unit_cost, mine[0].mine]).toEqual([null, null, true]); expect(await other.rows("v_jobs")).toHaveLength(0); expect(await hand.rows("production_jobs")).toHaveLength(0); await hand.fail("job_finish", { id: j }, /permission/i);
    expect((await boss.ok("job_finish", { id: j, custom: { [f[0].key]: "Mango" } })).status).toBe("submitted"); await boss.fail("job_decide", { id: j, approve: true }, /permission/i);
    expect((await k.b.owner.rows("v_approvals")).some((a) => a.kind === "job" && a.id === j)).toBe(true); await k.b.owner.ok("job_decide", { id: j, approve: true }); expect((await k.b.owner.one("v_jobs", { id: j })).status).toBe("completed");
    expect((await boss.report("factory")).completed).toBeGreaterThan(0); await expect(boss.report("costing")).rejects.toThrow(/costs/); await boss.fail("standard_cost_approve", { product_id: p.id, method: "manual", unit_cost: 1, note: "no" }, /permission/i); await checkBooks(k.b);
  });
  it("a bag that gave nothing is a loss only after confirming, and unused material from several lots returns to them", async () => {
    const raw = await k.b.item("Groundnut", "raw_material"); await k.b.buy(raw, 30, 100); await k.b.buy(raw, 30, 200); const p = await k.product("Groundnut", raw, [{ process_type_id: k.type.Sorting, needs_worker: false }]);
    const a = await k.job(p.stages[0].id, 40); await k.b.owner.ok("job_entry", { job_id: a, output_qty: 20 }); await k.b.owner.ok("job_finish", { id: a, leftover_qty: 15 }); const lots = (await k.b.owner.rows("v_raw_lots", { item_id: raw })).map((l) => [Number(l.available), Number(l.unit_cost)]).sort(); expect(lots).toEqual([[30, 200], [5, 100]]); await checkBooks(k.b);
    const z = await k.job(p.stages[0].id, 5); await k.b.owner.fail("job_finish", { id: z }, /counts as lost/); await k.b.owner.ok("job_finish", { id: z, confirm_duplicate: true }); await checkBooks(k.b);
    for (const t of ["processed", "packing", "finished", "inventory", "production", "balance"]) await k.b.owner.report(t);
  });
});

describe("one batch shared between workers", () => {
  let k: Kit, raw: string, p: Awaited<ReturnType<Kit["product"]>>, a: string, c: string, run: string;
  const jobs = async () => ((await k.b.owner.rows("v_jobs", { run_id: run })) as Json[]).sort((x, y) => Number(x.bag_no) - Number(y.bag_no)), state = async () => (await jobs()).map((j) => j.status).join(" ");
  beforeAll(async () => { k = await kit(); raw = await k.b.item("Oloyin beans", "raw_material"); await k.b.buy(raw, 1000, 2000, { purchase_date: daysAgo(6) }); p = await k.product("Picked beans", raw, [{ process_type_id: k.type.Picking, output_name: "Picked (bulk)" }], { expected_yield_pct: 80 }); a = await k.worker("Ada"); c = await k.worker("Chidi"); });
  const start = (shares: Json[], extra: Json = {}) => ({ stage_id: p.stages[0].id, warehouse_id: k.b.ref.store, started_on: daysAgo(3), bag_size: 50, shares, ...extra });

  it("bags leave the store together, each worker starts one and the rest wait", async () => {
    await k.b.owner.fail("run_start", start([{ worker_id: a, amount: 21 }]), /needs 1,?050 kg, but only 1,?000 kg/); await k.b.owner.fail("run_start", start([{ worker_id: a, amount: 2 }, { worker_id: a, amount: 1 }]), /Ada is in the list twice/);
    await k.b.owner.fail("run_start", start([{ worker_id: a, amount: 1.5 }]), /whole numbers/); await k.b.owner.fail("run_start", start([]), /who is working/); await k.b.owner.fail("run_start", start([{ amount: 1 }]), /Choose the worker/);
    const key = randomUUID(), r1 = await k.b.owner.raw("run_start", start([{ worker_id: a, amount: 3 }, { worker_id: c, amount: 2 }]), key), r2 = await k.b.owner.raw("run_start", start([{ worker_id: a, amount: 3 }, { worker_id: c, amount: 2 }]), key); run = (r1.data as Json).id as string; expect((r2.data as Json).id).toBe(run);
    expect(await state()).toBe("active waiting waiting active waiting"); expect((await k.stock(raw)).on_hand).toBe(750); expect((await jobs()).map((j) => j.worker)).toEqual(["Ada", "Ada", "Ada", "Chidi", "Chidi"]);
    expect(await k.b.owner.one("v_runs", { id: run })).toMatchObject({ bags: 5, quantity: 250, workers: 2, open: 2, waiting: 3, status: "in_progress" }); await checkBooks(k.b);
  });
  it("the day is recorded for everybody at once, or not at all", async () => {
    const j = await jobs(); await k.b.owner.fail("run_entry", { entry_date: daysAgo(2), entries: [{ job_id: j[0].id, output_qty: 20 }, { job_id: j[3].id, output_qty: 90 }] }, /Chidi: That is more than was given out/); expect(Number((await jobs())[0].output_qty)).toBe(0);
    await k.b.owner.fail("run_entry", { entry_date: daysAgo(2), entries: [{ job_id: j[1].id, output_qty: 5 }] }, /not started yet/);
    await k.b.owner.ok("run_entry", { entry_date: daysAgo(2), entries: [{ job_id: j[0].id, output_qty: 40 }, { job_id: j[3].id, output_qty: 18 }] }); expect((await k.stock(p.base)).on_hand).toBe(58);
  });
  it("finishing a bag opens that worker's next one, and each bag keeps its own yield", async () => {
    const j = await jobs(); await k.b.owner.ok("job_finish", { id: j[0].id, completed_on: daysAgo(1) }); expect(await state()).toBe("completed active waiting active waiting");
    const now = await jobs(); expect(now[1].started_on).toBe(daysAgo(1)); expect(Number(now[0].yield_pct)).toBe(80); await checkBooks(k.b);
  });
  it("new bags join the end of a busy worker's line, and untouched bags can move", async () => {
    const first = run, id = (await k.b.owner.ok("run_start", start([{ worker_id: a, amount: 1 }], { started_on: today }))).id; run = id; expect(await state()).toBe("waiting"); run = first;
    const d = await k.worker("Dayo"), j = await jobs(); await k.b.owner.ok("job_assign", { id: j[2].id, worker_id: d }); expect(await state()).toBe("completed active active active waiting");
    await k.b.owner.fail("job_assign", { id: j[3].id, worker_id: d }, /already recorded/); await k.b.owner.ok("job_cancel", { id: j[1].id, reason: "Torn" }); run = id; expect(await state()).toBe("active"); run = first;
    await k.b.owner.ok("run_cancel", { id: run, reason: "Rain" }); expect(await state()).toBe("completed cancelled cancelled active cancelled"); await k.b.owner.fail("run_cancel", { id: run, reason: "Rain" }, /already been started/); await checkBooks(k.b);
  });
  it("grinding and frying are shared by weight, all at once, with the oil split", async () => {
    const egusi = await k.b.item("Egusi", "raw_material"), oil = await k.b.item("Frying oil", "raw_material"); await k.b.buy(egusi, 100, 900); await k.b.buy(oil, 10, 1500);
    const e = await k.product("Fried egusi", egusi, [{ process_type_id: k.type.Frying, output_name: "Fried egusi (bulk)", needs_equipment: false }]), id = (await k.b.owner.ok("run_start", { stage_id: e.stages[0].id, warehouse_id: k.b.ref.store, started_on: today, shares: [{ worker_id: a, amount: 40 }, { worker_id: c, amount: 20 }], materials: [{ item_id: oil, quantity: 4 }] })).id; run = id;
    const j = await jobs(); expect(j.map((x) => x.status)).toEqual(["active", "active"]); expect(j.map((x) => Number(x.original_qty))).toEqual([40, 20]); expect(Number((await k.stock(oil)).on_hand)).toBe(6); expect(Number(j[0].extra_cost) + Number(j[1].extra_cost)).toBe(6000); await checkBooks(k.b);
  });
  it("work sent back for approval reopens, and the next bag waits again", async () => {
    await k.b.owner.ok("product_save", { ...(await k.b.owner.one("v_products", { id: p.id })), id: p.id, stages: [{ ...(p.stages[0] as Json), process_type_id: k.type.Picking, name: "Picking", needs_worker: true, needs_approval: true }] });
    const d = await k.worker("Efe"), boss = await k.b.staff("production_supervisor"); run = (await boss.ok("run_start", start([{ worker_id: d, amount: 2 }]))).id; const j = await jobs();
    await boss.ok("job_entry", { job_id: j[0].id, output_qty: 30, entry_date: today }); await boss.ok("job_finish", { id: j[0].id }); expect(await state()).toBe("submitted active");
    await k.b.owner.ok("job_decide", { id: j[0].id, approve: false, note: "Weigh it again" }); expect(await state()).toBe("active waiting"); await boss.ok("job_finish", { id: j[0].id }); await k.b.owner.ok("job_decide", { id: j[0].id, approve: true }); expect(await state()).toBe("completed active"); await checkBooks(k.b);
  });
  it("a picker sees only their own share and cannot hand out work", async () => {
    const u = await k.b.staff("production_staff"), me = (await k.b.owner.rows("staff")).find((s) => s.profile_id === u.id) as Json; expect(me).toBeTruthy();
    run = (await k.b.owner.ok("run_start", start([{ worker_id: me.id, amount: 1 }, { worker_id: a, amount: 2 }]))).id; expect(await u.rows("v_runs")).toMatchObject([{ jobs: 1, workers: 1 }]);
    for (const [f, x] of [["run_start", start([{ worker_id: me.id, amount: 1 }])], ["run_entry", { entries: [] }], ["run_cancel", { id: run, reason: "x" }], ["job_assign", { id: run, worker_id: a }]] as [string, Json][]) await u.fail(f, x, /access|allowed|permission/i);
  });
});

describe("raw materials by the bag", () => {
  let k: Kit, beans: string, bag: string; const fix = (id: string, quantity: number, unit_cost: number, extra: Json = {}) => ({ id, quantity, unit_cost, unit_id: bag, reason: "Typed kg, not bags", ...extra });
  const open = async (item: string, quantity: number, unit_cost: number, extra: Json = {}) => (await k.b.owner.ok("adjustment_create", { item_id: item, warehouse_id: k.b.ref.store, kind: "opening", quantity, unit_cost, reason: "Opening stock", ...extra })).id as string;
  beforeAll(async () => { k = await kit(); bag = k.b.ref.unit.bag; beans = await k.b.item("Oloyin beans", "raw_material"); await k.b.save("item_unit_conversions", { item_id: beans, unit_id: bag, factor: 50 }); });

  it("a price for one bag keeps the total exactly as typed", async () => {
    const egusi = await k.b.item("Egusi", "raw_material"); await k.b.save("item_unit_conversions", { item_id: egusi, unit_id: bag, factor: 45 }); await open(egusi, 10, 55000, { unit_id: bag }); expect(await k.stock(egusi)).toMatchObject({ on_hand: 450, value: 550000 }); await checkBooks(k.b);
  });
  it("a wrong opening entry is replaced without a loss, and both stay in the history", async () => {
    const id = await open(beans, 10, 500000), before = await k.b.owner.report("pnl"), key = randomUUID(); expect((await k.stock(beans)).value).toBe(5000000);
    const r = await Promise.all([1, 2].map(() => k.b.owner.raw("opening_correct", fix(id, 10, 50000), key))); expect(r.some((x) => !x.error)).toBe(true); expect(await k.stock(beans)).toMatchObject({ on_hand: 500, value: 500000, avg_cost: 1000 });
    expect(await k.b.owner.report("pnl")).toEqual(before); expect((await k.b.owner.rows("v_movements", { item_id: beans })).map((m) => Number(m.quantity)).sort((a, b) => a - b)).toEqual([-10, 10, 500]); await checkBooks(k.b);
    await k.b.owner.fail("opening_correct", fix(id, 9, 50000), /already been corrected/);
  });
  it("it can be corrected again, after a delivery or after bags were put back, but not once used", async () => {
    const now = (await k.b.owner.rows("stock_adjustments", { item_id: beans, kind: "opening" })).find((a) => !a.corrected_at); await k.b.buy(beans, 100, 1200); await k.b.owner.ok("opening_correct", fix(now.id, 12, 50000)); expect(await k.stock(beans)).toMatchObject({ on_hand: 700, value: 720000 });
    const p = await k.product("Picked", beans, [{ process_type_id: k.type.Picking, output_name: "Picked (bulk)" }]), last = (await k.b.owner.rows("stock_adjustments", { item_id: beans, kind: "opening" })).find((a) => !a.corrected_at), w = await k.worker("Ada");
    const run = (await k.b.owner.ok("run_start", { stage_id: p.stages[0].id, warehouse_id: k.b.ref.store, started_on: today, bag_size: 50, shares: [{ worker_id: w, amount: 12 }] })).id; await k.b.owner.fail("opening_correct", fix(last.id, 11, 50000), /already been used/); await checkBooks(k.b);
    await k.b.owner.ok("run_cancel", { id: run, reason: "Wrong" }); await k.b.owner.ok("opening_correct", fix(last.id, 11, 50000)); expect(await k.stock(beans)).toMatchObject({ on_hand: 650, value: 670000 }); await checkBooks(k.b);
  });
  it("only people who approve stock and see costs can do it", async () => {
    const last = (await k.b.owner.rows("stock_adjustments", { item_id: beans, kind: "opening" })).find((a) => !a.corrected_at); for (const role of ["storekeeper", "production_staff", "sales_officer"]) await (await k.b.staff(role)).fail("opening_correct", fix(last.id, 1, 1), /access|allowed|permission/i);
    await k.b.owner.fail("opening_correct", fix(last.id, 0, 1), /quantity/i); await k.b.owner.fail("opening_correct", fix(last.id, 11, 50000), /same figures/);
  });
});
