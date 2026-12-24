-- =====================================================================
-- 6. Access: read views, Row Level Security, grants, storage
--
-- * Browsers can only SELECT. Every write goes through an RPC that checks
--   permissions, so no table grants INSERT/UPDATE/DELETE to "authenticated".
-- * v_* views run with owner rights ON PURPOSE. Each one filters by the
--   caller's business and permission, and blanks cost columns for people
--   without costs.view (RLS alone cannot hide a column).
-- =====================================================================
create or replace function app.any_perm(variadic p text[]) returns boolean
language sql stable security definer set search_path = '' as $$ select exists (select 1 from unnest(p) x where app.has_perm(x)) $$;

create view public.v_stock with (security_barrier) as
  select i.id, i.business_id, i.item_type, i.sku, i.name, i.description, i.category_id, c.name as category, i.unit_id, u.code as unit, i.weight_kg, i.reorder_level, i.shelf_life_days, i.storage_location, i.price_review_needed, i.is_active,
    coalesce(b.q,0) as on_hand, coalesce(r.q,0) as reserved, coalesce(b.q,0) - coalesce(r.q,0) as available,
    case when coalesce(b.q,0) - coalesce(r.q,0) <= 0 then 'out' when i.reorder_level > 0 and coalesce(b.q,0) - coalesce(r.q,0) <= i.reorder_level then 'low' else 'ok' end as stock_status,
    case when (select app.has_perm('costs.view')) then coalesce(b.v,0) end as value,
    case when (select app.has_perm('costs.view')) and b.q > 0 then round(b.v/b.q,4) end as avg_cost
  from public.items i join public.units u on u.id = i.unit_id left join public.item_categories c on c.id = i.category_id
  left join (select item_id, sum(quantity) q, sum(value) v from public.inventory_balances group by 1) b on b.item_id = i.id
  left join (select item_id, sum(reserved_qty) q from public.sales_order_items where reserved_qty > 0 group by 1) r on r.item_id = i.id
  where i.business_id = (select app.biz()) and ((select app.any_perm('inventory.view','inventory.adjust','purchases.create','purchases.receive','production.view','costs.view'))
    or (i.item_type = 'finished_good' and (select app.any_perm('sales.view','sales.dispatch','invoices.view','pricing.view'))));

create view public.v_stock_lines with (security_barrier) as
  select b.id, b.item_id, i.name as item, i.item_type, u.code as unit, b.warehouse_id, w.name as warehouse, b.lot_id, l.lot_number, l.batch_id, l.production_date, l.expiry_date, l.quantity_produced, b.quantity,
    (select -coalesce(sum(m.quantity),0) from public.inventory_movements m where m.lot_id = b.lot_id and m.warehouse_id = b.warehouse_id and m.movement_type in ('sale_dispatch','sale_return')) as sold,
    (select -coalesce(sum(m.quantity),0) from public.inventory_movements m where m.lot_id = b.lot_id and m.warehouse_id = b.warehouse_id and m.movement_type in ('damage','expiry')) as damaged,
    case when (select app.has_perm('costs.view')) then b.value end as value, case when (select app.has_perm('costs.view')) then coalesce(l.unit_cost, case when b.quantity > 0 then round(b.value/b.quantity,4) end) end as unit_cost
  from public.inventory_balances b join public.items i on i.id = b.item_id join public.units u on u.id = i.unit_id join public.warehouses w on w.id = b.warehouse_id left join public.inventory_lots l on l.id = b.lot_id
  where b.business_id = (select app.biz()) and (select app.any_perm('inventory.view','inventory.adjust','costs.view'));

create view public.v_movements with (security_barrier) as
  select m.id, m.item_id, i.name as item, i.item_type, u.code as unit, w.name as warehouse, l.lot_number, m.movement_type, m.quantity, m.balance_after, m.movement_date, m.source_type, m.source_id, m.reason, p.full_name as staff, m.created_at,
    case when (select app.has_perm('costs.view')) then m.value end as value
  from public.inventory_movements m join public.items i on i.id = m.item_id join public.units u on u.id = i.unit_id join public.warehouses w on w.id = m.warehouse_id left join public.inventory_lots l on l.id = m.lot_id left join public.profiles p on p.id = m.created_by
  where m.business_id = (select app.biz()) and (select app.any_perm('inventory.view','inventory.adjust','costs.view'));

create view public.v_adjustments with (security_barrier) as
  select a.id, a.adjustment_no, a.item_id, i.name as item, i.item_type, u.code as unit, w.name as warehouse, l.lot_number, a.kind, a.quantity, a.adjustment_date, a.reason, a.status, a.decision_note, a.requested_by, rp.full_name as requested_by_name, dp.full_name as decided_by_name, a.created_at,
    case when (select app.has_perm('costs.view')) then a.value end as value
  from public.stock_adjustments a join public.items i on i.id = a.item_id join public.units u on u.id = i.unit_id join public.warehouses w on w.id = a.warehouse_id left join public.inventory_lots l on l.id = a.lot_id left join public.profiles rp on rp.id = a.requested_by left join public.profiles dp on dp.id = a.decided_by
  where a.business_id = (select app.biz()) and (select app.any_perm('inventory.view','inventory.adjust','inventory.approve'));

