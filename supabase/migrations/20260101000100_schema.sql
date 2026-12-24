-- =====================================================================
-- OLOYIN FOODS :: 1. Schema
-- Two append-only ledgers are the source of truth:
--   inventory_movements   -> every quantity/value change in stock
--   financial_entries     -> every naira, double-entry
-- Everything else (balances, statuses, totals) is derived from or posted
-- alongside those ledgers inside a single database transaction.
-- =====================================================================
create schema if not exists app;

-- Normalises Nigerian/international phone numbers for duplicate detection.
create or replace function app.norm_phone(t text) returns text
language sql immutable set search_path = '' as $$
  select case
    when d = '' then null
    when d like '00%' then substr(d, 3)
    when d like '0%' then '234' || substr(d, 2)
    else d end
  from (select regexp_replace(coalesce(t, ''), '\D', '', 'g') as d) x
$$;

-- ---------- Organisation ----------
create table public.businesses (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 2 and 120),
  rc_number text, tagline text, address text, city text, state text, country text not null default 'Nigeria',
  phone text, email text, website text, logo_path text,
  bank_name text, bank_account_name text, bank_account_number text, bank_extra text,
  currency text not null default 'NGN',
  timezone text not null default 'Africa/Lagos',
  invoice_terms_days int not null default 14 check (invoice_terms_days between 0 and 365),
  invoice_notes text,
  require_purchase_approval boolean not null default true,
  purchase_approval_threshold numeric(18,2) not null default 0 check (purchase_approval_threshold >= 0),
  require_production_approval boolean not null default true,
  require_adjustment_approval boolean not null default true,
  wastage_threshold_pct numeric(6,2) not null default 30 check (wastage_threshold_pct between 0 and 100),
  cost_increase_threshold_pct numeric(6,2) not null default 5 check (cost_increase_threshold_pct >= 0),
  discrepancy_threshold_pct numeric(6,2) not null default 5 check (discrepancy_threshold_pct >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.departments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  name text not null, is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (business_id, name)
);

create table public.permissions (
  code text primary key, module text not null, label text not null, sort int not null default 0
);

create table public.roles (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  key text not null, name text not null, description text,
  is_owner boolean not null default false,
  sort int not null default 0,
  created_at timestamptz not null default now(),
  unique (business_id, key)
);

create table public.role_permissions (
  role_id uuid not null references public.roles(id) on delete cascade,
  permission_code text not null references public.permissions(code) on delete cascade,
  primary key (role_id, permission_code)
);

-- One row per login. id = auth.users.id
create table public.profiles (
  id uuid primary key references auth.users(id) on delete restrict,
  business_id uuid not null references public.businesses(id),
  role_id uuid not null references public.roles(id),
  full_name text not null, email text not null, phone text,
  is_active boolean not null default true,
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index profiles_business_idx on public.profiles(business_id);

-- Per-person access exceptions on top of the role.
create table public.user_permission_overrides (
  user_id uuid not null references public.profiles(id) on delete cascade,
  permission_code text not null references public.permissions(code) on delete cascade,
  allowed boolean not null,
  primary key (user_id, permission_code)
);

-- Employment record; a staff member may or may not have a login.
create table public.staff (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  profile_id uuid unique references public.profiles(id),
  staff_no text not null, full_name text not null, phone text, email text,
  job_title text, department_id uuid references public.departments(id),
  date_hired date, address text, emergency_contact text, notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, staff_no)
);

create table public.document_sequences (
  business_id uuid not null references public.businesses(id),
  doc_type text not null, prefix text not null, next_number bigint not null default 1 check (next_number > 0),
  padding int not null default 5 check (padding between 1 and 10),
  primary key (business_id, doc_type)
);

create table public.warehouses (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  name text not null, code text, address text,
  is_default boolean not null default false, is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (business_id, name)
);
create unique index warehouses_one_default on public.warehouses(business_id) where is_default;

-- ---------- Items (raw materials, packaging, finished products, supplies) ----------
create table public.units (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  code text not null, name text not null,
  dimension text not null check (dimension in ('mass','volume','count','package')),
  factor numeric(18,8) check (factor > 0),       -- to kg / litre / each. null = item-specific
  is_active boolean not null default true,
  unique (business_id, code)
);

