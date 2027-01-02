/**
 * Fills an EMPTY development database with four months of made-up trading for "Oloyin Foods (Demo)".
 * Everything goes through the same database functions the app uses, signed in as staff, so the
 * stock, costs and accounts are produced by the real workflows. Nothing here is loaded by the app.
 *
 *   npm run seed:demo                         local Supabase from .env.local
 *   DEMO_PASSWORD=... npm run seed:demo -- --allow-remote   a separate hosted demo project
 */
import { randomUUID } from "node:crypto";
import { createClient } from "@supabase/supabase-js";
import { config } from "dotenv";
config({ path: ".env.local", quiet: true });

const url = process.env.NEXT_PUBLIC_SUPABASE_URL, key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY, secret = process.env.SUPABASE_SECRET_KEY;
const local = /\/\/(127\.0\.0\.1|localhost)[:/]/.test((url ?? "") + "/"), remote = process.argv.includes("--allow-remote");
const stop = (m) => { console.error(m); process.exit(1); };
if (!url || !key || !secret) stop("Set the Supabase values in .env.local first.");
if (!local && !(remote && process.env.DEMO_PASSWORD)) stop(`${url} is not a local database. Demo data must never go into the real system.\nFor a separate hosted demo project, set DEMO_PASSWORD and add --allow-remote.`);
const password = process.env.DEMO_PASSWORD ?? "OloyinDemo1!";
const admin = createClient(url, secret, { auth: { persistSession: false } });
if ((await admin.rpc("setup_needed")).data !== true) stop("This database already has a business in it. Demo data only goes into an empty database.");

let r0 = 20260101; const rnd = () => ((r0 = (r0 * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff), int = (a, b) => a + Math.floor(rnd() * (b - a + 1)), pick = (a) => a[int(0, a.length - 1)];
const DAYS = 118, today = new Date(Date.now() + 3600e3).toISOString().slice(0, 10), day = (n) => new Date(Date.parse(today) - (DAYS - n) * 864e5).toISOString().slice(0, 10);
const signIn = async (email) => { const c = createClient(url, key, { auth: { persistSession: false } }); const { error } = await c.auth.signInWithPassword({ email, password }); if (error) throw error; return async (fn, p = {}) => { const { data, error: e } = await c.rpc(fn, { p, p_key: randomUUID() }); if (e) throw new Error(`${fn}: ${e.message}`); return data; }; };
const login = async (email) => { const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true }); if (error) throw error; return data.user.id; };
const all = async (t) => { const { data, error } = await admin.from(t).select("*"); if (error) throw error; return data; };
const map = (rows, k, v = "id") => Object.fromEntries(rows.map((r) => [r[k], r[v]]));

const ownerId = await login("owner@demo.oloyin.test");
{ const { error } = await admin.rpc("bootstrap_business", { p_user: ownerId, p_name: "Oloyin Foods (Demo)", p_full_name: "Adaeze Oloyin" }); if (error) throw error; }
const boss = await signIn("owner@demo.oloyin.test");
const [unit, role, dept, cash, exp, cat, acat, price, [store]] = [map(await all("units"), "code"), map(await all("roles"), "key"), map(await all("departments"), "name"), map((await all("financial_accounts")).filter((a) => a.is_cash), "code"), map(await all("expense_categories"), "name"), map(await all("item_categories"), "name"), map(await all("asset_categories"), "name"), map(await all("price_lists"), "key"), await all("warehouses")];
await boss("settings_save", { tagline: "Honest food, milled fresh", address: "14 Oke-Ado Road", city: "Ibadan", state: "Oyo", country: "Nigeria", phone: "0800 000 0001", email: "sales@demo.oloyin.test", bank_name: "Demo Bank", bank_account_name: "Oloyin Foods (Demo)", bank_account_number: "0000000000", invoice_notes: "Thank you for buying from Oloyin Foods." });