create view public.v_purchases with (security_barrier) as
  select p.id, p.purchase_no, p.supplier_id, s.name as supplier, p.purchase_date, p.expected_date, p.supplier_invoice_no, p.notes, p.status, p.review_note, p.created_by, c.full_name as created_by_name, a.full_name as approved_by_name, p.approved_at, p.created_at,
    (select string_agg(pi.description, ', ' order by pi.id) from public.purchase_items pi where pi.purchase_id = p.id) as items,
    case when x.ok then p.subtotal end as subtotal, case when x.ok then p.transport_cost end as transport_cost, case when x.ok then p.additional_cost end as additional_cost, case when x.ok then p.total_amount end as total_amount,
    case when x.ok then p.received_value end as received_value, case when x.ok then p.amount_paid end as amount_paid, case when x.ok then p.total_amount - p.amount_paid end as balance,
    case when x.ok then case when p.amount_paid = 0 then 'unpaid' when p.amount_paid < p.total_amount then 'part_paid' else 'paid' end end as payment_status
  from public.purchases p join public.suppliers s on s.id = p.supplier_id left join public.profiles c on c.id = p.created_by left join public.profiles a on a.id = p.approved_by cross join (select app.any_perm('purchases.view','purchases.pay') as ok) x
  where p.business_id = (select app.biz()) and (x.ok or (p.status in ('approved','partially_received','received') and (select app.has_perm('purchases.receive'))) or p.created_by = (select auth.uid()));

create view public.v_purchase_items with (security_barrier) as
  select pi.id, pi.purchase_id, pi.line_type, pi.item_id, i.item_type, pi.description, pi.quantity, u.code as unit, pi.base_quantity, bu.code as base_unit, pi.received_quantity,
    case when x.ok then pi.unit_price end as unit_price, case when x.ok then pi.line_total end as line_total, case when x.ok then pi.landed_total end as landed_total, case when x.ok then round(pi.landed_total/pi.base_quantity,2) end as landed_unit_cost
  from public.purchase_items pi join public.v_purchases p on p.id = pi.purchase_id left join public.units u on u.id = pi.unit_id left join public.items i on i.id = pi.item_id left join public.units bu on bu.id = i.unit_id cross join (select app.any_perm('purchases.view','purchases.pay') as ok) x
  where pi.business_id = (select app.biz());

create view public.v_receipts with (security_barrier) as
  select g.id, g.receipt_no, g.purchase_id, g.receipt_date, w.name as warehouse, g.note, g.reversed_at, p.full_name as received_by_name, g.created_at, case when (select app.any_perm('purchases.view','purchases.pay')) then g.value end as value,
    (select jsonb_agg(jsonb_build_object('item',pi.description,'quantity',gi.quantity,'unit',u.code)) from public.goods_receipt_items gi join public.purchase_items pi on pi.id = gi.purchase_item_id left join public.units u on u.id = pi.unit_id where gi.receipt_id = g.id) as items
  from public.goods_receipts g join public.warehouses w on w.id = g.warehouse_id left join public.profiles p on p.id = g.received_by
  where g.business_id = (select app.biz()) and (select app.any_perm('purchases.view','purchases.receive','purchases.pay'));

create view public.v_purchase_payments with (security_barrier) as
  select y.id, y.payment_no, y.purchase_id, pu.purchase_no, y.supplier_id, s.name as supplier, y.amount, a.name as account, y.payment_method, y.payment_date, y.reference, y.voided_at, y.void_reason, p.full_name as recorded_by, y.created_at
  from public.purchase_payments y join public.purchases pu on pu.id = y.purchase_id join public.suppliers s on s.id = y.supplier_id join public.financial_accounts a on a.id = y.account_id left join public.profiles p on p.id = y.created_by
  where y.business_id = (select app.biz()) and (select app.any_perm('purchases.view','purchases.pay'));

create view public.v_suppliers with (security_barrier) as
  select s.id, s.name, s.contact_person, s.phone, s.email, s.address, s.items_supplied, s.notes, s.is_active, s.created_at, case when x.ok then s.bank_details end as bank_details, coalesce(t.n,0) as purchase_count, t.last_date as last_purchase,
    case when x.ok then coalesce(t.total,0) end as total_purchases, case when x.ok then coalesce(t.owed,0) end as outstanding
  from public.suppliers s left join (select supplier_id, count(*) n, max(purchase_date) last_date, sum(total_amount) total, sum(received_value - amount_paid) owed from public.purchases where status not in ('cancelled','rejected','pending') group by 1) t on t.supplier_id = s.id cross join (select app.any_perm('purchases.view','purchases.pay') as ok) x
  where s.business_id = (select app.biz()) and (select app.any_perm('suppliers.view','suppliers.manage','purchases.create'));