create table public.item_categories (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  item_type text not null check (item_type in ('raw_material','packaging','finished_good','supply')),
  name text not null, is_active boolean not null default true,
  unique (business_id, item_type, name)
);

create table public.items (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  item_type text not null check (item_type in ('raw_material','packaging','finished_good','supply')),
  sku text not null, name text not null check (length(trim(name)) > 1), description text,
  category_id uuid references public.item_categories(id),
  unit_id uuid not null references public.units(id),
  weight_kg numeric(18,6) check (weight_kg > 0),    -- net kg per stock unit when the unit is not a mass
  reorder_level numeric(18,4) not null default 0 check (reorder_level >= 0),
  shelf_life_days int check (shelf_life_days > 0),
  storage_location text,
  price_review_needed boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, sku)
);
create unique index items_name_uq on public.items(business_id, item_type, lower(name));

create table public.item_unit_conversions (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  item_id uuid not null references public.items(id),
  unit_id uuid not null references public.units(id),
  factor numeric(18,8) not null check (factor > 0),  -- 1 unit_id = factor stock units
  unique (item_id, unit_id)
);

-- Bill of materials: component quantity per ONE stock unit of product.
create table public.recipes (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  product_id uuid not null unique references public.items(id),
  notes text, updated_at timestamptz not null default now()
);
create table public.recipe_items (
  id uuid primary key default gen_random_uuid(),
  recipe_id uuid not null references public.recipes(id) on delete cascade,
  item_id uuid not null references public.items(id),
  quantity numeric(18,6) not null check (quantity > 0),
  unique (recipe_id, item_id)
);

-- ---------- Partners ----------
create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  name text not null check (length(trim(name)) > 1), contact_person text, phone text, email text, address text,
  items_supplied text, bank_details text, notes text,
  phone_norm text generated always as (app.norm_phone(phone)) stored,
  is_active boolean not null default true,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create unique index suppliers_name_uq on public.suppliers(business_id, lower(trim(name)));

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  customer_no text not null,
  full_name text not null check (length(trim(full_name)) > 1),
  phone text, whatsapp text, email text,
  address text, state text, country text not null default 'Nigeria',
  category text not null default 'retail' check (category in ('retail','wholesale','distributor','international','regular','new')),
  notes text,
  phone_norm text generated always as (app.norm_phone(phone)) stored,
  is_active boolean not null default true,
  registered_on date not null default current_date,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (business_id, customer_no)
);
create unique index customers_phone_uq on public.customers(business_id, phone_norm) where phone_norm is not null;
create unique index customers_email_uq on public.customers(business_id, lower(email)) where email is not null and email <> '';

-- ---------- Finance ledger ----------
create table public.financial_accounts (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  code text not null, name text not null,
  account_type text not null check (account_type in ('asset','liability','equity','income','expense')),
  report_section text not null check (report_section in
    ('cash','receivable','inventory','fixed_asset','payable','equity','revenue','contra_revenue','cogs','opex','depreciation','other')),
  is_cash boolean not null default false,
  is_system boolean not null default false,
  bank_name text, account_number text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (business_id, code)
);
create unique index financial_accounts_name_uq on public.financial_accounts(business_id, lower(name));

create table public.reporting_periods (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  period_start date not null check (extract(day from period_start) = 1),
  status text not null default 'open' check (status in ('open','closed')),
  snapshot jsonb, generated_at timestamptz,
  closed_by uuid references public.profiles(id), closed_at timestamptz,
  unique (business_id, period_start)
);

create table public.financial_transactions (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  txn_no bigint generated always as identity,
  txn_date date not null,
  txn_type text not null,
  cash_category text,                      -- how cash legs appear in the cash flow report
  description text not null,
  source_type text, source_id uuid,
  dedupe_key text not null,
  reversal_of uuid unique references public.financial_transactions(id),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  unique (business_id, dedupe_key)
);
create index ft_date_idx on public.financial_transactions(business_id, txn_date);
create index ft_source_idx on public.financial_transactions(source_type, source_id);

