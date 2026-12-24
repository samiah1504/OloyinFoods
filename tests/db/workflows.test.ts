import { beforeAll, describe, expect, it } from "vitest";
import { randomUUID } from "node:crypto";
import { checkBooks, daysAgo, makeBusiness, today, type Biz } from "./helpers";

describe("the worked example in the specification, end to end", () => {
  let b: Biz, beans: string, flour: string, pack: string, bag: string, label: string, seal: string, cust: string, order: string, invoice: string;
  beforeAll(async () => {
    b = await makeBusiness();
    beans = await b.item("Oloyin beans", "raw_material", "kg", { reorder_level: 20 });
    flour = await b.item("Bean flour (bulk)", "finished_good");
    pack = await b.item("Bean flour 1kg pack", "finished_good", "pack", { weight_kg: 1, shelf_life_days: 180 });
    bag = await b.item("Packaging bag", "packaging", "pcs");
    label = await b.item("Label", "packaging", "pcs");
    seal = await b.item("Seal", "packaging", "pcs");
    cust = await b.save("customers", { full_name: "Iya Basira Stores", phone: "0803 111 2222", category: "retail", state: "Lagos" });
    await b.owner.ok("money_record", { kind: "capital", amount: 5000000, account_id: b.ref.cash["Bank account"], description: "Start-up capital" });
  });

  it("purchase to inventory: 100kg for ₦100,000 is ₦1,000/kg", async () => {
    await b.buy(beans, 100, 1000);
    expect(await b.owner.one("v_stock", { id: beans })).toMatchObject({ on_hand: 100, value: 100000, avg_cost: 1000 });
    for (const [i, price] of [[bag, 100], [label, 20], [seal, 10]] as const) await b.buy(i, 200, price);
    await checkBooks(b);
  });

  it("inventory to production to finished goods: ₦120,000 over 75kg is ₦1,600/kg at 75% yield", async () => {
    const { id } = await b.owner.ok("batch_create", { production_date: today, warehouse_id: b.ref.store, outputs: [{ item_id: flour, expected_qty: 80 }], inputs: [{ item_id: beans, quantity: 100 }] });
    await b.owner.ok("batch_issue", { batch_id: id });
    expect((await b.owner.one("v_stock", { id: beans })).on_hand).toBe(0);
    for (const [cost_type, amount] of [["labour", 10000], ["fuel", 5000], ["transportation", 3000], ["other", 2000]]) await b.owner.ok("batch_expense_add", { batch_id: id, cost_type, amount });
    await checkBooks(b);
    const out = await b.owner.one("v_batch_outputs", { batch_id: id });
    await b.owner.ok("batch_submit", { batch_id: id, outputs: [{ id: out.id, actual_qty: 75 }], wastage_kg: 25, wastage_reason: "Shells" });
    expect(await b.owner.one("v_batches", { id })).toMatchObject({ status: "approved", total_cost: 120000, yield_pct: 75, loss_kg: 25 });
    expect((await b.owner.one("v_batch_outputs", { batch_id: id })).unit_cost).toBe(1600);
    expect(await b.owner.one("v_stock", { id: flour })).toMatchObject({ on_hand: 75, value: 120000, avg_cost: 1600 });
    await checkBooks(b);
  });

  it("packaging run deducts bags, labels and seals and adds ₦130 a pack", async () => {
    const { id } = await b.owner.ok("batch_create", { batch_type: "packaging", production_date: today, warehouse_id: b.ref.store, outputs: [{ item_id: pack, expected_qty: 75 }], inputs: [{ item_id: flour, quantity: 75 }, { item_id: bag, quantity: 75 }, { item_id: label, quantity: 75 }, { item_id: seal, quantity: 75 }] });
    await b.owner.ok("batch_issue", { batch_id: id });
    const out = await b.owner.one("v_batch_outputs", { batch_id: id });
    await b.owner.ok("batch_submit", { batch_id: id, outputs: [{ id: out.id, actual_qty: 75 }] });
    const c = await b.owner.one("v_product_costs", { id: pack });
    expect(c).toMatchObject({ unit_production_cost: 1600, unit_packaging_cost: 130, unit_cost: 1730 });
    expect((await b.owner.one("v_stock", { id: bag })).on_hand).toBe(125);
    expect((await b.owner.one("v_batches", { id })).yield_pct).toBe(100);
    await checkBooks(b);
  });

  it("pricing: markup and margin are different sums, and history is kept", async () => {
    const comp = [{ name: "Unit cost", amount: 1730 }];
    expect((await b.owner.ok("price_save", { item_id: pack, price_list_id: b.ref.list.retail, method: "markup", pct: 25, components: comp })).price).toBe(2162.5);
    expect((await b.owner.ok("price_save", { item_id: pack, price_list_id: b.ref.list.wholesale, method: "margin", pct: 20, components: comp })).price).toBe(2162.5);
    await b.owner.ok("price_save", { item_id: pack, price_list_id: b.ref.list.retail, method: "markup", pct: 25, price: 2200, components: comp });
    const h = await b.owner.rows("product_prices", { item_id: pack, price_list_id: b.ref.list.retail });
    expect(h).toHaveLength(2);
    expect(h.find((x) => !x.effective_to)).toMatchObject({ price: 2200, method: "manual", suggested_price: 2162.5 });
  });

  it("order reserves stock, dispatch deducts it and books revenue and cost together", async () => {
    order = (await b.owner.ok("order_create", { customer_id: cust, items: [{ item_id: pack, quantity: 40 }], order_discount: 1000, delivery_charge: 2500 })).id;
    await b.owner.ok("order_confirm", { id: order });
    expect(await b.owner.one("v_stock", { id: pack })).toMatchObject({ on_hand: 75, reserved: 40, available: 35 });
    invoice = (await b.owner.ok("invoice_create", { order_id: order, issue: true })).id;
    expect(await b.owner.one("v_invoices", { id: invoice })).toMatchObject({ total_amount: 89500, balance: 89500, status: "sent" });
    expect(Number((await b.owner.report("pnl")).gross_sales), "an invoice alone is not revenue").toBe(0);
    const [line] = await b.owner.rows("v_order_items", { order_id: order });
    await b.owner.ok("order_dispatch", { id: order, items: [{ order_item_id: line.id, quantity: 15 }] });
    expect((await b.owner.one("v_orders", { id: order })).status).toBe("partially_dispatched");
    await checkBooks(b);
    await b.owner.ok("order_dispatch", { id: order });
    expect(await b.owner.one("v_stock", { id: pack })).toMatchObject({ on_hand: 35, reserved: 0 });
    const p = await b.owner.report("pnl");
    expect(p).toMatchObject({ gross_sales: 90500, deductions: 1000, net_revenue: 89500, cogs: 69200, gross_profit: 20300 });
    await checkBooks(b);
  });

  it("invoice to payment updates what the customer owes", async () => {
    const pay = (amount: number, reference: string) => b.owner.ok("payment_receive", { invoice_id: invoice, amount, account_id: b.ref.cash["Bank account"], reference });
    await pay(40000, "T1");
    expect(await b.owner.one("v_customers", { id: cust })).toMatchObject({ outstanding: 49500, total_paid: 40000, total_purchases: 89500 });
    expect((await b.owner.one("v_invoices", { id: invoice })).status).toBe("partially_paid");
    await pay(50000, "T2"); // 500 too much is kept as credit
    expect(await b.owner.one("v_invoices", { id: invoice })).toMatchObject({ status: "paid", balance: 0 });
    expect(await b.owner.one("v_customers", { id: cust })).toMatchObject({ outstanding: 0, credit: 500 });
    await checkBooks(b);
  });

  it("expenses reach the profit statement only once approved, and production costs are not counted twice", async () => {
    const officer = await b.staff("sales_officer");
    const e = await officer.ok("expense_create", { description: "Flyers", amount: 5000, category_id: b.ref.cat["Marketing"], expense_date: today });
    expect(e.status).toBe("pending");
    expect(Number((await b.owner.report("pnl")).operating_expenses)).toBe(0);
    await officer.fail("expense_decide", { id: e.id, action: "approved" }, /permission/);
    await b.owner.fail("expense_pay", { id: e.id, amount: 5000, account_id: b.ref.cash["Bank account"] }, /approved/);
    await b.owner.ok("expense_decide", { id: e.id, action: "approved" });
    await b.owner.ok("expense_pay", { id: e.id, amount: 5000, account_id: b.ref.cash["Bank account"] });
    // paying the ₦20,000 processing cost that already sits in the batch
    const w = await b.owner.ok("expense_create", { description: "Factory wages and fuel", amount: 20000, category_id: b.ref.cat["Factory wages & batch costs"] });
    await b.owner.ok("expense_pay", { id: w.id, amount: 20000, account_id: b.ref.cash["Cash on hand"] });
    const p = await b.owner.report("pnl");
    expect(p).toMatchObject({ operating_expenses: 5000, net_profit: 15300 });
    expect((await checkBooks(b))["2200"]).toBe(0);
  });

  it("cash flow separates money received from revenue", async () => {
    const c = await b.owner.report("cashflow");
    const cat = Object.fromEntries(c.categories.map((x: { category: string; amount: number }) => [x.category, x.amount]));
    expect(cat).toMatchObject({ customer_collections: 90000, operating_payments: -25000, owner_capital: 5000000 });
    expect(Number(c.closing)).toBe(5065000);
  });
});