create view public.v_batches with (security_barrier) as
  select b.id, b.batch_number, b.batch_type, b.production_date, b.warehouse_id, w.name as warehouse, b.status, b.allocation_method, b.supervisor_id, s.full_name as supervisor, b.wastage_kg, b.wastage_reason, b.notes, b.review_note, b.input_weight_kg, b.output_weight_kg, b.yield_pct, b.loss_kg, b.submitted_at, a.full_name as approved_by_name, b.approved_at, b.created_by, b.created_at,
    (select string_agg(i.name, ', ' order by o.id) from public.production_outputs o join public.items i on i.id = o.item_id where o.batch_id = b.id) as products,
    (select string_agg(app.qty(coalesce(o.actual_qty, o.expected_qty)) || ' ' || u.code, ', ' order by o.id) from public.production_outputs o join public.items i on i.id = o.item_id join public.units u on u.id = i.unit_id where o.batch_id = b.id) as quantities,
    case when x.ok then b.material_cost end as material_cost, case when x.ok then b.packaging_cost end as packaging_cost, case when x.ok then b.labour_cost end as labour_cost, case when x.ok then b.overhead_cost end as overhead_cost,
    case when x.ok then coalesce(b.total_cost, (select sum(total_cost) from public.production_inputs where batch_id = b.id)) end as total_cost
  from public.production_batches b join public.warehouses w on w.id = b.warehouse_id join public.profiles s on s.id = b.supervisor_id left join public.profiles a on a.id = b.approved_by cross join (select app.has_perm('costs.view') as ok) x
  where b.business_id = (select app.biz()) and (select app.any_perm('production.view','production.manage','production.approve'));

create view public.v_batch_inputs with (security_barrier) as
  select n.id, n.batch_id, n.item_id, i.name as item, i.item_type, u.code as unit, n.output_id, n.planned_qty, n.issued_qty, case when (select app.has_perm('costs.view')) then n.total_cost end as total_cost,
    (select coalesce(sum(quantity),0) from public.inventory_balances where item_id = n.item_id and warehouse_id = b.warehouse_id) as in_store
  from public.production_inputs n join public.production_batches b on b.id = n.batch_id join public.items i on i.id = n.item_id join public.units u on u.id = i.unit_id
  where n.business_id = (select app.biz()) and (select app.any_perm('production.view','production.manage','production.approve'));

create view public.v_batch_outputs with (security_barrier) as
  select o.id, o.batch_id, o.item_id, i.name as item, u.code as unit, i.shelf_life_days, o.expected_qty, o.actual_qty, o.cost_share_pct, o.expiry_date, case when (select app.has_perm('costs.view')) then o.total_cost end as total_cost, case when (select app.has_perm('costs.view')) then o.unit_cost end as unit_cost
  from public.production_outputs o join public.items i on i.id = o.item_id join public.units u on u.id = i.unit_id
  where o.business_id = (select app.biz()) and (select app.any_perm('production.view','production.manage','production.approve'));

create view public.v_orders with (security_barrier) as
  select o.id, o.order_no, o.customer_id, c.full_name as customer, c.phone as customer_phone, o.channel, o.order_date, o.warehouse_id, w.name as warehouse, o.status, o.delivery_name, o.delivery_phone, o.delivery_address, o.delivery_state, o.delivery_country, o.delivery_note, o.expected_delivery, o.notes, o.cancel_reason, o.delivered_at, o.display_currency, o.display_rate, p.full_name as created_by_name, o.created_at,
    i.id as invoice_id, i.invoice_no,
    case when x.ok then o.subtotal end as subtotal, case when x.ok then o.line_discount end as line_discount, case when x.ok then o.order_discount end as order_discount, case when x.ok then o.delivery_charge end as delivery_charge, case when x.ok then o.adjusted_amount end as adjusted_amount, case when x.ok then o.total_amount end as total_amount,
    case when x.ok then coalesce(i.amount_paid,0) + coalesce(d.held,0) end as amount_paid,
    case when x.ok then case when o.status = 'cancelled' then 'none' when o.total_amount - o.adjusted_amount <= coalesce(i.amount_paid,0) + coalesce(d.held,0) then 'paid' when coalesce(i.amount_paid,0) + coalesce(d.held,0) > 0 then 'part_paid' else 'unpaid' end end as payment_status
  from public.sales_orders o join public.customers c on c.id = o.customer_id join public.warehouses w on w.id = o.warehouse_id left join public.profiles p on p.id = o.created_by left join public.invoices i on i.order_id = o.id and i.status <> 'cancelled'
  left join (select order_id, sum(unallocated_amount) held from public.customer_payments where voided_at is null and order_id is not null group by 1) d on d.order_id = o.id cross join (select app.has_perm('sales.view') as ok) x
  where o.business_id = (select app.biz()) and (x.ok or ((select app.has_perm('sales.dispatch')) and o.status not in ('new','cancelled')));