create table public.financial_entries (
  id bigint generated always as identity primary key,
  business_id uuid not null references public.businesses(id),
  transaction_id uuid not null references public.financial_transactions(id),
  account_id uuid not null references public.financial_accounts(id),
  txn_date date not null,
  debit numeric(18,2) not null default 0 check (debit >= 0),
  credit numeric(18,2) not null default 0 check (credit >= 0),
  check ((debit = 0) <> (credit = 0))
);
create index fe_account_idx on public.financial_entries(account_id, txn_date);
create index fe_biz_date_idx on public.financial_entries(business_id, txn_date);
create index fe_txn_idx on public.financial_entries(transaction_id);

-- ---------- Production (declared before lots, which reference batches) ----------
create table public.production_batches (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  batch_number text not null,
  batch_type text not null default 'production' check (batch_type in ('production','packaging')),
  production_date date not null,
  warehouse_id uuid not null references public.warehouses(id),
  status text not null default 'draft' check (status in ('draft','in_progress','submitted','approved','cancelled','reversed')),
  allocation_method text not null default 'quantity' check (allocation_method in ('quantity','manual')),
  supervisor_id uuid not null references public.profiles(id),
  wastage_kg numeric(18,4) not null default 0 check (wastage_kg >= 0), wastage_reason text,
  notes text, review_note text,
  -- frozen on approval
  input_weight_kg numeric(18,4), output_weight_kg numeric(18,4),
  yield_pct numeric(9,2), loss_kg numeric(18,4),
  material_cost numeric(18,2), packaging_cost numeric(18,2), labour_cost numeric(18,2),
  overhead_cost numeric(18,2), total_cost numeric(18,2),
  submitted_at timestamptz, approved_by uuid references public.profiles(id), approved_at timestamptz,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (business_id, batch_number)
);
create index pb_date_idx on public.production_batches(business_id, production_date desc);

create table public.production_outputs (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  batch_id uuid not null references public.production_batches(id),
  item_id uuid not null references public.items(id),
  expected_qty numeric(18,4) not null default 0 check (expected_qty >= 0),
  actual_qty numeric(18,4) check (actual_qty >= 0),
  cost_share_pct numeric(9,4) check (cost_share_pct between 0 and 100),
  expiry_date date,
  total_cost numeric(18,2), unit_cost numeric(18,4),
  unique (batch_id, item_id)
);

create table public.production_inputs (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  batch_id uuid not null references public.production_batches(id),
  item_id uuid not null references public.items(id),
  output_id uuid references public.production_outputs(id),   -- set when the material belongs to one output only
  planned_qty numeric(18,4) not null default 0 check (planned_qty >= 0),
  issued_qty numeric(18,4) not null default 0 check (issued_qty >= 0),
  total_cost numeric(18,2) not null default 0,
  created_at timestamptz not null default now(),
  unique nulls not distinct (batch_id, item_id, output_id)
);

create table public.production_expenses (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  batch_id uuid not null references public.production_batches(id),
  cost_type text not null check (cost_type in ('labour','fuel','electricity','transportation','other')),
  description text, amount numeric(18,2) not null check (amount > 0),
  created_by uuid references public.profiles(id), created_at timestamptz not null default now()
);
create index pe_batch_idx on public.production_expenses(batch_id);

-- ---------- Inventory ledger ----------
create table public.inventory_lots (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  item_id uuid not null references public.items(id),
  lot_number text not null,
  batch_id uuid references public.production_batches(id),
  production_date date not null, expiry_date date,
  quantity_produced numeric(18,4) not null, unit_cost numeric(18,4) not null,
  created_at timestamptz not null default now(),
  unique (business_id, item_id, lot_number)
);

create table public.inventory_balances (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  item_id uuid not null references public.items(id),
  warehouse_id uuid not null references public.warehouses(id),
  lot_id uuid references public.inventory_lots(id),
  quantity numeric(18,4) not null default 0 check (quantity >= 0),
  value numeric(18,2) not null default 0 check (value >= 0),
  updated_at timestamptz not null default now(),
  unique nulls not distinct (item_id, warehouse_id, lot_id)
);
create index ib_biz_idx on public.inventory_balances(business_id);