describe("procurement", () => {
  let b: Biz, beans: string, sup: string;
  beforeAll(async () => { b = await makeBusiness(); beans = await b.item("Beans", "raw_material"); sup = await b.save("suppliers", { name: "Kano Grains" }); });

  it("shares transport into unit cost, takes partial deliveries and never over-receives", async () => {
    const yam = await b.item("Yam", "raw_material");
    const p = await b.owner.ok("purchase_create", { supplier_id: sup, purchase_date: today, transport_cost: 1000, items: [{ item_id: beans, quantity: 3, unit_price: 1000 }, { item_id: yam, quantity: 7, unit_price: 1000 }] });
    const l = await b.owner.rows("v_purchase_items", { purchase_id: p.id });
    const bl = l.find((x) => x.item_id === beans), yl = l.find((x) => x.item_id === yam);
    const rec = (items: object[]) => ({ purchase_id: p.id, warehouse_id: b.ref.store, items });
    await b.owner.ok("purchase_receive", rec([{ purchase_item_id: bl.id, quantity: 1 }]));
    expect((await b.owner.one("v_purchases", { id: p.id })).status).toBe("partially_received");
    await b.owner.fail("purchase_receive", rec([{ purchase_item_id: bl.id, quantity: 3 }]), /more/);
    await b.owner.ok("purchase_receive", rec([{ purchase_item_id: bl.id, quantity: 1 }]));
    await b.owner.ok("purchase_receive", rec([{ purchase_item_id: bl.id, quantity: 1 }, { purchase_item_id: yl.id, quantity: 7 }]));
    expect(await b.owner.one("v_purchases", { id: p.id })).toMatchObject({ status: "received", received_value: 11000, total_amount: 11000 });
    expect(await b.owner.one("v_stock", { id: beans })).toMatchObject({ on_hand: 3, value: 3300 });
    await b.owner.ok("purchase_pay", { purchase_id: p.id, amount: 4000, account_id: b.ref.cash["Bank account"] });
    await b.owner.fail("purchase_pay", { purchase_id: p.id, amount: 8000, account_id: b.ref.cash["Bank account"] }, /balance/);
    expect((await b.owner.one("v_suppliers", { id: sup })).outstanding).toBe(7000);
    await checkBooks(b);
  });

  it("converts units, needs approval from someone else, and reverses a wrong receipt", async () => {
    const officer = await b.staff("procurement_officer"), manager = await b.staff("general_manager");
    const garri = await b.item("Cassava", "raw_material");
    await b.save("item_unit_conversions", { item_id: garri, unit_id: b.ref.unit.bag, factor: 50 });
    const p = await officer.ok("purchase_create", { supplier_id: sup, items: [{ item_id: garri, unit_id: b.ref.unit.bag, quantity: 2, unit_price: 25000 }] });
    expect(p.status).toBe("pending");
    const [l] = await officer.rows("v_purchase_items", { purchase_id: p.id });
    const rec = { purchase_id: p.id, warehouse_id: b.ref.store, items: [{ purchase_item_id: l.id, quantity: 2 }] };
    await officer.fail("purchase_receive", rec, /approved/);
    await officer.fail("purchase_decide", { id: p.id, approve: true }, /permission/);
    await manager.ok("purchase_decide", { id: p.id, approve: true });
    const g = await officer.ok("purchase_receive", rec);
    expect(await b.owner.one("v_stock", { id: garri })).toMatchObject({ on_hand: 100, avg_cost: 500 });
    await manager.ok("receipt_reverse", { id: g.id, reason: "Wrong store" });
    expect((await b.owner.one("v_stock", { id: garri })).on_hand).toBe(0);
    expect((await b.owner.one("v_purchases", { id: p.id })).status).toBe("approved");
    await checkBooks(b);
  });

  it("equipment becomes an asset and depreciates; it is never an operating expense", async () => {
    const p = await b.owner.ok("purchase_create", { supplier_id: sup, purchase_date: daysAgo(70), items: [{ line_type: "asset", description: "Grinding machine", asset_category_id: b.ref.assetCat["Processing machines"], quantity: 2, unit_price: 960000 }] });
    const [l] = await b.owner.rows("v_purchase_items", { purchase_id: p.id });
    await b.owner.ok("purchase_receive", { purchase_id: p.id, warehouse_id: b.ref.store, receipt_date: daysAgo(70), items: [{ purchase_item_id: l.id, quantity: 2 }] });
    const assets = await b.owner.rows("v_assets", { purchase_id: p.id });
    expect(assets.map((a) => a.purchase_price)).toEqual([960000, 960000]);
    expect(Number((await b.owner.report("pnl")).operating_expenses)).toBe(0);
    const first = await b.owner.ok("depreciation_run", {});
    expect(first.entries).toBeGreaterThanOrEqual(6);
    expect((await b.owner.ok("depreciation_run", {})).entries, "running twice posts nothing").toBe(0);
    const a = await b.owner.one("v_assets", { id: assets[0].id });
    expect(a.accumulated_depreciation).toBe((first.entries / 2) * 10000);
    await b.owner.ok("asset_dispose", { id: a.id, proceeds: 500000, account_id: b.ref.cash["Bank account"], reason: "Sold" });
    expect(Number((await b.owner.report("pnl")).other_income)).toBe(500000 - a.book_value);
    await checkBooks(b);
  });

  it("a materials expense must point at a purchase and settles that supplier", async () => {
    const maize = await b.item("Maize", "raw_material");
    const pid = await b.buy(maize, 10, 500, { supplier_id: sup });
    await b.owner.fail("expense_create", { description: "Maize money", amount: 5000, category_id: b.ref.cat["Raw materials"] }, /purchase/i);
    const before = Number((await b.owner.report("pnl")).net_profit);
    const e = await b.owner.ok("expense_create", { description: "Maize money", amount: 5000, category_id: b.ref.cat["Raw materials"], purchase_id: pid });
    await b.owner.ok("expense_pay", { id: e.id, amount: 5000, account_id: b.ref.cash["Cash on hand"] });
    expect((await b.owner.one("v_purchases", { id: pid })).payment_status).toBe("paid");
    expect(Number((await b.owner.report("pnl")).net_profit)).toBe(before);
    await checkBooks(b);
  });
});