create view public.v_order_items with (security_barrier) as
  select s.id, s.order_id, s.item_id, i.name as item, i.sku, u.code as unit, s.quantity, s.reserved_qty, s.fulfilled_qty, s.returned_qty, s.cancelled_qty, s.quantity - s.fulfilled_qty - s.cancelled_qty as remaining,
    (select coalesce(sum(quantity),0) from public.inventory_balances where item_id = s.item_id and warehouse_id = o.warehouse_id) as in_store,
    case when x.ok then s.unit_price end as unit_price, case when x.ok then s.gross end as gross, case when x.ok then s.discount end as discount, case when x.ok then s.net end as net
  from public.sales_order_items s join public.sales_orders o on o.id = s.order_id join public.items i on i.id = s.item_id join public.units u on u.id = i.unit_id cross join (select app.has_perm('sales.view') as ok) x
  where s.business_id = (select app.biz()) and (x.ok or ((select app.has_perm('sales.dispatch')) and o.status not in ('new','cancelled')));

create view public.v_deliveries with (security_barrier) as
  select d.id, d.delivery_no, d.order_id, d.dispatch_date, d.driver, d.vehicle, d.tracking_no, d.note, p.full_name as dispatched_by, d.created_at, case when (select app.has_perm('costs.view')) then d.cogs end as cogs, case when (select app.has_perm('sales.view')) then d.revenue end as revenue,
    (select jsonb_agg(jsonb_build_object('item',i.name,'quantity',di.quantity,'unit',u.code,'lot',l.lot_number,'returned',di.returned_qty)) from public.sales_delivery_items di join public.items i on i.id = di.item_id join public.units u on u.id = i.unit_id left join public.inventory_lots l on l.id = di.lot_id where di.delivery_id = d.id) as items
  from public.sales_deliveries d left join public.profiles p on p.id = d.created_by where d.business_id = (select app.biz()) and (select app.any_perm('sales.view','sales.dispatch'));

create view public.v_invoices with (security_barrier) as
  select i.id, i.invoice_no, i.order_id, o.order_no, i.customer_id, c.full_name as customer, c.phone as customer_phone, c.whatsapp, c.email as customer_email, c.address as customer_address, c.state as customer_state, c.country as customer_country, i.invoice_date, i.due_date, i.subtotal, i.discount, i.delivery_charge, i.adjustment, i.total_amount, i.credited_amount, i.amount_paid,
    case when i.status in ('cancelled') then 0 else i.total_amount - i.credited_amount - i.amount_paid end as balance, i.display_currency, i.display_rate, i.notes, i.cancel_reason, i.created_at,
    case when i.status in ('sent','partially_paid') and i.due_date < (select app.today(app.biz())) then 'overdue' else i.status end as status,
    (select coalesce(sum(unallocated_amount),0) from public.customer_payments cp where cp.customer_id = i.customer_id and cp.voided_at is null) as customer_credit
  from public.invoices i join public.customers c on c.id = i.customer_id join public.sales_orders o on o.id = i.order_id where i.business_id = (select app.biz()) and (select app.any_perm('invoices.view','invoices.manage'));

create view public.v_quotations with (security_barrier) as
  select q.id, q.quotation_no, q.customer_id, c.full_name as customer, c.phone as customer_phone, c.whatsapp, c.email as customer_email, c.address as customer_address, c.state as customer_state, c.country as customer_country, q.channel, q.quote_date, q.valid_until, q.subtotal, q.line_discount, q.order_discount, q.line_discount + q.order_discount as discount, q.delivery_charge, q.total_amount, q.notes, q.display_currency, q.display_rate, q.order_id, q.created_at,
    case when q.status in ('draft','sent','accepted') and q.valid_until < (select app.today(app.biz())) then 'expired' else q.status end as status
  from public.quotations q join public.customers c on c.id = q.customer_id where q.business_id = (select app.biz()) and (select app.any_perm('invoices.view','invoices.manage'));

