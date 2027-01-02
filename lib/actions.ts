import { z } from "zod";

/** Every write the app can make: validated here, again in the database, and sent through one route. */
const text = z.string().trim().max(2000);
const opt = text.nullish();
const id = z.uuid("Please choose from the list.");
const oid = z.union([z.uuid(), z.literal("")]).nullish();
const num = z.union([z.number(), z.string().trim().min(1, "Enter a number.")]).transform((v, c) => {
  const n = Number(String(v).replace(/,/g, ""));
  if (!Number.isFinite(n) || Math.abs(n) > 1e12) { c.addIssue({ code: "custom", message: "Enter a valid number." }); return z.NEVER; }
  return n;
});
const onum = z.union([z.literal("").transform(() => null), z.null(), num]).optional();
const pos = num.refine((n) => n > 0, "Must be more than zero.");
const day = z.iso.date("Choose a date.");
const oday = z.union([day, z.literal("")]).nullish();
const bool = z.boolean().optional();
const file = z.object({ path: text, name: text, mime: opt, size: z.number().optional() });
const files = z.array(file).max(6).optional();
const reason = text.min(3, "Please give a reason.");
const lines = <T extends z.ZodRawShape>(s: T) => z.array(z.object(s)).max(200);
const cost = z.object({ cost_type: z.enum(["labour", "fuel", "electricity", "transportation", "other"]), description: opt, amount: pos });
const pay = { amount: pos, account_id: id, payment_method: opt, payment_date: oday, reference: opt };
const withId = z.object({ id });
const decide = z.object({ id, approve: z.boolean(), note: opt });
const withReason = z.object({ id, reason });
const sale = {
  customer_id: id, channel: z.enum(["retail", "wholesale", "distributor", "international", ""]).nullish(),
  items: lines({ item_id: id, quantity: pos, unit_price: onum, discount: onum }).min(1, "Add at least one product."),
  order_discount: onum, delivery_charge: onum, notes: opt, display_currency: z.enum(["", "USD", "GBP", "EUR", "CAD"]).nullish(), display_rate: onum,
};
const delivery = { delivery_name: opt, delivery_phone: opt, delivery_address: opt, delivery_state: opt, delivery_country: opt, delivery_note: opt, expected_delivery: oday, warehouse_id: oid };
const scalar = z.union([z.string().max(4000), z.number(), z.boolean(), z.null()]);
const used = lines({ item_id: id, quantity: pos, unit_id: oid });
const custom = z.record(z.string(), scalar).optional();