describe("production edge cases", () => {
  let b: Biz, cassava: string, garri: string, starch: string, sack: string;
  const make = async (qty: number, outs: [string, number][], extra: object = {}) => {
    const { id } = await b.owner.ok("batch_create", { production_date: today, warehouse_id: b.ref.store, outputs: outs.map(([item_id, q]) => ({ item_id, expected_qty: q })), inputs: [{ item_id: cassava, quantity: qty }], ...extra });
    await b.owner.ok("batch_issue", { batch_id: id });
    return id as string;
  };
  const finish = async (id: string, qty: Record<string, number>) => {
    const outs = await b.owner.rows("v_batch_outputs", { batch_id: id });
    return b.owner.ok("batch_submit", { batch_id: id, outputs: outs.map((o) => ({ id: o.id, actual_qty: qty[o.item_id] })) });
  };
  beforeAll(async () => {
    b = await makeBusiness(); cassava = await b.item("Cassava", "raw_material"); garri = await b.item("Garri", "finished_good"); starch = await b.item("Starch", "finished_good"); sack = await b.item("Sack", "packaging", "pcs");
    await b.buy(cassava, 1000, 100); await b.buy(sack, 50, 200);
  });

  it("several outputs share cost by weight, packaging for one product stays with it, and no kobo is lost", async () => {
    const id = await make(300, [[garri, 100], [starch, 50]], { inputs: [{ item_id: cassava, quantity: 300 }, { item_id: sack, quantity: 10, for_item_id: garri }], expenses: [{ cost_type: "labour", amount: 1000.01 }] });
    await finish(id, { [garri]: 70, [starch]: 35 });
    const o = Object.fromEntries((await b.owner.rows("v_batch_outputs", { batch_id: id })).map((x) => [x.item_id, x.total_cost]));
    expect(o[garri] + o[starch]).toBeCloseTo(33000.01, 2);
    expect(o[garri]).toBeCloseTo(2000 + 31000.01 * 2 / 3, 1);
    await checkBooks(b);
  });

  it("keeps the cost of each batch separate, sells the oldest first and warns when cost rises", async () => {
    const id = await make(300, [[garri, 100]]);
    await finish(id, { [garri]: 50 });
    expect((await b.owner.one("v_stock", { id: garri })).on_hand).toBe(120);
    const lots = await b.owner.rows("v_stock_lines", { item_id: garri });
    expect(new Set(lots.map((l) => l.unit_cost)).size).toBe(2);
    expect((await b.owner.one("v_stock", { id: garri })).price_review_needed).toBe(true);
    const c = await b.save("customers", { full_name: "Bulk buyer", category: "wholesale" });
    const o = await b.owner.ok("order_create", { customer_id: c, items: [{ item_id: garri, quantity: 80, unit_price: 1000 }] });
    await b.owner.ok("order_confirm", { id: o.id });
    const d = await b.owner.ok("order_dispatch", { id: o.id });
    const del = await b.owner.one("v_deliveries", { id: d.id });
    const first = lots.find((l) => l.quantity === 70)!;
    expect(del.items).toHaveLength(2);
    expect(del.cogs).toBeCloseTo(first.value + 10 * 600, 1);
    await checkBooks(b);
  });

  it("returns unused material, refuses to use stock that is not there, and reverses cleanly", async () => {
    const id = await make(100, [[starch, 40]]);
    await b.owner.fail("batch_issue", { batch_id: id, items: [{ item_id: cassava, quantity: 5000 }] }, /Not enough/);
    const [inp] = await b.owner.rows("v_batch_inputs", { batch_id: id });
    await b.owner.ok("batch_return", { batch_id: id, input_id: inp.id, quantity: 20 });
    await finish(id, { [starch]: 40 });
    expect((await b.owner.one("v_batches", { id })).total_cost).toBe(8000);
    const before = (await b.owner.one("v_stock", { id: cassava })).on_hand;
    await b.owner.ok("batch_cancel", { id, reason: "Entered twice" });
    expect((await b.owner.one("v_stock", { id: cassava })).on_hand).toBe(before + 80);
    expect((await b.owner.one("v_batches", { id })).status).toBe("reversed");
    await checkBooks(b);
  });

  it("supervisor submits, someone else approves; a failed batch is a loss", async () => {
    const sup = await b.staff("production_supervisor"), mgr = await b.staff("factory_manager");
    const { id } = await sup.ok("batch_create", { warehouse_id: b.ref.store, outputs: [{ item_id: starch, expected_qty: 10 }], inputs: [{ item_id: cassava, quantity: 20 }] });
    await sup.ok("batch_issue", { batch_id: id });
    const [o] = await sup.rows("v_batch_outputs", { batch_id: id });
    expect(o.unit_cost).toBeNull();
    expect((await sup.ok("batch_submit", { batch_id: id, outputs: [{ id: o.id, actual_qty: 0 }] })).status).toBe("submitted");
    await sup.fail("batch_decide", { id, approve: true }, /permission/);
    const loss0 = Number((await b.owner.report("pnl")).cogs);
    await mgr.ok("batch_decide", { id, approve: true });
    expect(Number((await b.owner.report("pnl")).cogs)).toBeCloseTo(loss0 + 2000, 2);
    await checkBooks(b);
  });
});