const people = [["Tunde Bakare", "manager", "general_manager", "Operations Manager", "Administration"], ["Bisi Adeyemi", "factory", "factory_manager", "Factory Manager", "Production"], ["Emeka Obi", "buyer", "procurement_officer", "Procurement Officer", "Procurement"], ["Hauwa Musa", "store", "storekeeper", "Storekeeper", "Warehouse"], ["Kunle Ajayi", "supervisor", "production_supervisor", "Production Supervisor", "Production"], ["Ngozi Eze", "sales", "sales_officer", "Sales Officer", "Sales & Marketing"], ["Femi Ojo", "accounts", "accountant", "Accountant", "Administration"], ["Sani Bello", "logistics", "logistics_officer", "Driver", "Logistics"]];
const as = {}, uid = {}, staff = {};
for (const [name, user, rk, job, d] of people) { const email = `${user}@demo.oloyin.test`; uid[user] = await login(email); staff[user] = (await boss("staff_save", { full_name: name, email, user_id: uid[user], role_id: role[rk], job_title: job, department_id: dept[d], phone: `0800 000 00${10 + people.findIndex((p) => p[1] === user)}`, date_hired: day(0) })).id; as[user] = await signIn(email); }

const save = async (entity, data) => (await boss("master_save", { entity, data })).id;
const RAW = { beans: ["Brown beans (Oloyin)", 1000, "Legumes"], white: ["White beans", 920, "Legumes"], yam: ["White yam", 520, "Tubers"], cassava: ["Cassava", 180, "Tubers"], plantain: ["Unripe plantain", 610, "Other produce"] };
const PACK = { pouch: ["1 kg stand-up pouch", 85, "pcs", "Bags"], label: ["Front and back label", 25, "pcs", "Labels"], carton: ["Shipping carton", 450, "pcs", "Cartons"] };
const id = {};
for (const [k, [name, , c]] of Object.entries(RAW)) id[k] = await save("items", { item_type: "raw_material", name, category_id: cat[c], unit_id: unit.kg, reorder_level: k === "cassava" ? 250 : 150, storage_location: "Dry store" });
for (const [k, [name, , u, c]] of Object.entries(PACK)) id[k] = await save("items", { item_type: "packaging", name, category_id: cat[c], unit_id: unit[u], reorder_level: k === "carton" ? 30 : 400 });
await save("item_unit_conversions", { item_id: id.beans, unit_id: unit.bag, factor: 50 }); await save("item_unit_conversions", { item_id: id.white, unit_id: unit.bag, factor: 50 });
// product: [name, raw, kg of raw for one 1 kg pack, retail, weight in sales mix]
const PROD = { bflour: ["Beans flour, 1 kg", "beans", 1.34, 2600, 5], wbeans: ["Peeled beans, 1 kg", "white", 1.22, 2300, 3], yflour: ["Yam flour (elubo), 1 kg", "yam", 3.7, 3900, 4], cflour: ["Cassava flour (lafun), 1 kg", "cassava", 3.6, 1750, 3], pflour: ["Plantain flour, 1 kg", "plantain", 3.1, 3800, 2] };
for (const [k, [name, raw, q]] of Object.entries(PROD)) { id[k] = await save("items", { item_type: "finished_good", name, category_id: cat[k === "wbeans" ? "Ready to cook" : "Flour"], unit_id: unit.pack, weight_kg: 1, reorder_level: 40, shelf_life_days: 240, storage_location: "Finished goods store" }); await boss("recipe_save", { product_id: id[k], notes: "For one 1 kg pack.", items: [{ item_id: id[raw], quantity: q }, { item_id: id.pouch, quantity: 1 }, { item_id: id.label, quantity: 1 }] }); }

const sup = {};
for (const [k, name, phone, what] of [["farm", "Saki Farmers Cooperative", "0800 000 0101", "Beans and yam"], ["bodija", "Bodija Market Traders", "0800 000 0102", "Beans, plantain"], ["ogbomoso", "Ogbomoso Cassava Growers", "0800 000 0103", "Cassava"], ["pack", "Clearpack Nigeria", "0800 000 0104", "Pouches, labels, cartons"], ["mach", "Ibadan Machine Works", "0800 000 0105", "Milling machines and parts"]]) sup[k] = await save("suppliers", { name, phone, items_supplied: what, address: "Oyo State" });
const FROM = { beans: "farm", white: "bodija", yam: "farm", cassava: "ogbomoso", plantain: "bodija" };
const cust = [];
for (const [full_name, category, state, country] of [["Mrs Folake Williams", "retail", "Lagos", "Nigeria"], ["Chidi Nwosu", "retail", "Lagos", "Nigeria"], ["Amina Yusuf", "regular", "FCT", "Nigeria"], ["Mama Tope Stores", "wholesale", "Oyo", "Nigeria"], ["FreshBasket Supermarket", "wholesale", "Lagos", "Nigeria"], ["Garki Foods Distribution", "distributor", "FCT", "Nigeria"], ["Port City Groceries", "distributor", "Rivers", "Nigeria"], ["Yemi Alade-Cole", "international", "London", "United Kingdom"], ["Seun Adebayo", "retail", "Ogun", "Nigeria"], ["Kemi Lawal", "new", "Osun", "Nigeria"]]) cust.push({ id: await save("customers", { full_name, category, state, country, phone: `0800 000 02${10 + cust.length}`, address: `${10 + cust.length} Market Road` }), category });