export const ACTIONS = {
  master_save: z.object({ entity: text, id: oid, data: z.record(z.string(), scalar) }),
  recipe_save: z.object({ product_id: id, notes: opt, items: lines({ item_id: id, quantity: pos }) }),
  purchase_create: z.object({ supplier_id: id, purchase_date: day, expected_date: oday, supplier_invoice_no: opt, notes: opt, transport_cost: onum, additional_cost: onum, attachments: files,
    items: lines({ line_type: z.enum(["stock", "asset", "expense"]), item_id: oid, description: opt, asset_category_id: oid, unit_id: oid, quantity: pos, unit_price: num }).min(1, "Add at least one item.") }),
  purchase_decide: decide, purchase_cancel: withReason, receipt_reverse: withReason, purchase_payment_void: withReason,
  purchase_receive: z.object({ purchase_id: id, warehouse_id: id, receipt_date: oday, note: opt, items: lines({ purchase_item_id: id, quantity: onum }) }),
  purchase_pay: z.object({ purchase_id: id, ...pay }),
  opening_correct: z.object({ id, quantity: pos, unit_id: oid, unit_cost: num, reason }),
  adjustment_create: z.object({ item_id: id, warehouse_id: id, lot_id: oid, unit_id: oid, kind: z.enum(["opening", "increase", "decrease", "damage", "expired"]), quantity: pos, unit_cost: onum, expiry_date: oday, adjustment_date: oday, reason, attachments: files }),
  adjustment_decide: decide,
  stock_transfer: z.object({ from_warehouse_id: id, to_warehouse_id: id, transfer_date: oday, note: opt, items: lines({ item_id: id, quantity: pos }).min(1, "Add at least one item.") }),
  count_start: z.object({ warehouse_id: id, item_type: opt, note: opt }), count_submit: z.object({ id, items: lines({ id, counted_qty: onum }) }), count_decide: decide,
  batch_create: z.object({ batch_type: z.enum(["production", "packaging"]).optional(), production_date: day, warehouse_id: id, supervisor_id: oid, allocation_method: z.enum(["quantity", "manual"]).optional(), notes: opt,
    outputs: lines({ item_id: id, expected_qty: onum, cost_share_pct: onum }).min(1, "Choose a product."), inputs: lines({ item_id: id, quantity: pos, unit_id: oid, for_item_id: oid }), expenses: z.array(cost).optional() }),
  batch_issue: z.object({ batch_id: id, items: lines({ item_id: id, quantity: pos, unit_id: oid, output_id: oid }).optional() }),
  batch_return: z.object({ batch_id: id, input_id: id, quantity: pos }),
  batch_expense_add: cost.extend({ batch_id: id }), batch_expense_remove: z.object({ batch_id: id, id }),
  batch_submit: z.object({ batch_id: id, outputs: lines({ id, actual_qty: num, expiry_date: oday, cost_share_pct: onum }), wastage_kg: onum, wastage_reason: opt, attachments: files }),
  batch_decide: decide, batch_cancel: withReason,
  process_type_save: z.object({ id: oid, name: text.min(2), kind: z.enum(["processing", "packing"]).optional(), one_at_a_time: bool, needs_worker: bool, needs_equipment: bool, multi_day: bool, records_loss: bool, uses_consumables: bool, may_gain: bool, is_active: bool, fields: lines({ key: opt, label: text.min(1, "Name every box."), type: z.enum(["text", "number", "check"]), required: bool }) }),
  product_save: z.object({ id: oid, name: text.min(2, "Enter the product name."), category_id: oid, raw_item_id: oid, raw_name: opt, unit_id: oid, expected_yield_pct: onum, packing_type_id: oid, packing_needs_approval: bool, notes: opt, is_active: bool, attachments: files,
    stages: lines({ id: oid, process_type_id: id, name: opt, output_item_id: oid, output_name: opt, is_optional: bool, multi_day: bool, needs_worker: bool, needs_equipment: bool, records_loss: bool, stock_daily: bool, needs_approval: bool, expected_yield_pct: onum, max_days: onum }) }),
  job_start: z.object({ stage_id: id, worker_id: oid, asset_id: oid, lot_id: oid, input_item_id: oid, quantity: pos, unit_id: oid, bag_ref: opt, warehouse_id: id, started_on: oday, notes: opt, materials: used.optional() }),
  run_start: z.object({ stage_id: id, warehouse_id: id, lot_id: oid, input_item_id: oid, asset_id: oid, started_on: oday, notes: opt, bag_size: onum, shares: z.array(z.object({ worker_id: oid, amount: pos })).min(1, "Say who is working.").max(60), materials: used.optional() }),
  run_entry: z.object({ entry_date: oday, entries: z.array(z.object({ job_id: id, output_qty: onum, loss_qty: onum })).min(1, "Enter what was produced.").max(60) }), job_assign: z.object({ id, worker_id: id }), run_cancel: withReason,
  job_entry: z.object({ job_id: id, entry_date: oday, staff_id: oid, asset_id: oid, input_qty: onum, output_qty: onum, loss_qty: onum, custom, note: opt, materials: used.optional() }), job_entry_void: withReason,
  job_material_add: z.object({ job_id: id, item_id: id, quantity: pos, unit_id: oid, used_on: oday }), job_cost_add: z.object({ job_ids: z.array(id).min(1, "Choose the work."), kind: z.enum(["processing", "transport", "other"]).optional(), description: text.min(2, "Say what the cost was for."), amount: pos, account_id: oid, cost_date: oday }),
  job_finish: z.object({ id, completed_on: oday, leftover_qty: onum, loss_note: opt, custom, confirm_duplicate: bool }), job_decide: decide, job_cancel: withReason,
  container_save: z.object({ id: oid, warehouse_id: oid, kind: text.min(2), ref: text.min(1), location: opt, is_active: bool }), storage_put: z.object({ lot_id: id, container_id: id, quantity: pos, stored_on: oday, note: opt }), storage_take: withId,
  packing_record: z.object({ kind: z.enum(["pack", "repack"]).optional(), product_id: id, source_lot_id: oid, warehouse_id: id, to_warehouse_id: oid, container_id: oid, pack_date: oday, staff_id: oid, wastage_qty: onum, wastage_reason: opt, recovered_qty: onum, notes: opt, custom, attachments: files,
    lines: lines({ item_id: id, packs: pos, expiry_date: oday }).min(1, "Enter the number of packs made."), opened: lines({ item_id: id, lot_id: oid, packs: pos }).optional(), materials: lines({ item_id: id, quantity: num }).optional() }),
  packing_decide: decide, packing_reverse: withReason,
  pack_save: z.object({ id: oid, product_id: oid, item_id: oid, name: opt, quantity: pos, unit_id: oid, packaging_cost: onum, min_price: onum, reorder_level: onum, shelf_life_days: onum, is_active: bool, other_costs: lines({ name: text.min(1, "Name every cost."), amount: num }), materials: lines({ item_id: id, quantity: pos }).optional() }),
  prices_save: z.object({ note: opt, confirm_duplicate: bool, items: lines({ item_id: id, price_list_id: id, price: onum }) }),
  standard_cost_approve: z.object({ product_id: id, method: z.enum(["last_month", "last_30", "last_60", "period", "manual"]), from_date: oday, to_date: oday, unit_cost: onum, seen_cost: onum, note: opt }),
  writedown_create: z.object({ item_id: id, unit_value: num, writedown_date: oday, reason }), writedown_decide: decide,
  price_save: z.object({ item_id: id, price_list_id: id, method: z.enum(["markup", "margin", "manual"]), pct: onum, price: onum, note: opt, confirm_duplicate: bool, components: lines({ name: text.min(1, "Name every cost."), amount: num }) }),
  order_create: z.object({ ...sale, ...delivery, order_date: oday }), order_confirm: withId, order_status: z.object({ id, status: z.enum(["processing", "ready", "delivered"]) }), order_cancel: withReason,
  order_dispatch: z.object({ id, dispatch_date: oday, driver: opt, vehicle: opt, tracking_no: opt, note: opt, items: lines({ order_item_id: id, quantity: onum }).optional() }),
  order_return: z.object({ id, reason, restock: bool, return_date: oday, items: lines({ order_item_id: id, quantity: onum }) }),
  invoice_create: z.union([z.object({ order_id: id, invoice_date: oday, due_date: oday, notes: opt, issue: bool }), z.object({ ...sale, ...delivery, invoice_date: oday, due_date: oday, issue: bool })]),
  invoice_issue: withId, invoice_cancel: withReason, invoice_apply_credit: withId,
  payment_receive: z.object({ invoice_id: oid, order_id: oid, customer_id: oid, note: opt, attachments: files, ...pay }), payment_void: withReason,
  customer_refund: z.object({ customer_id: id, amount: pos, account_id: id, refund_date: oday, reason }),
  quotation_create: z.object({ ...sale, quote_date: oday, valid_until: oday }), quotation_status: z.object({ id, status: z.enum(["sent", "accepted", "rejected"]) }), quotation_convert: z.object({ id, invoice: bool }),
  expense_create: z.object({ description: text.min(3, "Describe the expense."), amount: pos, category_id: id, expense_date: oday, department_id: oid, payee: opt, payment_method: opt, purchase_id: oid, asset_id: oid, charged_to_production: bool, confirm_duplicate: bool, attachments: files }),
  expense_decide: z.object({ id, action: z.enum(["approved", "rejected", "clarification"]), note: opt, charged_to_production: bool }), expense_respond: z.object({ id, note: reason, attachments: files }), expense_cancel: withReason, expense_payment_void: withReason,
  expense_pay: z.object({ id, ...pay }),
  asset_save: z.object({ id: oid, name: text.min(2), category_id: oid, purchase_price: onum, purchase_date: oday, funded_by: z.enum(["opening", "cash"]).optional(), account_id: oid, supplier_id: oid, serial_number: opt, warehouse_id: oid, location: opt, assigned_staff_id: oid, condition: opt, warranty_expiry: oday, warranty_details: opt, maintenance_interval_days: onum, next_maintenance: oday, useful_life_months: onum, salvage_value: onum, opening_depreciation: onum, notes: opt, attachments: files }),
  asset_transfer: z.object({ id, warehouse_id: oid, location: opt, assigned_staff_id: oid, event_date: oday, note: opt }),
  asset_maintenance_report: z.object({ asset_id: id, kind: z.enum(["scheduled", "repair", "breakdown"]), reported_on: oday, description: reason, vendor: opt }),
  asset_maintenance_complete: z.object({ id, completed_on: oday, cost: onum, vendor: opt, condition: opt, next_maintenance: oday }),
  asset_dispose: z.object({ id, disposed_on: oday, proceeds: onum, account_id: oid, replaced_by: oid, reason }), depreciation_run: z.object({ month: oday }),
  money_record: z.object({ kind: z.enum(["capital", "drawing", "other_income", "loan_received", "loan_repaid", "transfer"]), amount: pos, account_id: id, to_account_id: oid, date: oday, description: reason }),
  money_reverse: withReason, cash_account_save: z.object({ id: oid, name: text.min(2), bank_name: opt, account_number: opt, is_active: bool }), production_variance_settle: z.object({ date: oday, note: opt }),
  period_close: z.object({ month: day }), period_reopen: z.object({ month: day, reason }),
  staff_save: z.object({ id: oid, full_name: text.min(2, "Enter the full name."), phone: opt, email: opt, job_title: opt, department_id: oid, date_hired: oday, address: opt, emergency_contact: opt, notes: opt, role_id: oid, is_active: bool }),
  role_save: z.object({ id: oid, name: opt, description: opt, permissions: z.array(text) }), staff_access: z.object({ user_id: id, overrides: z.record(z.string(), z.boolean()) }),
  settings_save: z.record(z.string(), z.unknown()), warehouse_default: withId,
  notifications_read: z.object({ id: oid }), notification_prefs_save: z.object({ prefs: z.record(z.string(), z.boolean()) }),
} as const;
export type ActionName = keyof typeof ACTIONS;

/** Safe to queue on the phone: they are drafts, requests, or are re-checked for stock when they sync. */
export const OFFLINE_ACTIONS: ActionName[] = ["expense_create", "adjustment_create", "batch_create", "order_create", "job_entry"];

export function validate(name: string, payload: unknown): { data: Record<string, unknown> } | { error: string } {
  if (!Object.hasOwn(ACTIONS, name)) return { error: "Unknown action." };
  const r = ACTIONS[name as ActionName].safeParse(payload);
  if (r.success) return { data: r.data as Record<string, unknown> };
  const i = r.error.issues[0];
  const field = i.path.filter((p) => typeof p === "string").at(-1);
  const generic = /^(Invalid|Too|Expected)/.test(i.message);
  return { error: field && String(field) !== "items" ? `${String(field).replace(/_id$/, "").replace(/_/g, " ").replace(/^./, (c) => c.toUpperCase())}: ${generic ? "please check this field." : i.message}` : generic ? "Please check the form." : i.message };
}