create table public.inventory_movements (
  id bigint generated always as identity primary key,
  business_id uuid not null references public.businesses(id),
  item_id uuid not null references public.items(id),
  warehouse_id uuid not null references public.warehouses(id),
  lot_id uuid references public.inventory_lots(id),
  movement_type text not null check (movement_type in (
    'opening','purchase_receipt','receipt_reversal','production_issue','production_return','production_output',
    'production_reversal','sale_dispatch','sale_return','transfer_out','transfer_in',
    'adjustment_in','adjustment_out','damage','expiry','count_in','count_out')),
  quantity numeric(18,4) not null check (quantity <> 0),       -- signed
  value numeric(18,2) not null,                                -- signed, same sign as quantity
  balance_after numeric(18,4) not null,                        -- item + warehouse + lot
  movement_date date not null,
  source_type text not null, source_id uuid not null,
  reason text,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now()
);
create index im_item_idx on public.inventory_movements(item_id, movement_date);
create index im_biz_date_idx on public.inventory_movements(business_id, movement_date);
create index im_source_idx on public.inventory_movements(source_type, source_id);
create index im_lot_idx on public.inventory_movements(lot_id) where lot_id is not null;

create table public.stock_adjustments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  adjustment_no text not null,
  item_id uuid not null references public.items(id),
  warehouse_id uuid not null references public.warehouses(id),
  lot_id uuid references public.inventory_lots(id),
  kind text not null check (kind in ('opening','increase','decrease','damage','expired')),
  quantity numeric(18,4) not null check (quantity > 0),
  unit_cost numeric(18,4) check (unit_cost >= 0), expiry_date date,
  adjustment_date date not null, reason text not null,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  value numeric(18,2),
  requested_by uuid not null references public.profiles(id),
  decided_by uuid references public.profiles(id), decided_at timestamptz, decision_note text,
  created_at timestamptz not null default now(),
  unique (business_id, adjustment_no)
);

create table public.stock_transfers (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  transfer_no text not null,
  from_warehouse_id uuid not null references public.warehouses(id),
  to_warehouse_id uuid not null references public.warehouses(id),
  transfer_date date not null, note text,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  check (from_warehouse_id <> to_warehouse_id),
  unique (business_id, transfer_no)
);

create table public.stock_counts (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  count_no text not null, warehouse_id uuid not null references public.warehouses(id),
  item_type text, count_date date not null, note text,
  status text not null default 'counting' check (status in ('counting','submitted','approved','cancelled')),
  created_by uuid references public.profiles(id), approved_by uuid references public.profiles(id), approved_at timestamptz,
  created_at timestamptz not null default now(),
  unique (business_id, count_no)
);
create table public.stock_count_items (
  id uuid primary key default gen_random_uuid(),
  count_id uuid not null references public.stock_counts(id) on delete cascade,
  item_id uuid not null references public.items(id),
  lot_id uuid references public.inventory_lots(id),
  system_qty numeric(18,4) not null, counted_qty numeric(18,4) check (counted_qty >= 0),
  unique nulls not distinct (count_id, item_id, lot_id)
);

-- ---------- Procurement ----------
create table public.purchases (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  purchase_no text not null, supplier_id uuid not null references public.suppliers(id),
  purchase_date date not null, expected_date date, supplier_invoice_no text, notes text,
  status text not null default 'pending' check (status in
    ('pending','approved','partially_received','received','closed','rejected','cancelled')),
  subtotal numeric(18,2) not null, transport_cost numeric(18,2) not null default 0 check (transport_cost >= 0),
  additional_cost numeric(18,2) not null default 0 check (additional_cost >= 0),
  total_amount numeric(18,2) not null check (total_amount > 0),
  received_value numeric(18,2) not null default 0, amount_paid numeric(18,2) not null default 0,
  review_note text, approved_by uuid references public.profiles(id), approved_at timestamptz,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, purchase_no), check (amount_paid between 0 and total_amount)
);
create index purchases_date_idx on public.purchases(business_id, purchase_date desc);
create index purchases_supplier_idx on public.purchases(supplier_id);
create unique index purchases_supplier_invoice_uq on public.purchases(business_id, supplier_id, lower(supplier_invoice_no))
  where supplier_invoice_no is not null and supplier_invoice_no <> '' and status not in ('cancelled','rejected');

create table public.asset_categories (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  name text not null, useful_life_months int not null default 60 check (useful_life_months > 0),
  is_active boolean not null default true, unique (business_id, name)
);