create view public.v_payments with (security_barrier) as
  select y.id, y.payment_no, y.customer_id, c.full_name as customer, y.order_id, y.amount, y.unallocated_amount, y.refunded_amount, a.name as account, y.payment_method, y.payment_date, y.reference, y.note, y.voided_at, y.void_reason, p.full_name as recorded_by, y.created_at,
    (select jsonb_agg(jsonb_build_object('invoice_id',pa.invoice_id,'invoice_no',i.invoice_no,'amount',pa.amount)) from public.payment_allocations pa join public.invoices i on i.id = pa.invoice_id where pa.payment_id = y.id and pa.amount > 0) as invoices
  from public.customer_payments y join public.customers c on c.id = y.customer_id join public.financial_accounts a on a.id = y.account_id left join public.profiles p on p.id = y.created_by where y.business_id = (select app.biz()) and (select app.any_perm('invoices.view','payments.receive','finance.view'));

create view public.v_customers with (security_barrier) as
  select c.id, c.customer_no, c.full_name, c.phone, c.whatsapp, c.email, c.address, c.state, c.country, c.category, c.notes, c.is_active, c.registered_on, c.created_at,
    case when x.ok then coalesce(o.n,0) end as order_count, case when x.ok then coalesce(o.total,0) end as total_purchases, case when x.ok then o.last_date end as last_purchase,
    case when x.ok then coalesce(y.paid,0) end as total_paid, case when x.ok then coalesce(y.credit,0) end as credit, case when x.ok then coalesce(i.owed,0) end as outstanding
  from public.customers c left join (select customer_id, count(*) n, sum(total_amount - adjusted_amount) total, max(order_date) last_date from public.sales_orders where status <> 'cancelled' group by 1) o on o.customer_id = c.id
  left join (select customer_id, sum(amount - refunded_amount) paid, sum(unallocated_amount) credit from public.customer_payments where voided_at is null group by 1) y on y.customer_id = c.id
  left join (select customer_id, sum(total_amount - credited_amount - amount_paid) owed from public.invoices where status in ('sent','partially_paid') group by 1) i on i.customer_id = c.id cross join (select app.any_perm('sales.view','invoices.view') as ok) x
  where c.business_id = (select app.biz()) and (select app.any_perm('customers.view','customers.manage','sales.manage'));

create view public.v_expenses with (security_barrier) as
  select e.id, e.expense_no, e.description, e.amount, e.category_id, c.name as category, e.treatment, e.expense_date, e.department_id, d.name as department, e.payee, e.payment_method, e.purchase_id, pu.purchase_no, e.asset_id, e.status, e.amount_paid, e.amount - e.amount_paid as balance,
    case when e.status <> 'approved' then 'none' when e.amount_paid = 0 then 'unpaid' when e.amount_paid < e.amount then 'part_paid' else 'paid' end as payment_status, e.submitted_by, s.full_name as submitted_by_name, a.full_name as approved_by_name, e.approved_at, e.created_at,
    (select count(*) from public.attachments t where t.entity_type='expense' and t.entity_id = e.id) as receipts
  from public.expenses e join public.expense_categories c on c.id = e.category_id left join public.departments d on d.id = e.department_id left join public.purchases pu on pu.id = e.purchase_id join public.profiles s on s.id = e.submitted_by left join public.profiles a on a.id = e.approved_by
  where e.business_id = (select app.biz()) and (e.submitted_by = (select auth.uid()) or (select app.any_perm('expenses.view','expenses.approve','expenses.pay')));

create view public.v_assets with (security_barrier) as
  select a.id, a.asset_no, a.name, a.category_id, c.name as category, a.purchase_date, a.supplier_id, s.name as supplier, a.purchase_id, a.serial_number, a.warehouse_id, w.name as warehouse, a.location, a.assigned_staff_id, st.full_name as assigned_to, a.condition, a.status, a.warranty_expiry, a.warranty_details, a.maintenance_interval_days, a.next_maintenance, a.useful_life_months, a.notes, a.disposed_on, a.replaced_by, a.created_at,
    case when x.ok then a.purchase_price end as purchase_price, case when x.ok then a.salvage_value end as salvage_value, case when x.ok then a.accumulated_depreciation end as accumulated_depreciation, case when x.ok then case when a.status='disposed' then 0 else a.purchase_price - a.accumulated_depreciation end end as book_value, case when x.ok then a.disposal_proceeds end as disposal_proceeds
  from public.assets a left join public.asset_categories c on c.id = a.category_id left join public.suppliers s on s.id = a.supplier_id left join public.warehouses w on w.id = a.warehouse_id left join public.staff st on st.id = a.assigned_staff_id cross join (select app.any_perm('assets.manage','costs.view','finance.view') as ok) x
  where a.business_id = (select app.biz()) and (select app.any_perm('assets.view','assets.manage'));