describe("stock control", () => {
  let b: Biz, beans: string;
  beforeAll(async () => { b = await makeBusiness(); beans = await b.item("Beans", "raw_material", "kg", { reorder_level: 50 }); await b.buy(beans, 100, 1000); });

  it("damage reported by a storekeeper changes nothing until approved, then alerts on low stock", async () => {
    const keeper = await b.staff("storekeeper");
    const a = await keeper.ok("adjustment_create", { item_id: beans, warehouse_id: b.ref.store, kind: "damage", quantity: 60, reason: "Weevils" });
    expect((await b.owner.one("v_stock", { id: beans })).on_hand).toBe(100);
    await b.owner.ok("adjustment_decide", { id: a.id, approve: true });
    expect((await keeper.one("v_stock", { id: beans }))).toMatchObject({ on_hand: 40, stock_status: "low", value: null, avg_cost: null });
    expect((await keeper.rows("notifications", { type: "low_inventory" })).length).toBe(1);
    expect(Number((await b.owner.report("pnl")).cogs)).toBe(60000);
    await checkBooks(b);
  });

  it("counts correct the ledger through adjustments and flag big differences", async () => {
    const keeper = await b.staff("storekeeper");
    const c = await keeper.ok("count_start", { warehouse_id: b.ref.store, item_type: "raw_material" });
    const [l] = await keeper.rows("stock_count_items", { count_id: c.id });
    await keeper.ok("count_submit", { id: c.id, items: [{ id: l.id, counted_qty: 30 }] });
    expect((await b.owner.rows("notifications", { type: "stock_discrepancy" })).length).toBe(1);
    await b.owner.ok("count_decide", { id: c.id, approve: true });
    expect((await b.owner.one("v_stock", { id: beans })).on_hand).toBe(30);
    await checkBooks(b);
  });

  it("transfers move quantity and value between stores", async () => {
    const annex = await b.save("warehouses", { name: "Annex" });
    await b.owner.ok("stock_transfer", { from_warehouse_id: b.ref.store, to_warehouse_id: annex, items: [{ item_id: beans, quantity: 10 }] });
    const l = Object.fromEntries((await b.owner.rows("v_stock_lines", { item_id: beans })).map((x) => [x.warehouse, [x.quantity, x.value]]));
    expect(l).toEqual({ "Main Store": [20, 20000], Annex: [10, 10000] });
    await checkBooks(b);
  });

  it("stock reserved for one customer cannot be taken by another", async () => {
    const p = await b.item("Snack", "finished_good", "pcs");
    await b.owner.ok("adjustment_create", { item_id: p, warehouse_id: b.ref.store, kind: "opening", quantity: 10, unit_cost: 100, reason: "Opening stock" });
    const c = await b.save("customers", { full_name: "Ade" });
    const mk = async (q: number) => { const o = await b.owner.ok("order_create", { customer_id: c, items: [{ item_id: p, quantity: q, unit_price: 200 }] }); return { id: o.id, short: (await b.owner.ok("order_confirm", { id: o.id })).short }; };
    const first = await mk(8), second = await mk(5);
    expect([first.short, second.short]).toEqual([0, 3]);
    await b.owner.fail("order_dispatch", { id: second.id }, /reserved/);
    await b.owner.ok("order_dispatch", { id: first.id });
    const [l] = await b.owner.rows("v_order_items", { order_id: second.id });
    await b.owner.ok("order_dispatch", { id: second.id, items: [{ order_item_id: l.id, quantity: 2 }] });
    await b.owner.ok("order_cancel", { id: second.id, reason: "No more stock" });
    expect((await b.owner.one("v_orders", { id: second.id }))).toMatchObject({ status: "dispatched", adjusted_amount: 600 });
    await checkBooks(b);
  });
});