await boss("money_record", { kind: "capital", amount: 9_500_000, account_id: cash["1010"], date: day(0), description: "Money to start the season" });
await boss("money_record", { kind: "transfer", amount: 400_000, account_id: cash["1010"], to_account_id: cash["1000"], date: day(0), description: "Petty cash" });
for (const a of [["Hammer mill", "Processing machines", 1_450_000, 90], ["Continuous band sealer", "Weighing & sealing", 185_000, 60], ["Digital platform scale, 300 kg", "Weighing & sealing", 120_000, 180], ["Generator, 20 kVA", "Power equipment", 2_100_000, 60], ["Solar dryer", "Processing machines", 980_000, 120]]) await boss("asset_save", { name: a[0], category_id: acat[a[1]], purchase_price: a[2], purchase_date: day(0), funded_by: "opening", supplier_id: sup.mach, warehouse_id: store.id, location: "Factory floor", condition: "good", maintenance_interval_days: a[3], next_maintenance: day(DAYS + 12), assigned_staff_id: staff.factory });

const rise = (n) => 1 + (n / DAYS) * 0.11; // prices drift up through the season
const buy = async (n, supplier, lines, transport, pay = 1) => { const p = await boss("purchase_create", { supplier_id: sup[supplier], purchase_date: day(n), transport_cost: transport, items: lines.map(([k, q, pr, u]) => ({ line_type: "stock", item_id: id[k], unit_id: unit[u], quantity: q, unit_price: pr })) }); const items = (await admin.from("purchase_items").select("id,quantity").eq("purchase_id", p.id)).data; await boss("purchase_receive", { purchase_id: p.id, warehouse_id: store.id, receipt_date: day(n), items: items.map((i) => ({ purchase_item_id: i.id, quantity: i.quantity })) }); const due = (await admin.from("purchases").select("total_amount").eq("id", p.id).single()).data.total_amount; if (pay > 0) await boss("purchase_pay", { purchase_id: p.id, amount: Math.round(due * pay), account_id: cash["1010"], payment_method: "Transfer", payment_date: day(n) }); return p.id; };
const spend = async (n, description, amount, category, extra = {}) => { const e = await as.accounts("expense_create", { description, amount, category_id: exp[category], expense_date: day(n), confirm_duplicate: true, ...extra }); await boss("expense_decide", { id: e.id, action: "approved" }); await boss("expense_pay", { id: e.id, amount, account_id: amount < 60_000 ? cash["1000"] : cash["1010"], payment_date: day(n) }); };
const stock = async (k) => Number((await admin.from("inventory_balances").select("quantity").eq("item_id", id[k])).data.reduce((s, x) => s + Number(x.quantity), 0));
let wages = 0, diesel = 0; // paid at each month end
const make = async (n, k, packs, status = "approved") => {
  const [, raw, q] = PROD[k], need = +(packs * q).toFixed(1), good = Math.round(packs * (0.965 + rnd() * 0.05)), labour = 4000 + packs * 95, fuel = 1500 + packs * 42;
  const by = status === "approved" ? boss : as.supervisor;
  const b = await by("batch_create", { production_date: day(n), warehouse_id: store.id, supervisor_id: uid.supervisor, outputs: [{ item_id: id[k], expected_qty: packs }], inputs: [{ item_id: id[raw], quantity: need }, { item_id: id.pouch, quantity: packs + 2 }, { item_id: id.label, quantity: packs + 2 }] });
  if (status === "draft") return; await by("batch_issue", { batch_id: b.id }); wages += labour; diesel += fuel; if (status === "open") return;
  const [o] = (await admin.from("production_outputs").select("id").eq("batch_id", b.id)).data; await by("batch_submit", { batch_id: b.id, outputs: [{ id: o.id, actual_qty: good }], wastage_kg: +(need * 0.012).toFixed(1), wastage_reason: "Bad seeds and peel" }); if (status === "approved" && (await admin.from("production_batches").select("status").eq("id", b.id).single()).data.status === "submitted") await boss("batch_decide", { id: b.id, approve: true });
};
const setPrices = async (n, up = 1) => { for (const [k, [, , , retail]] of Object.entries(PROD)) for (const [l, f] of [["retail", 1], ["wholesale", 0.89], ["distributor", 0.84], ["international", 1.55]]) await boss("price_save", { item_id: id[k], price_list_id: price[l], method: "manual", price: Math.round((retail * f * up) / 50) * 50, note: n ? "Season review" : "Opening price list" }); };