create view public.v_product_costs with (security_barrier) as
  select i.id, i.name, i.sku, u.code as unit, i.price_review_needed, k.cost_date, k.batch_id, k.quantity, case when x.ok then k.raw_materials end as raw_materials, case when x.ok then k.labour end as labour, case when x.ok then k.fuel_electricity end as fuel_electricity, case when x.ok then k.transportation end as transportation, case when x.ok then k.other end as other, case when x.ok then k.packaging end as packaging, case when x.ok then k.total end as total,
    case when x.ok then k.unit_production_cost end as unit_production_cost, case when x.ok then k.unit_packaging_cost end as unit_packaging_cost, case when x.ok then k.unit_cost end as unit_cost, case when x.ok then prev.unit_cost end as previous_unit_cost,
    (select jsonb_object_agg(pl.key, pp.price) from public.product_prices pp join public.price_lists pl on pl.id = pp.price_list_id where pp.item_id = i.id and pp.effective_to is null) as prices
  from public.items i join public.units u on u.id = i.unit_id left join lateral (select * from public.product_cost_records r where r.item_id = i.id and not r.is_void order by r.created_at desc limit 1) k on true
  left join lateral (select unit_cost from public.product_cost_records r where r.item_id = i.id and not r.is_void order by r.created_at desc offset 1 limit 1) prev on true cross join (select app.has_perm('costs.view') as ok) x
  where i.business_id = (select app.biz()) and i.item_type = 'finished_good' and i.is_active and (select app.any_perm('costs.view','pricing.view','pricing.manage','sales.manage','invoices.manage'));

create view public.v_accounts with (security_barrier) as
  select a.id, a.code, a.name, a.account_type, a.report_section, a.is_cash, a.is_active, a.bank_name, a.account_number, coalesce(e.net,0) * case when a.account_type in ('asset','expense') then 1 else -1 end as balance
  from public.financial_accounts a left join (select account_id, sum(debit-credit) net from public.financial_entries group by 1) e on e.account_id = a.id where a.business_id = (select app.biz()) and (select app.any_perm('finance.view','finance.manage'));

-- Names only, for "paid from / paid into" pickers.
create view public.v_cash_accounts with (security_barrier) as
  select id, name, code from public.financial_accounts where is_cash and is_active and business_id = (select app.biz()) and (select app.any_perm('finance.view','finance.manage','payments.receive','purchases.pay','expenses.pay','assets.manage'));

create view public.v_ledger with (security_barrier) as
  select t.id, t.txn_no, t.txn_date, t.txn_type, t.description, t.source_type, t.source_id, t.reversal_of, exists (select 1 from public.financial_transactions r where r.reversal_of = t.id) as is_reversed, p.full_name as staff, t.created_at,
    (select sum(debit) from public.financial_entries where transaction_id = t.id) as amount,
    (select jsonb_agg(jsonb_build_object('account',a.name,'debit',e.debit,'credit',e.credit) order by e.id) from public.financial_entries e join public.financial_accounts a on a.id = e.account_id where e.transaction_id = t.id) as entries
  from public.financial_transactions t left join public.profiles p on p.id = t.created_by where t.business_id = (select app.biz()) and (select app.any_perm('finance.view','finance.manage'));

create view public.v_staff with (security_barrier) as
  select s.id, s.staff_no, s.profile_id, s.full_name, s.phone, s.email, s.job_title, s.department_id, d.name as department, s.date_hired, s.is_active, p.role_id, r.name as role, r.is_owner, p.last_seen_at, s.created_at, case when (select app.has_perm('staff.manage')) then s.address end as address, case when (select app.has_perm('staff.manage')) then s.emergency_contact end as emergency_contact, case when (select app.has_perm('staff.manage')) then s.notes end as notes
  from public.staff s left join public.departments d on d.id = s.department_id left join public.profiles p on p.id = s.profile_id left join public.roles r on r.id = p.role_id where s.business_id = (select app.biz()) and (select app.any_perm('staff.view','staff.manage'));

-- Names only, for "assigned to / supervisor" pickers.
create view public.v_people with (security_barrier) as
  select s.id, s.profile_id, s.full_name, s.job_title from public.staff s where s.is_active and s.business_id = (select app.biz()) and (select app.any_perm('staff.view','production.manage','assets.manage'));

create view public.v_audit with (security_barrier) as
  select l.id, l.user_id, coalesce(p.full_name,'System') as staff, l.action, l.entity_type, l.entity_id, l.summary, l.details, l.created_at from public.audit_logs l left join public.profiles p on p.id = l.user_id where l.business_id = (select app.biz()) and (select app.has_perm('audit.view'));