create table public.purchase_items (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  purchase_id uuid not null references public.purchases(id),
  line_type text not null check (line_type in ('stock','asset','expense')),
  item_id uuid references public.items(id),
  asset_category_id uuid references public.asset_categories(id),
  description text not null,
  quantity numeric(18,4) not null check (quantity > 0),
  unit_id uuid references public.units(id),
  base_quantity numeric(18,4) not null check (base_quantity > 0),
  unit_price numeric(18,4) not null check (unit_price >= 0),
  line_total numeric(18,2) not null,
  landed_total numeric(18,2) not null,      -- line_total + share of transport and additional costs
  received_quantity numeric(18,4) not null default 0,
  check (received_quantity between 0 and quantity),
  check ((line_type = 'stock') = (item_id is not null))
);
create index pi_purchase_idx on public.purchase_items(purchase_id);
create index pi_item_idx on public.purchase_items(item_id);

create table public.goods_receipts (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  receipt_no text not null, purchase_id uuid not null references public.purchases(id),
  warehouse_id uuid not null references public.warehouses(id),
  receipt_date date not null, note text, value numeric(18,2) not null default 0,
  reversed_at timestamptz, reversed_by uuid references public.profiles(id),
  received_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  unique (business_id, receipt_no)
);
create table public.goods_receipt_items (
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null references public.goods_receipts(id),
  purchase_item_id uuid not null references public.purchase_items(id),
  quantity numeric(18,4) not null check (quantity > 0),
  base_quantity numeric(18,4) not null, value numeric(18,2) not null
);

create table public.purchase_payments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  payment_no text not null, purchase_id uuid not null references public.purchases(id),
  supplier_id uuid not null references public.suppliers(id),
  amount numeric(18,2) not null check (amount > 0),
  account_id uuid not null references public.financial_accounts(id),
  payment_method text not null, payment_date date not null, reference text,
  voided_at timestamptz, voided_by uuid references public.profiles(id), void_reason text,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  unique (business_id, payment_no)
);
create index pp_purchase_idx on public.purchase_payments(purchase_id);

-- ---------- Costing & pricing ----------
create table public.product_cost_records (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  item_id uuid not null references public.items(id),
  batch_id uuid not null references public.production_batches(id),
  lot_id uuid references public.inventory_lots(id),
  cost_date date not null, quantity numeric(18,4) not null check (quantity > 0),
  raw_materials numeric(18,2) not null, labour numeric(18,2) not null,
  fuel_electricity numeric(18,2) not null, transportation numeric(18,2) not null,
  other numeric(18,2) not null, packaging numeric(18,2) not null, total numeric(18,2) not null,
  unit_production_cost numeric(18,4) not null, unit_packaging_cost numeric(18,4) not null, unit_cost numeric(18,4) not null,
  is_void boolean not null default false,
  created_at timestamptz not null default now()
);
create index pcr_item_idx on public.product_cost_records(item_id, created_at desc);

create table public.price_lists (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  key text not null check (key in ('retail','wholesale','distributor','international')),
  name text not null, sort int not null default 0, unique (business_id, key)
);

-- Append-only: a new decision closes the previous one, never edits it.
create table public.product_prices (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  item_id uuid not null references public.items(id),
  price_list_id uuid not null references public.price_lists(id),
  price numeric(18,2) not null check (price > 0),
  method text not null check (method in ('markup','margin','manual')),
  method_pct numeric(9,4), suggested_price numeric(18,2),
  unit_cost numeric(18,4) not null default 0, components jsonb not null default '[]',
  note text, effective_from timestamptz not null default now(), effective_to timestamptz,
  created_by uuid references public.profiles(id)
);
create unique index product_prices_current_uq on public.product_prices(item_id, price_list_id) where effective_to is null;

-- ---------- Sales ----------
create table public.quotations (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  quotation_no text not null, customer_id uuid not null references public.customers(id),
  channel text not null check (channel in ('retail','wholesale','distributor','international')),
  quote_date date not null, valid_until date not null,
  subtotal numeric(18,2) not null, line_discount numeric(18,2) not null default 0,
  order_discount numeric(18,2) not null default 0, delivery_charge numeric(18,2) not null default 0,
  total_amount numeric(18,2) not null, notes text,
  display_currency text, display_rate numeric(18,6) check (display_rate > 0),
  status text not null default 'draft' check (status in ('draft','sent','accepted','rejected','converted')),
  order_id uuid,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  unique (business_id, quotation_no)
);
create table public.quotation_items (
  id uuid primary key default gen_random_uuid(),
  quotation_id uuid not null references public.quotations(id) on delete cascade,
  item_id uuid not null references public.items(id),
  quantity numeric(18,4) not null check (quantity > 0), unit_price numeric(18,2) not null check (unit_price >= 0),
  discount numeric(18,2) not null default 0, line_total numeric(18,2) not null
);