describe("sales corrections", () => {
  let b: Biz, p: string, c: string;
  const bank = () => b.ref.cash["Bank account"];
  beforeAll(async () => {
    b = await makeBusiness(); p = await b.item("Pack", "finished_good", "pcs"); c = await b.save("customers", { full_name: "Bola", phone: "08030000001" });
    await b.owner.ok("adjustment_create", { item_id: p, warehouse_id: b.ref.store, kind: "opening", quantity: 1000, unit_cost: 333.33, reason: "Opening" });
    await b.owner.ok("price_save", { item_id: p, price_list_id: b.ref.list.retail, method: "manual", price: 777.77 });
  });
  const sell = async (q: number, extra: object = {}) => { const i = await b.owner.ok("invoice_create", { customer_id: c, issue: true, items: [{ item_id: p, quantity: q }], ...extra }); return b.owner.one("v_invoices", { id: i.id }); };

  it("returns restock at original cost, credit the invoice and hold overpayment as credit", async () => {
    const i = await sell(7, { order_discount: 100.01, delivery_charge: 500 });
    await b.owner.ok("order_dispatch", { id: i.order_id });
    await b.owner.ok("payment_receive", { invoice_id: i.id, amount: i.total_amount, account_id: bank() });
    const [l] = await b.owner.rows("v_order_items", { order_id: i.order_id });
    for (const q of [2, 3, 2]) { await b.owner.ok("order_return", { id: i.order_id, items: [{ order_item_id: l.id, quantity: q }], reason: "Torn packs" }); await checkBooks(b); }
    await b.owner.fail("order_return", { id: i.order_id, items: [{ order_item_id: l.id, quantity: 1 }], reason: "x" }, /delivered/);
    const r = await b.owner.report("pnl");
    expect(r).toMatchObject({ net_revenue: 500, cogs: 0 }); // only the delivery fee remains
    expect((await b.owner.one("v_customers", { id: c })).credit).toBeCloseTo(l.net, 2);
    await b.owner.ok("customer_refund", { customer_id: c, amount: 1000, account_id: bank(), reason: "Asked for cash" });
    const n = await sell(2);
    await b.owner.ok("invoice_apply_credit", { id: n.id });
    expect((await b.owner.one("v_invoices", { id: n.id })).status).toBe("paid");
    await b.owner.ok("order_cancel", { id: n.order_id, reason: "Changed mind" });
    expect((await b.owner.one("v_invoices", { id: n.id })).status).toBe("cancelled");
    await checkBooks(b);
  });

  it("part delivery then closing the order credits the undelivered part", async () => {
    const i = await sell(10);
    const [l] = await b.owner.rows("v_order_items", { order_id: i.order_id });
    await b.owner.ok("order_dispatch", { id: i.order_id, items: [{ order_item_id: l.id, quantity: 3 }] });
    await b.owner.ok("order_cancel", { id: i.order_id, reason: "Rest not needed" });
    expect((await b.owner.one("v_invoices", { id: i.id })).balance).toBeCloseTo(3 * 777.77, 2);
    await checkBooks(b);
  });

  it("deposits before invoicing land on the invoice; voiding a payment reopens it", async () => {
    const o = await b.owner.ok("order_create", { customer_id: c, items: [{ item_id: p, quantity: 5 }] });
    const d = await b.owner.ok("payment_receive", { order_id: o.id, amount: 1000, account_id: bank(), reference: "DEP1" });
    await checkBooks(b);
    await b.owner.fail("payment_receive", { order_id: o.id, amount: 1000, account_id: bank(), reference: "dep1" }, /already recorded/);
    const i = await b.owner.ok("invoice_create", { order_id: o.id, issue: true });
    expect((await b.owner.one("v_invoices", { id: i.id })).amount_paid).toBe(1000);
    await b.owner.ok("payment_void", { id: d.id, reason: "Bounced" });
    expect(await b.owner.one("v_invoices", { id: i.id })).toMatchObject({ amount_paid: 0, status: "sent" });
    await b.owner.fail("invoice_create", { order_id: o.id }, /already has an invoice/);
    await checkBooks(b);
  });

  it("an accepted quotation becomes an order and invoice at the quoted price", async () => {
    const q = await b.owner.ok("quotation_create", { customer_id: c, items: [{ item_id: p, quantity: 3 }, { item_id: p, quantity: 1, discount: 77.77 }], order_discount: 33.33 });
    await b.owner.ok("price_save", { item_id: p, price_list_id: b.ref.list.retail, method: "manual", price: 900 });
    const r = await b.owner.ok("quotation_convert", { id: q.id, invoice: true });
    const quote = await b.owner.one("v_quotations", { id: q.id });
    expect(quote.status).toBe("converted");
    expect((await b.owner.one("v_invoices", { id: r.invoice_id })).total_amount).toBe(quote.total_amount);
    await b.owner.ok("order_dispatch", { id: r.id });
    await checkBooks(b);
  });

  it("two people cannot be registered with the same phone, however it is typed", async () => {
    await b.owner.fail("master_save", { entity: "customers", data: { full_name: "Bola A.", phone: "+234 803 000 0001" } }, /already exists/);
  });
});