create view public.v_approvals with (security_barrier) as
  select 'purchase' as kind, p.id, p.purchase_no as ref, s.name as title, p.total_amount as amount, c.full_name as staff, p.created_by as staff_id, p.created_at, '/purchases/' || p.id as link from public.purchases p join public.suppliers s on s.id = p.supplier_id left join public.profiles c on c.id = p.created_by where p.status='pending' and p.business_id = (select app.biz()) and (select app.has_perm('purchases.approve'))
  union all select 'production', b.id, b.batch_number, (select string_agg(i.name, ', ') from public.production_outputs o join public.items i on i.id=o.item_id where o.batch_id=b.id), null, c.full_name, b.supervisor_id, b.submitted_at, '/production/' || b.id from public.production_batches b left join public.profiles c on c.id = b.supervisor_id where b.status='submitted' and b.business_id = (select app.biz()) and (select app.has_perm('production.approve'))
  union all select 'expense', e.id, e.expense_no, e.description, e.amount, c.full_name, e.submitted_by, e.created_at, '/expenses/' || e.id from public.expenses e join public.profiles c on c.id = e.submitted_by where e.status='pending' and e.business_id = (select app.biz()) and (select app.has_perm('expenses.approve'))
  union all select 'adjustment', a.id, a.adjustment_no, initcap(a.kind) || ': ' || app.qty(a.quantity) || ' ' || u.code || ' ' || i.name || ' (' || a.reason || ')', null, c.full_name, a.requested_by, a.created_at, '/inventory/adjustments' from public.stock_adjustments a join public.items i on i.id = a.item_id join public.units u on u.id = i.unit_id join public.profiles c on c.id = a.requested_by where a.status='pending' and a.business_id = (select app.biz()) and (select app.has_perm('inventory.approve'))
  union all select 'count', k.id, k.count_no, 'Stock count at ' || w.name, null, c.full_name, k.created_by, k.created_at, '/inventory/counts/' || k.id from public.stock_counts k join public.warehouses w on w.id = k.warehouse_id left join public.profiles c on c.id = k.created_by where k.status='submitted' and k.business_id = (select app.biz()) and (select app.has_perm('inventory.approve'));