await buy(0, "pack", [["pouch", 6000, 85, "pcs"], ["label", 6000, 25, "pcs"], ["carton", 250, 450, "pcs"]], 25_000);
for (const k of Object.keys(RAW)) await buy(1, FROM[k], [k === "beans" || k === "white" ? [k, 12, RAW[k][1] * 50, "bag"] : [k, k === "cassava" ? 700 : 600, RAW[k][1], "kg"]], 30_000);
await setPrices(0);
const order = async (n, c, lines, o = {}) => { const s = await boss("order_create", { customer_id: c.id, order_date: day(n), warehouse_id: store.id, delivery_charge: ["distributor", "wholesale"].includes(c.category) ? 8000 : c.category === "international" ? 45_000 : 2500, items: lines, ...o }); await boss("order_confirm", { id: s.id }); return s.id; };

const kinds = Object.keys(PROD), mix = kinds.flatMap((k) => Array(PROD[k][4]).fill(k)); let made = 0, sold = 0;
for (let n = 2; n < DAYS; n++) {
  const wd = new Date(day(n)).getUTCDay(), dom = +day(n).slice(8);
  if ([1, 3, 5].includes(wd)) { const lv = await Promise.all(kinds.map(stock)), k = kinds.map((x, i) => [x, lv[i] / PROD[x][4]]).sort((a, b) => a[1] - b[1])[0][0], packs = pick([110, 130, 150]), raw = PROD[k][1], need = packs * PROD[k][2]; if ((await stock(raw)) < need + 20) await buy(n, FROM[raw], [["beans", "white"].includes(raw) ? [raw, Math.ceil((need * 1.6) / 50), Math.round(RAW[raw][1] * rise(n) * 50), "bag"] : [raw, Math.ceil((need * 1.7) / 10) * 10, Math.round(RAW[raw][1] * rise(n)), "kg"]], 18_000 + int(0, 12) * 1000, n > DAYS - 15 && rnd() < 0.6 ? 0.5 : 1); if ((await stock("pouch")) < 500) await buy(n, "pack", [["pouch", 4000, 88, "pcs"], ["label", 4000, 26, "pcs"]], 20_000); await make(n, k, packs); made++; }
  if (wd !== 0 && rnd() < 0.72) {
    const c = pick(cust), big = { wholesale: [15, 40], distributor: [30, 70], international: [10, 24] }[c.category] ?? [1, 6], lines = []; for (const k of [...new Set([pick(mix), pick(mix)])]) { const s = await stock(k), q = Math.min(int(...big), Math.floor(s * 0.8)); if (q > 0) lines.push({ item_id: id[k], quantity: q }); }
    if (lines.length) { const o = await order(n, c, lines), inv = await boss("invoice_create", { order_id: o, invoice_date: day(n), due_date: day(n + 7), issue: true }); await boss("order_dispatch", { id: o, dispatch_date: day(n), driver: "Sani Bello", vehicle: "Van 1" }); await boss("order_status", { id: o, status: "delivered" }); const t = Number((await admin.from("invoices").select("total_amount").eq("id", inv.id).single()).data.total_amount), late = n > DAYS - 20 && rnd() < 0.45; if (!late) await boss("payment_receive", { invoice_id: inv.id, amount: t, account_id: t < 20_000 ? cash["1020"] : cash["1010"], payment_method: t < 20_000 ? "POS" : "Transfer", payment_date: day(n) }); else if (rnd() < 0.5) await boss("payment_receive", { invoice_id: inv.id, amount: Math.round(t / 2), account_id: cash["1010"], payment_method: "Transfer", payment_date: day(n) }); sold++; }
  }
  if (dom === 27 || n === DAYS - 1) { if (wages) { await spend(n, "Factory wages", wages, "Salaries", { department_id: dept.Production }); await spend(n, "Diesel for the mill", diesel, "Fuel", { department_id: dept.Production }); wages = diesel = 0; } if (dom === 27) { await spend(n, "Office and sales salaries", 260_000, "Salaries", { department_id: dept.Administration }); await spend(n, "Electricity bill", 38_000 + int(0, 9) * 1000, "Electricity"); await spend(n, "Internet and phone", 15_000, "Administrative expenses"); } }
  if (dom === 10) { await spend(n, "Instagram and WhatsApp adverts", 35_000, "Marketing", { department_id: dept["Sales & Marketing"] }); await spend(n, "Van fuel", 28_000, "Fuel", { department_id: dept.Logistics }); }
  if (dom === 1) await boss("money_record", { kind: "transfer", amount: 180_000, account_id: cash["1010"], to_account_id: cash["1000"], date: day(n), description: "Petty cash" });
  if (n === 60) await setPrices(60, 1.06);
}
// Unfinished work, so every screen has something to act on
await boss("adjustment_create", { item_id: id.white, warehouse_id: store.id, kind: "damage", quantity: 6, reason: "Two torn bags got wet", adjustment_date: day(DAYS - 9) });
await as.store("adjustment_create", { item_id: id.pouch, warehouse_id: store.id, kind: "damage", quantity: 40, reason: "Pouches came with bad seals", adjustment_date: today });
await as.supervisor("expense_create", { description: "New sieve for the mill", amount: 14_500, category_id: exp["Factory maintenance"], expense_date: today, department_id: dept.Production, payee: "Ibadan Machine Works" });
await as.logistics("expense_create", { description: "Toll and parking, Lagos trip", amount: 7_200, category_id: exp.Transportation, expense_date: today, department_id: dept.Logistics });
await as.buyer("purchase_create", { supplier_id: sup.farm, purchase_date: today, transport_cost: 25_000, notes: "Price holds until Friday", items: [{ line_type: "stock", item_id: id.beans, unit_id: unit.bag, quantity: 10, unit_price: 55_500 }] });
for (const k of ["beans", "plantain"]) await buy(DAYS - 1, FROM[k], [k === "beans" ? [k, 10, 55_000, "bag"] : [k, 500, 675, "kg"]], 20_000, 0);
await make(DAYS, "bflour", 120, "submitted"); await make(DAYS, "pflour", 90, "open");
const part = await order(DAYS - 1, cust[5], [{ item_id: id.bflour, quantity: 30 }, { item_id: id.yflour, quantity: 260 }]); const its = (await admin.from("sales_order_items").select("id,item_id").eq("order_id", part)).data; await boss("order_dispatch", { id: part, dispatch_date: today, driver: "Sani Bello", items: [{ order_item_id: its.find((i) => i.item_id === id.bflour).id, quantity: 20 }] });
await order(DAYS, cust[0], [{ item_id: id.bflour, quantity: 4 }, { item_id: id.cflour, quantity: 3 }]);
await as.sales("quotation_create", { customer_id: cust[4].id, channel: "wholesale", quote_date: today, valid_until: day(DAYS + 14), items: [{ item_id: id.bflour, quantity: 60 }, { item_id: id.yflour, quantity: 40 }] });
await as.sales("quotation_create", { customer_id: cust[7].id, channel: "international", quote_date: today, valid_until: day(DAYS + 14), delivery_charge: 60_000, display_currency: "GBP", display_rate: 2050, items: [{ item_id: id.yflour, quantity: 24 }] });
const [sealer] = (await admin.from("assets").select("id").eq("name", "Continuous band sealer")).data; await as.supervisor("asset_maintenance_report", { asset_id: sealer.id, kind: "breakdown", description: "Heating belt has snapped", reported_on: today });
// Bags given to workers, processed stock, packing and prices by pack size
{
  const TYPE = map(await all("process_types"), "name"), tail = { smallBag: ["Nylon bag, 1 kg", 40], bigBag: ["Woven bag, 5 kg", 120], bottle1: ["Bottle, 1 litre", 150], keg5: ["Keg, 5 litres", 520], palm: ["Palm oil (bulk)", 1450, "L"] };
  for (const [k, [name, , u]] of Object.entries(tail)) id[k] = await save("items", { item_type: k === "palm" ? "raw_material" : "packaging", name, unit_id: unit[u ?? "pcs"], category_id: cat[k === "palm" ? "Other produce" : "Bags"], reorder_level: k === "palm" ? 20 : 50 });
  id.egusi = await save("items", { item_type: "raw_material", name: "Egusi in shell", category_id: cat["Other produce"], unit_id: unit.kg, reorder_level: 50 });
  await buy(DAYS - 26, "pack", [["smallBag", 900, 40, "pcs"], ["bigBag", 200, 120, "pcs"], ["bottle1", 200, 150, "pcs"], ["keg5", 80, 520, "pcs"]], 0);
  await buy(DAYS - 25, "farm", [["beans", 24, 55_000, "bag"], ["egusi", 220, 780, "kg"]], 24_000); await buy(DAYS - 20, "bodija", [["palm", 200, 1450, "L"]], 8_000);
  const beans = await boss("product_save", { name: "Picked beans", raw_item_id: id.beans, unit_id: unit.kg, expected_yield_pct: 97, packing_type_id: TYPE.Packaging, stages: [{ process_type_id: TYPE.Picking, output_name: "Picked beans, bulk", multi_day: true, needs_worker: true, records_loss: true, stock_daily: true, max_days: 5 }] });
  const egusi = await boss("product_save", { name: "Shelled egusi", raw_item_id: id.egusi, unit_id: unit.kg, expected_yield_pct: 80, packing_type_id: TYPE.Packaging, stages: [{ process_type_id: TYPE.Picking, name: "Shelling and picking", output_name: "Shelled egusi, bulk", multi_day: true, needs_worker: true, records_loss: true, stock_daily: true, max_days: 6 }] });
  const palm = await boss("product_save", { name: "Palm oil", raw_item_id: id.palm, unit_id: unit.L, packing_type_id: TYPE.Bottling, stages: [] });
  const stages = await all("product_stages"), stage = (p) => stages.find((x) => x.product_id === p.id).id, names = ["Iya Bose", "Sadia Lawal", "Ronke Alao", "Bukola Idowu", "Chidi Okeke"], hands = [];
  for (const full_name of names) hands.push((await boss("staff_save", { full_name, job_title: "Picker", department_id: dept.Production, status: "active" })).id);
  const bag = async (p, n, worker, size, days, out, ref, finish = true) => { const j = await as.factory("job_start", { stage_id: stage(p), worker_id: hands[worker], quantity: size, started_on: day(n), warehouse_id: store.id, bag_ref: ref }); for (let d = 0; d < days; d++) await as.factory("job_entry", { job_id: j.id, entry_date: day(n + d), output_qty: +(out / days + (d % 2 ? 0.6 : -0.6) * (d < days - (days % 2) ? 1 : 0)).toFixed(2), loss_qty: Math.floor(((finish ? size - out : size * 0.02) / days) * 100 - 1) / 100 }); if (finish) await as.factory("job_finish", { id: j.id, completed_on: day(n + days - 1), loss_note: "Stones and bad seeds" }); return j; };
  let k = 1; const ref = (c) => `${c}-${String(k++).padStart(3, "0")}`;
  await bag(beans, DAYS - 18, 0, 50, 4, 48.4, ref("BNS")); await bag(beans, DAYS - 17, 1, 50, 3, 48.9, ref("BNS")); await bag(egusi, DAYS - 16, 2, 40, 4, 31.6, ref("EGS")); await bag(beans, DAYS - 13, 0, 50, 4, 47.6, ref("BNS")); await bag(egusi, DAYS - 11, 2, 40, 5, 32.3, ref("EGS"));
  const run = await as.factory("run_start", { stage_id: stage(beans), warehouse_id: store.id, started_on: day(DAYS - 3), bag_size: 50, shares: [[0, 5], [1, 4], [4, 3]].map(([w, amount]) => ({ worker_id: hands[w], amount })) });
  for (const [d, a] of [[3, [24, 15, 20]], [2, [24.5, 18, 21]], [1, [26, 15.4, 7]], [0, [12, 11, 16.5]]]) {
    const open = (await all("production_jobs")).filter((j) => j.run_id === run.id && j.status === "active").sort((x, y) => x.bag_no - y.bag_no), entry_date = day(DAYS - d); await as.factory("run_entry", { entry_date, entries: open.map((j, i) => ({ job_id: j.id, output_qty: a[i] })) });
    if (d === 2) await as.factory("job_finish", { id: open[0].id, completed_on: entry_date, loss_note: "Stones" }); if (d === 1) for (const j of open.slice(1)) await as.factory("job_finish", { id: j.id, completed_on: entry_date, loss_note: "Stones and bad beans" });
  } await bag(egusi, DAYS - 7, 3, 40, 5, 21, ref("EGS"), false); await bag(egusi, DAYS, 2, 40, 1, 7.5, ref("EGS"), false);
  const size = (p, quantity, materials, other = []) => boss("pack_save", { product_id: p.id, quantity, materials: materials.map(([m, q]) => ({ item_id: id[m], quantity: q })), other_costs: other, reorder_level: 5 });
  const b1 = await size(beans, 1, [["smallBag", 1], ["label", 1]]), b5 = await size(beans, 5, [["bigBag", 1], ["label", 1]]), e1 = await size(egusi, 1, [["smallBag", 1], ["label", 1]]), e2 = await size(egusi, 2, [["smallBag", 2], ["label", 1]], [{ name: "Handling", amount: 20 }]), o1 = await size(palm, 1, [["bottle1", 1], ["label", 1]]), o5 = await size(palm, 5, [["keg5", 1], ["label", 1]]);
  const P = price, set = (x, r, w, d, extra = {}) => boss("prices_save", { items: [["retail", r], ["wholesale", w], ["distributor", d]].map(([l, v]) => ({ item_id: x.item_id, price_list_id: P[l], price: v })), ...extra });
  const packIt = (p, n, lines, extra = {}) => as.factory("packing_record", { kind: "pack", product_id: p.id, warehouse_id: store.id, pack_date: day(n), staff_id: staff.factory, lines: lines.map(([x, packs]) => ({ item_id: x.item_id, packs })), ...extra });
  await packIt(beans, DAYS - 10, [[b5, 6], [b1, 20]]); await packIt(beans, DAYS - 6, [[b5, 8]], { wastage_qty: 0.5, wastage_reason: "Spilled while weighing" }); await packIt(egusi, DAYS - 8, [[e2, 12], [e1, 10]]); await packIt(palm, DAYS - 15, [[o5, 10], [o1, 20]]); await packIt(egusi, DAYS - 2, [[e2, 8]]);
  await set(b1, 1650, 1550, 1500); await set(b5, 7900, 7500, 7300); await set(e1, 1500, 1400, 1350); await set(e2, 2950, 2800, 2700); await set(o1, 2100, 1950, 1900); await set(o5, 9800, 9300, 9100);
  await set(e1, 1000, 980, 950, { note: "Market price of egusi fell this week", confirm_duplicate: true });
  for (const [ref, location] of [["DR-01", "Store room B, left wall"], ["DR-02", "Store room B, by the door"]]) { const c = await as.store("container_save", { warehouse_id: store.id, kind: "Sealed drum", ref, location }); const lots = (await admin.from("inventory_balances").select("lot_id,quantity,items!inner(item_type)").eq("items.item_type", "processed").gt("quantity", 5)).data.filter((l) => l.lot_id); const l = lots[ref === "DR-01" ? 0 : lots.length - 1]; await as.store("storage_put", { lot_id: l.lot_id, container_id: c.id, quantity: 5, stored_on: today }); }
}
await boss("depreciation_run", {}); const months = [...new Set(Array.from({ length: DAYS }, (_, i) => day(i).slice(0, 7)))].filter((m) => m < today.slice(0, 7)).slice(0, -1); for (const m of months) await boss("period_close", { month: `${m}-01` });
await admin.rpc("run_daily_jobs");
console.log(`Demo business ready: ${made} batches and ${sold} sales over ${DAYS} days.\nSign in as owner@demo.oloyin.test${process.env.DEMO_PASSWORD ? "" : ` with password ${password}`}.\nStaff logins: ${people.map((p) => p[1]).join(", ")} @demo.oloyin.test (same password).`);