create table public.sales_orders (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  order_no text not null, customer_id uuid not null references public.customers(id),
  channel text not null check (channel in ('retail','wholesale','distributor','international')),
  order_date date not null, warehouse_id uuid not null references public.warehouses(id),
  status text not null default 'new' check (status in
    ('new','confirmed','processing','ready','partially_dispatched','dispatched','delivered','cancelled')),
  subtotal numeric(18,2) not null, line_discount numeric(18,2) not null default 0,
  order_discount numeric(18,2) not null default 0 check (order_discount >= 0),
  delivery_charge numeric(18,2) not null default 0 check (delivery_charge >= 0),
  total_amount numeric(18,2) not null check (total_amount >= 0),
  adjusted_amount numeric(18,2) not null default 0,         -- cancelled remainder + returns
  delivery_recognised boolean not null default false,
  delivery_name text, delivery_phone text, delivery_address text, delivery_state text, delivery_country text,
  delivery_note text, expected_delivery date,
  display_currency text, display_rate numeric(18,6) check (display_rate > 0),
  notes text, cancel_reason text, delivered_at timestamptz,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, order_no)
);
create index so_date_idx on public.sales_orders(business_id, order_date desc);
create index so_customer_idx on public.sales_orders(customer_id);
alter table public.quotations add foreign key (order_id) references public.sales_orders(id);

create table public.sales_order_items (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  order_id uuid not null references public.sales_orders(id),
  item_id uuid not null references public.items(id),
  quantity numeric(18,4) not null check (quantity > 0),
  unit_price numeric(18,2) not null check (unit_price >= 0),
  gross numeric(18,2) not null, discount numeric(18,2) not null default 0,
  order_discount_share numeric(18,2) not null default 0,
  net numeric(18,2) not null check (net >= 0),
  reserved_qty numeric(18,4) not null default 0 check (reserved_qty >= 0),
  fulfilled_qty numeric(18,4) not null default 0, returned_qty numeric(18,4) not null default 0,
  cancelled_qty numeric(18,4) not null default 0,
  check (fulfilled_qty + cancelled_qty <= quantity), check (returned_qty <= fulfilled_qty)
);
create index soi_order_idx on public.sales_order_items(order_id);
create index soi_reserved_idx on public.sales_order_items(item_id) where reserved_qty > 0;

create table public.sales_deliveries (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  delivery_no text not null, order_id uuid not null references public.sales_orders(id),
  dispatch_date date not null, driver text, vehicle text, tracking_no text, note text,
  cogs numeric(18,2) not null default 0, revenue numeric(18,2) not null default 0,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  unique (business_id, delivery_no)
);
create table public.sales_delivery_items (
  id uuid primary key default gen_random_uuid(),
  delivery_id uuid not null references public.sales_deliveries(id),
  order_item_id uuid not null references public.sales_order_items(id),
  item_id uuid not null references public.items(id), lot_id uuid references public.inventory_lots(id),
  quantity numeric(18,4) not null, cost numeric(18,2) not null,
  returned_qty numeric(18,4) not null default 0, returned_cost numeric(18,2) not null default 0,
  check (returned_qty <= quantity)
);
create index sdi_order_item_idx on public.sales_delivery_items(order_item_id);