describe("integrity", () => {
  let b: Biz, beans: string;
  beforeAll(async () => { b = await makeBusiness(); beans = await b.item("Beans", "raw_material"); });

  it("the same request sent twice, even at the same moment, acts once", async () => {
    const key = randomUUID();
    const p = { kind: "capital", amount: 1000, account_id: b.ref.cash["Bank account"], description: "Capital" };
    const res = await Promise.all(Array.from({ length: 6 }, () => b.owner.ok("money_record", p, key)));
    expect(new Set(res.map((r) => r.id)).size).toBe(1);
    expect((await b.owner.one("v_accounts", { code: "1010" })).balance).toBe(1000);
  });

  it("simultaneous withdrawals can never take stock below zero", async () => {
    await b.buy(beans, 10, 100);
    const res = await Promise.all(Array.from({ length: 8 }, () => b.owner.raw("adjustment_create", { item_id: beans, warehouse_id: b.ref.store, kind: "decrease", quantity: 3, reason: "Race" })));
    expect(res.filter((r) => !r.error)).toHaveLength(3);
    expect((await b.owner.one("v_stock", { id: beans })).on_hand).toBeCloseTo(1, 4);
    await checkBooks(b);
  });

  it("repeat expenses are questioned, and cancelled ones leave the books clean", async () => {
    const e = { description: "Diesel", amount: 7000, category_id: b.ref.cat["Fuel"], expense_date: today };
    const first = await b.owner.ok("expense_create", e);
    await b.owner.fail("expense_create", e, /looks the same/);
    await b.owner.ok("expense_create", { ...e, confirm_duplicate: true });
    await b.owner.ok("expense_cancel", { id: first.id, reason: "Typed twice" });
    expect(Number((await b.owner.report("pnl")).operating_expenses)).toBe(7000);
    await checkBooks(b);
  });

  it("closed months reject back-dated entries until the owner reopens them", async () => {
    const month = daysAgo(45).slice(0, 7) + "-01", inMonth = daysAgo(45);
    await b.owner.ok("period_close", { month });
    await b.owner.fail("expense_create", { description: "Late receipt", amount: 100, category_id: b.ref.cat["Fuel"], expense_date: inMonth }, /closed/);
    await b.owner.ok("period_reopen", { month, reason: "Late receipt" });
    await b.owner.ok("expense_create", { description: "Late receipt", amount: 100, category_id: b.ref.cat["Fuel"], expense_date: inMonth });
    await b.owner.fail("expense_create", { description: "Future", amount: 100, category_id: b.ref.cat["Fuel"], expense_date: "2099-01-01" }, /future/);
  });

  it("rejects amounts that are not real numbers", async () => {
    for (const amount of ["NaN", "Infinity", -5, 0, "abc", 1e20]) await b.owner.fail("money_record", { kind: "capital", amount, account_id: b.ref.cash["Bank account"], description: "x" }, /amount|valid|number/i);
  });

  it("monthly comparison and dashboard agree with the profit statement", async () => {
    const pnl = await b.owner.report("pnl"), months = await b.owner.report("months");
    const total = months.reduce((s: number, m: { net_profit: number }) => s + Number(m.net_profit), 0);
    expect(total).toBeCloseTo(Number(pnl.net_profit), 2);
    const { data, error } = await b.owner.db.rpc("get_dashboard", { p_from: "2020-01-01", p_to: today });
    expect(error).toBeNull();
    expect(Number(data.pnl.net_profit)).toBeCloseTo(Number(pnl.net_profit), 2);
  });
});