-- ---------- Row Level Security: on for every table, reads by permission ----------
do $$
declare t record; v text;
begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t.tablename);
    execute format('revoke all on public.%I from anon, authenticated', t.tablename);
    execute format('grant select on public.%I to authenticated', t.tablename);
  end loop;
  -- business-scoped tables: table -> permissions that may read it ('*' = any active member)
  for t in select * from (values
    ('departments','*'),('warehouses','*'),('units','*'),('item_categories','*'),('item_unit_conversions','*'),('expense_categories','*'),('asset_categories','*'),('price_lists','*'),('roles','*'),('document_sequences','settings.manage'),
    ('items','inventory.view,purchases.create,production.view,pricing.view,sales.view'),('recipes','production.view,inventory.view,costs.view'),
    ('suppliers','suppliers.manage,purchases.view'),('customers','customers.view,customers.manage'),
    ('inventory_lots','costs.view'),('inventory_balances','costs.view'),('inventory_movements','costs.view'),('stock_adjustments','inventory.approve'),('stock_transfers','inventory.view'),('stock_counts','inventory.view,inventory.adjust'),
    ('purchases','purchases.view'),('purchase_items','purchases.view'),('goods_receipts','purchases.view'),('purchase_payments','purchases.view,purchases.pay'),
    ('production_batches','costs.view'),('production_inputs','costs.view'),('production_outputs','costs.view'),('production_expenses','production.manage,production.approve,costs.view'),('product_cost_records','costs.view'),('product_prices','pricing.view,pricing.manage'),
    ('sales_orders','sales.view'),('sales_order_items','sales.view'),('sales_deliveries','costs.view'),('invoices','invoices.view'),('credit_notes','sales.view,invoices.view'),('quotations','invoices.view'),('customer_payments','invoices.view,finance.view'),('customer_refunds','finance.view'),
    ('asset_events','assets.view,assets.manage'),('assets','assets.manage'),('asset_maintenance','assets.view,assets.manage'),('asset_depreciation','assets.manage,finance.view'),
    ('expense_payments','expenses.pay,expenses.view,expenses.approve'),('financial_accounts','finance.view,settings.manage'),('financial_transactions','finance.view'),('financial_entries','finance.view'),('reporting_periods','reports.financial,finance.view'),
    ('staff','staff.manage'),('audit_logs','audit.view')
  ) x(tbl, perms) loop
    v := case when t.perms = '*' then 'true' else '(select app.any_perm(''' || replace(t.perms, ',', ''',''') || '''))' end;
    execute format('create policy read_by_permission on public.%I for select to authenticated using (business_id = (select app.biz()) and %s)', t.tbl, v);
  end loop;
end $$;

create policy read_own_business on public.businesses for select to authenticated using (id = (select app.biz()));
create policy read_catalogue on public.permissions for select to authenticated using ((select app.biz()) is not null);
create policy read_role_permissions on public.role_permissions for select to authenticated using ((select app.has_perm('staff.view')) and exists (select 1 from public.roles r where r.id = role_id and r.business_id = (select app.biz())));
create policy read_overrides on public.user_permission_overrides for select to authenticated using ((select app.has_perm('staff.view')) and exists (select 1 from public.profiles p where p.id = user_id and p.business_id = (select app.biz())));
create policy read_profiles on public.profiles for select to authenticated using (id = (select auth.uid()) or (business_id = (select app.biz()) and (select app.has_perm('staff.view'))));
create policy read_own_notifications on public.notifications for select to authenticated using (user_id = (select auth.uid()));
create policy read_own_prefs on public.notification_preferences for select to authenticated using (user_id = (select auth.uid()));
create policy read_recipe_items on public.recipe_items for select to authenticated using (exists (select 1 from public.recipes r where r.id = recipe_id));
create policy read_count_items on public.stock_count_items for select to authenticated using (exists (select 1 from public.stock_counts c where c.id = count_id));
create policy read_receipt_items on public.goods_receipt_items for select to authenticated using (exists (select 1 from public.goods_receipts g where g.id = receipt_id));
create policy read_quotation_items on public.quotation_items for select to authenticated using (exists (select 1 from public.quotations q where q.id = quotation_id));
create policy read_invoice_items on public.invoice_items for select to authenticated using (exists (select 1 from public.invoices i where i.id = invoice_id));
create policy read_allocations on public.payment_allocations for select to authenticated using (exists (select 1 from public.invoices i where i.id = invoice_id));
create policy read_delivery_items on public.sales_delivery_items for select to authenticated using (exists (select 1 from public.sales_deliveries d where d.id = delivery_id));
create policy read_expenses on public.expenses for select to authenticated using (business_id = (select app.biz()) and (submitted_by = (select auth.uid()) or (select app.any_perm('expenses.view','expenses.approve','expenses.pay'))));
create policy read_expense_approvals on public.expense_approvals for select to authenticated using (exists (select 1 from public.expenses e where e.id = expense_id));

-- A file is readable by whoever uploaded it or may see the record it belongs to.
create or replace function app.can_read_file(p_type text, p_uploader uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_uploader = auth.uid() or case p_type when 'expense' then app.any_perm('expenses.view','expenses.approve','expenses.pay') when 'purchase' then app.any_perm('purchases.view','purchases.pay')
    when 'customer_payment' then app.any_perm('invoices.view','finance.view') when 'asset' then app.any_perm('assets.view','assets.manage') when 'production_batch' then app.any_perm('production.view') when 'adjustment' then app.any_perm('inventory.view','inventory.approve') else false end
$$;
create policy read_attachments on public.attachments for select to authenticated using (business_id = (select app.biz()) and app.can_read_file(entity_type, uploaded_by));
-- idempotency_keys intentionally has no policy: nobody reads it through the API.

-- ---------- Function grants: nothing is callable unless listed ----------
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public','app') and p.prokind = 'f'
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' and f.proname not in ('bootstrap_business','run_daily_jobs') then execute format('grant execute on function %s to authenticated', f.sig); end if;
    if f.nspname = 'public' then execute format('grant execute on function %s to service_role', f.sig); end if;
  end loop;
end $$;
grant usage on schema app to authenticated, service_role;
-- helpers that RLS policies and views evaluate as the caller
grant execute on function app.biz(), app.has_perm(text), app.any_perm(text[]), app.today(uuid), app.can_read_file(text, uuid), app.qty(numeric) to authenticated;
grant execute on function public.setup_needed() to anon;

do $$ declare v record; begin
  for v in select viewname from pg_views where schemaname='public' and viewname like 'v\_%' loop
    execute format('revoke all on public.%I from anon, authenticated', v.viewname); execute format('grant select on public.%I to authenticated', v.viewname); end loop; end $$;
grant select, insert, update, delete on all tables in schema public to service_role;
grant usage on all sequences in schema public to service_role;

-- ---------- Storage: private bucket, path = <business>/<uploader>/<file> ----------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('documents','documents',false,10485760,array['image/jpeg','image/png','image/webp','image/heic','application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

create policy documents_upload on storage.objects for insert to authenticated with check (
  bucket_id = 'documents' and (storage.foldername(name))[1] = (select app.biz())::text and (storage.foldername(name))[2] = (select auth.uid())::text);
create policy documents_read on storage.objects for select to authenticated using (
  bucket_id = 'documents' and (storage.foldername(name))[1] = (select app.biz())::text and (
    exists (select 1 from public.attachments a where a.path = name)      -- attachments RLS applies here
    or exists (select 1 from public.businesses b where b.logo_path = name)
    or (storage.foldername(name))[2] = (select auth.uid())::text));
-- No update or delete policy: receipts are part of the audit trail.

-- ---------- Keep "last seen" for the staff list ----------
create or replace function public.touch_seen() returns void language sql security definer set search_path = '' as $$
  update public.profiles set last_seen_at = now() where id = auth.uid() and (last_seen_at is null or last_seen_at < now() - interval '10 minutes') $$;
revoke all on function public.touch_seen() from public, anon; grant execute on function public.touch_seen() to authenticated;