create table public.invoices (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  invoice_no text not null, order_id uuid not null references public.sales_orders(id),
  customer_id uuid not null references public.customers(id),
  invoice_date date not null, due_date date not null,
  subtotal numeric(18,2) not null, discount numeric(18,2) not null default 0,
  delivery_charge numeric(18,2) not null default 0, adjustment numeric(18,2) not null default 0,
  total_amount numeric(18,2) not null check (total_amount >= 0),
  credited_amount numeric(18,2) not null default 0, amount_paid numeric(18,2) not null default 0,
  status text not null default 'draft' check (status in ('draft','sent','partially_paid','paid','cancelled')),
  display_currency text, display_rate numeric(18,6), notes text,
  issued_at timestamptz, cancelled_at timestamptz, cancel_reason text, overdue_notified_at timestamptz,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  unique (business_id, invoice_no), check (amount_paid + credited_amount <= total_amount)
);
create unique index invoices_one_live_per_order on public.invoices(order_id) where status <> 'cancelled';
create index invoices_customer_idx on public.invoices(customer_id);
create table public.invoice_items (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices(id),
  item_id uuid not null references public.items(id), description text not null, unit_code text not null,
  quantity numeric(18,4) not null, unit_price numeric(18,2) not null, discount numeric(18,2) not null default 0,
  line_total numeric(18,2) not null
);
create index ii_invoice_idx on public.invoice_items(invoice_id);

create table public.credit_notes (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  credit_no text not null, order_id uuid not null references public.sales_orders(id),
  invoice_id uuid references public.invoices(id), customer_id uuid not null references public.customers(id),
  kind text not null check (kind in ('return','short_close')),
  amount numeric(18,2) not null, credit_date date not null, reason text not null,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  unique (business_id, credit_no)
);

create table public.customer_payments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  payment_no text not null, customer_id uuid not null references public.customers(id),
  order_id uuid references public.sales_orders(id),
  amount numeric(18,2) not null check (amount > 0),
  unallocated_amount numeric(18,2) not null check (unallocated_amount >= 0),
  refunded_amount numeric(18,2) not null default 0,
  account_id uuid not null references public.financial_accounts(id),
  payment_method text not null, payment_date date not null, reference text, note text,
  voided_at timestamptz, voided_by uuid references public.profiles(id), void_reason text,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  unique (business_id, payment_no)
);
create index cp_customer_idx on public.customer_payments(customer_id);
create table public.payment_allocations (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references public.customer_payments(id),
  invoice_id uuid not null references public.invoices(id),
  amount numeric(18,2) not null check (amount >= 0),
  created_at timestamptz not null default now(), unique (payment_id, invoice_id)
);
create index pa_invoice_idx on public.payment_allocations(invoice_id);
create table public.customer_refunds (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  customer_id uuid not null references public.customers(id),
  amount numeric(18,2) not null check (amount > 0), account_id uuid not null references public.financial_accounts(id),
  refund_date date not null, reason text not null,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now()
);

-- ---------- Assets ----------
create table public.assets (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  asset_no text not null, name text not null, category_id uuid references public.asset_categories(id),
  purchase_price numeric(18,2) not null check (purchase_price >= 0), purchase_date date not null,
  supplier_id uuid references public.suppliers(id), purchase_id uuid references public.purchases(id),
  serial_number text, warehouse_id uuid references public.warehouses(id), location text,
  assigned_staff_id uuid references public.staff(id),
  condition text not null default 'good' check (condition in ('new','good','fair','poor','faulty')),
  status text not null default 'active' check (status in ('active','under_repair','broken_down','disposed')),
  warranty_expiry date, warranty_details text,
  maintenance_interval_days int check (maintenance_interval_days > 0), next_maintenance date,
  useful_life_months int not null default 60 check (useful_life_months > 0),
  salvage_value numeric(18,2) not null default 0 check (salvage_value >= 0),
  depreciation_start date not null, opening_depreciation numeric(18,2) not null default 0 check (opening_depreciation >= 0),
  accumulated_depreciation numeric(18,2) not null default 0,
  disposed_on date, disposal_proceeds numeric(18,2), replaced_by uuid references public.assets(id), notes text,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, asset_no), check (salvage_value <= purchase_price), check (accumulated_depreciation <= purchase_price)
);
create table public.asset_events (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  asset_id uuid not null references public.assets(id),
  event_type text not null, event_date date not null, description text not null,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now()
);
create index ae_asset_idx on public.asset_events(asset_id);
create table public.asset_depreciation (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  asset_id uuid not null references public.assets(id),
  period_start date not null, amount numeric(18,2) not null check (amount > 0),
  transaction_id uuid references public.financial_transactions(id),
  created_at timestamptz not null default now(), unique (asset_id, period_start)
);

-- ---------- Expenses ----------
create table public.expense_categories (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  name text not null,
  -- operating  -> P&L expense
  -- production -> already costed on batches; clears the production accrual
  -- purchase   -> must link to a purchase; settles that supplier
  treatment text not null default 'operating' check (treatment in ('operating','production','purchase')),
  account_id uuid references public.financial_accounts(id),
  is_active boolean not null default true, sort int not null default 0,
  unique (business_id, name), check (treatment <> 'operating' or account_id is not null)
);
create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  expense_no text not null, description text not null check (length(trim(description)) > 2),
  amount numeric(18,2) not null check (amount > 0),
  category_id uuid not null references public.expense_categories(id),
  treatment text not null check (treatment in ('operating','production','purchase')),
  expense_date date not null, department_id uuid references public.departments(id),
  payee text, payment_method text,
  purchase_id uuid references public.purchases(id), batch_id uuid references public.production_batches(id),
  asset_id uuid references public.assets(id),
  status text not null default 'pending' check (status in ('pending','clarification','approved','rejected','cancelled')),
  amount_paid numeric(18,2) not null default 0,
  submitted_by uuid not null references public.profiles(id),
  approved_by uuid references public.profiles(id), approved_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (business_id, expense_no), check (amount_paid between 0 and amount),
  check (treatment <> 'purchase' or purchase_id is not null)
);
create index expenses_date_idx on public.expenses(business_id, expense_date desc);
create table public.expense_approvals (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  expense_id uuid not null references public.expenses(id),
  action text not null check (action in ('submitted','approved','rejected','clarification','responded','cancelled')),
  note text, acted_by uuid references public.profiles(id), created_at timestamptz not null default now()
);
create index ea_expense_idx on public.expense_approvals(expense_id);
create table public.expense_payments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  expense_id uuid not null references public.expenses(id),
  amount numeric(18,2) not null check (amount > 0), account_id uuid not null references public.financial_accounts(id),
  purchase_payment_id uuid references public.purchase_payments(id),
  payment_method text not null, payment_date date not null, reference text,
  voided_at timestamptz, voided_by uuid references public.profiles(id), void_reason text,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now()
);

create table public.asset_maintenance (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  asset_id uuid not null references public.assets(id),
  kind text not null check (kind in ('scheduled','repair','breakdown')),
  status text not null default 'open' check (status in ('open','completed')),
  reported_on date not null, completed_on date, description text not null, vendor text,
  cost numeric(18,2) not null default 0, expense_id uuid references public.expenses(id),
  created_by uuid references public.profiles(id), created_at timestamptz not null default now()
);
create index am_asset_idx on public.asset_maintenance(asset_id);

-- ---------- Platform ----------
create table public.attachments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  entity_type text not null, entity_id uuid not null,
  path text not null unique, file_name text not null, mime_type text, size_bytes bigint,
  uploaded_by uuid references public.profiles(id), created_at timestamptz not null default now()
);
create index att_entity_idx on public.attachments(entity_type, entity_id);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  user_id uuid not null references public.profiles(id),
  type text not null, title text not null, body text, link text, dedupe_key text,
  read_at timestamptz, created_at timestamptz not null default now()
);
create index notif_user_idx on public.notifications(user_id, created_at desc);
create unique index notif_dedupe_unread on public.notifications(user_id, dedupe_key) where dedupe_key is not null and read_at is null;
create table public.notification_preferences (
  user_id uuid not null references public.profiles(id) on delete cascade,
  type text not null, enabled boolean not null default true, primary key (user_id, type)
);

create table public.audit_logs (
  id bigint generated always as identity primary key,
  business_id uuid not null references public.businesses(id),
  user_id uuid references public.profiles(id), action text not null,
  entity_type text not null, entity_id uuid, summary text not null, details jsonb,
  created_at timestamptz not null default now()
);
create index audit_biz_idx on public.audit_logs(business_id, created_at desc);
create index audit_entity_idx on public.audit_logs(entity_type, entity_id);

create table public.idempotency_keys (
  business_id uuid not null references public.businesses(id),
  user_id uuid not null, key uuid not null, operation text not null, result jsonb,
  created_at timestamptz not null default now(), primary key (user_id, key)
);
create index idem_created_idx on public.idempotency_keys(created_at);
