-- Oloyin Foods: the complete database in one file, for a NEW, EMPTY Supabase project.
-- Paste all of it into Supabase > SQL Editor and press Run, once.
-- It is all or nothing: if anything fails, nothing is changed.
-- Made from supabase/migrations. Later changes come as new migration files, not from here.
begin;

-- ===== 20260101000100_schema.sql =====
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

-- ===== 20260101000200_engine.sql =====
-- =====================================================================
-- 2. Engine: guards, idempotency, ledgers, numbering, notifications.
-- Functions in schema "app" are internal and are not exposed by the API.
-- Every public RPC has the same shape:  fn(p jsonb, p_key uuid) -> jsonb
-- =====================================================================

-- ---------- Identity & permission ----------
create or replace function app.biz() returns uuid
language sql stable security definer set search_path = '' as $$
  select business_id from public.profiles where id = (select auth.uid()) and is_active
$$;

create or replace function app.user_has(p_user uuid, p_perm text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case
      when not p.is_active then false
      when r.is_owner then true
      else coalesce(
        (select o.allowed from public.user_permission_overrides o where o.user_id = p.id and o.permission_code = p_perm),
        exists (select 1 from public.role_permissions rp where rp.role_id = p.role_id and rp.permission_code = p_perm))
      end
    from public.profiles p join public.roles r on r.id = p.role_id where p.id = p_user), false)
$$;

create or replace function app.has_perm(p_perm text) returns boolean
language sql stable security definer set search_path = '' as $$ select app.user_has((select auth.uid()), p_perm) $$;

create or replace function app.is_owner(p_user uuid default auth.uid()) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select r.is_owner and p.is_active from public.profiles p join public.roles r on r.id = p.role_id where p.id = p_user), false)
$$;

-- Returns the caller's business or raises. Any one of the listed permissions is enough.
create or replace function app.guard(variadic p_perms text[]) returns uuid
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare v uuid := app.biz(); x text;
begin
  if v is null then raise exception 'Your account is not active. Please contact the business owner.' using errcode = '42501'; end if;
  foreach x in array p_perms loop if app.has_perm(x) then return v; end if; end loop;
  raise exception 'You do not have permission to do this.' using errcode = '42501';
end $$;

-- ---------- Safe parsing ----------
create or replace function app.num(p jsonb, k text) returns numeric
language plpgsql immutable set search_path = '' as $$
declare v numeric;
begin
  if nullif(trim(p->>k), '') is null then return null; end if;
  begin v := (p->>k)::numeric; exception when others then raise exception '"%" must be a number.', replace(k, '_', ' '); end;
  if v = 'NaN'::numeric or abs(v) > 1e13 then raise exception '"%" is not a valid amount.', replace(k, '_', ' '); end if;
  return v;
end $$;

create or replace function app.txt(p jsonb, k text) returns text
language sql immutable set search_path = '' as $$ select nullif(trim(p->>k), '') $$;

create or replace function app.uid(p jsonb, k text) returns uuid
language sql immutable set search_path = '' as $$ select nullif(trim(p->>k), '')::uuid $$;

create or replace function app.need(p jsonb, k text, p_label text) returns text
language plpgsql immutable set search_path = '' as $$
begin
  if nullif(trim(p->>k), '') is null then raise exception '% is required.', p_label; end if;
  return trim(p->>k);
end $$;

create or replace function app.today(p_biz uuid) returns date
language sql stable security definer set search_path = '' as $$
  select (now() at time zone timezone)::date from public.businesses where id = p_biz
$$;

create or replace function app.check_date(p_biz uuid, p_date date) returns date
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
begin
  if p_date > app.today(p_biz) then raise exception 'The date cannot be in the future.'; end if;
  if exists (select 1 from reporting_periods where business_id = p_biz and period_start = date_trunc('month', p_date)::date and status = 'closed') then
    raise exception 'The books for % are closed. Use a later date or ask the owner to reopen the month.', to_char(p_date, 'FMMonth YYYY');
  end if;
  return p_date;
end $$;

create or replace function app.dt(p_biz uuid, p jsonb, k text) returns date
language sql stable security definer set search_path = '' as $$
  select app.check_date(p_biz, coalesce(nullif(p->>k, '')::date, app.today(p_biz)))
$$;

-- Verifies that a referenced row belongs to the same business.
create or replace function app.own(p_biz uuid, p_table text, p_id uuid, p_label text) returns uuid
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare ok boolean;
begin
  if p_id is null then raise exception '% is required.', p_label; end if;
  execute format('select exists (select 1 from public.%I where id = $1 and business_id = $2)', p_table) into ok using p_id, p_biz;
  if not ok then raise exception '% was not found.', p_label; end if;
  return p_id;
end $$;

-- ---------- Idempotency ----------
-- A key can only ever produce one result. A retry returns the first result.
create or replace function app.idem(p_biz uuid, p_key uuid, p_op text) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare r idempotency_keys;
begin
  if p_key is null then raise exception 'A request key is required.'; end if;
  insert into idempotency_keys(business_id, user_id, key, operation) values (p_biz, auth.uid(), p_key, p_op) on conflict do nothing;
  if found then return null; end if;
  select * into r from idempotency_keys where user_id = auth.uid() and key = p_key;
  if r.operation <> p_op then raise exception 'This request key was already used for another operation.'; end if;
  return coalesce(r.result, '{}'::jsonb) || '{"replayed":true}'::jsonb;
end $$;

create or replace function app.done(p_key uuid, p_result jsonb) returns jsonb
language sql security definer set search_path = '' as $$
  update public.idempotency_keys set result = p_result where user_id = auth.uid() and key = p_key returning result
$$;

-- ---------- Numbering ----------
create or replace function app.next_no(p_biz uuid, p_type text) returns text
language sql security definer set search_path = '' as $$
  update public.document_sequences set next_number = next_number + 1
  where business_id = p_biz and doc_type = p_type
  returning prefix || lpad((next_number - 1)::text, greatest(padding, length((next_number - 1)::text)), '0')
$$;

-- ---------- Audit ----------
create or replace function app.audit(p_biz uuid, p_action text, p_entity text, p_id uuid, p_summary text, p_details jsonb default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.audit_logs(business_id, user_id, action, entity_type, entity_id, summary, details)
  values (p_biz, auth.uid(), p_action, p_entity, p_id, p_summary, p_details)
$$;

-- ---------- Notifications ----------
create or replace function app.notify(p_biz uuid, p_perm text, p_type text, p_title text, p_body text, p_link text,
  p_dedupe text default null, p_only uuid default null) returns void
language sql security definer set search_path = '' as $$
  insert into public.notifications(business_id, user_id, type, title, body, link, dedupe_key)
  select p_biz, u.id, p_type, p_title, p_body, p_link, p_dedupe
  from public.profiles u
  where u.business_id = p_biz and u.is_active
    and (p_only is null or u.id = p_only) and (p_perm is null or app.user_has(u.id, p_perm))
    and (p_only is not null or u.id is distinct from auth.uid())
    and not exists (select 1 from public.notification_preferences np where np.user_id = u.id and np.type = p_type and not np.enabled)
  on conflict do nothing
$$;

create or replace function app.naira(n numeric) returns text
language sql immutable set search_path = '' as $$ select '₦' || to_char(n, 'FM999,999,999,999,990.00') $$;
create or replace function app.qty(n numeric) returns text
language sql immutable set search_path = '' as $$ select rtrim(rtrim(to_char(n, 'FM999,999,999,990.0000'), '0'), '.') $$;

-- ---------- Financial ledger ----------
create or replace function app.acc(p_biz uuid, p_code text) returns uuid
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare v uuid;
begin
  select id into v from financial_accounts where business_id = p_biz and code = p_code;
  if v is null then raise exception 'Ledger account % is missing.', p_code; end if;
  return v;
end $$;

create or replace function app.cash_acc(p_biz uuid, p_id uuid) returns uuid
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
begin
  if p_id is null then raise exception 'Choose the cash or bank account.'; end if;
  if not exists (select 1 from financial_accounts where id = p_id and business_id = p_biz and is_cash and is_active) then
    raise exception 'That cash or bank account is not available.'; end if;
  return p_id;
end $$;

-- Lines: [{"a": code | "id": account uuid, "d": debit, "c": credit}]. Negative amounts flip sides.
create or replace function app.post(p_biz uuid, p_date date, p_type text, p_desc text, p_src text, p_src_id uuid,
  p_lines jsonb, p_dedupe text, p_cash text default null, p_reversal_of uuid default null) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare v_id uuid; l jsonb; v_amt numeric; v_sum numeric := 0; v_any boolean := false; v_acc uuid;
begin
  perform app.check_date(p_biz, p_date);
  for l in select * from jsonb_array_elements(p_lines) loop
    v_amt := round(coalesce((l->>'d')::numeric, 0) - coalesce((l->>'c')::numeric, 0), 2);
    v_sum := v_sum + v_amt; if v_amt <> 0 then v_any := true; end if;
  end loop;
  if v_sum <> 0 then raise exception 'Ledger entry for % does not balance (difference %).', p_type, v_sum; end if;
  if not v_any then return null; end if;
  insert into financial_transactions(business_id, txn_date, txn_type, cash_category, description, source_type, source_id, dedupe_key, reversal_of, created_by)
  values (p_biz, p_date, p_type, p_cash, p_desc, p_src, p_src_id, p_dedupe, p_reversal_of, auth.uid()) returning id into v_id;
  for l in select * from jsonb_array_elements(p_lines) loop
    v_amt := round(coalesce((l->>'d')::numeric, 0) - coalesce((l->>'c')::numeric, 0), 2);
    continue when v_amt = 0;
    v_acc := coalesce((l->>'id')::uuid, app.acc(p_biz, l->>'a'));
    insert into financial_entries(business_id, transaction_id, account_id, txn_date, debit, credit)
    values (p_biz, v_id, v_acc, p_date, greatest(v_amt, 0), greatest(-v_amt, 0));
  end loop;
  return v_id;
end $$;

-- Mirrors a posted transaction. The original stays untouched.
create or replace function app.reverse_txn(p_txn uuid, p_reason text, p_date date default null) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare t financial_transactions; v_lines jsonb;
begin
  select * into t from financial_transactions where id = p_txn for update;
  if not found then return null; end if;
  if exists (select 1 from financial_transactions where reversal_of = p_txn) then raise exception 'This transaction was already reversed.'; end if;
  if t.reversal_of is not null then raise exception 'A reversal cannot itself be reversed.'; end if;
  select jsonb_agg(jsonb_build_object('id', account_id, 'd', credit, 'c', debit)) into v_lines from financial_entries where transaction_id = p_txn;
  return app.post(t.business_id, coalesce(p_date, app.today(t.business_id)), t.txn_type, 'Reversal: ' || t.description || ' (' || p_reason || ')',
    t.source_type, t.source_id, v_lines, 'rev:' || p_txn, t.cash_category, p_txn);
end $$;

create or replace function app.check_txn_balanced() returns trigger
language plpgsql set search_path = public, app, pg_temp as $$
begin
  if (select coalesce(sum(debit) - sum(credit), 0) from public.financial_entries where transaction_id = new.transaction_id) <> 0 then
    raise exception 'Ledger transaction % is not balanced.', new.transaction_id; end if;
  return null;
end $$;
create constraint trigger fe_balanced after insert on public.financial_entries
  deferrable initially deferred for each row execute function app.check_txn_balanced();

create or replace function app.immutable_row() returns trigger
language plpgsql set search_path = '' as $$
begin raise exception '% records are permanent. Post a reversal or adjustment instead.', tg_table_name; end $$;
create trigger fe_immutable before update or delete on public.financial_entries for each row execute function app.immutable_row();
create trigger ft_immutable before update or delete on public.financial_transactions for each row execute function app.immutable_row();
create trigger im_immutable before update or delete on public.inventory_movements for each row execute function app.immutable_row();
create trigger al_immutable before update or delete on public.audit_logs for each row execute function app.immutable_row();

-- ---------- Inventory ledger ----------
create or replace function app.inv_acc(p_type text) returns text
language sql immutable set search_path = '' as $$
  select case p_type when 'raw_material' then '1200' when 'packaging' then '1210' when 'finished_good' then '1220' else '1240' end
$$;

create or replace function app.convert_qty(p_item uuid, p_unit uuid, p_qty numeric) returns numeric
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare i record; u units; f numeric;
begin
  select it.unit_id, it.name, un.dimension, un.factor, un.code into i from items it join units un on un.id = it.unit_id where it.id = p_item;
  if p_unit is null or p_unit = i.unit_id then return round(p_qty, 4); end if;
  select factor into f from item_unit_conversions where item_id = p_item and unit_id = p_unit;
  if f is not null then return round(p_qty * f, 4); end if;
  select * into u from units where id = p_unit;
  if u.dimension = i.dimension and u.factor is not null and i.factor is not null then return round(p_qty * u.factor / i.factor, 4); end if;
  raise exception 'No conversion from % to % is set for %. Add it on the item page.', u.code, i.code, i.name;
end $$;

-- Net weight in kg, or null when it is not known.
create or replace function app.item_weight(p_item uuid, p_qty numeric) returns numeric
language sql stable security definer set search_path = '' as $$
  select case when u.dimension = 'mass' then p_qty * u.factor else p_qty * i.weight_kg end
  from public.items i join public.units u on u.id = i.unit_id where i.id = p_item
$$;

create or replace function app.reserved(p_item uuid, p_wh uuid default null) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(s.reserved_qty), 0) from public.sales_order_items s join public.sales_orders o on o.id = s.order_id
  where s.item_id = p_item and s.reserved_qty > 0 and (p_wh is null or o.warehouse_id = p_wh)
$$;

create or replace function app.lock_item(p_item uuid) returns void
language sql security definer set search_path = '' as $$ select pg_advisory_xact_lock(hashtextextended('item:' || p_item, 0)) $$;

create or replace function app.stock_in(p_biz uuid, p_item uuid, p_wh uuid, p_lot uuid, p_type text, p_qty numeric, p_value numeric,
  p_src text, p_src_id uuid, p_date date, p_reason text default null) returns bigint
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare v_after numeric; v_id bigint;
begin
  if p_qty is null or p_qty <= 0 then raise exception 'Quantity must be more than zero.'; end if;
  perform app.check_date(p_biz, p_date); perform app.lock_item(p_item);
  insert into inventory_balances(business_id, item_id, warehouse_id, lot_id, quantity, value)
  values (p_biz, p_item, p_wh, p_lot, p_qty, round(p_value, 2))
  on conflict (item_id, warehouse_id, lot_id) do update
    set quantity = inventory_balances.quantity + excluded.quantity, value = inventory_balances.value + excluded.value, updated_at = now()
  returning quantity into v_after;
  insert into inventory_movements(business_id, item_id, warehouse_id, lot_id, movement_type, quantity, value, balance_after, movement_date, source_type, source_id, reason, created_by)
  values (p_biz, p_item, p_wh, p_lot, p_type, p_qty, round(p_value, 2), v_after, p_date, p_src, p_src_id, p_reason, auth.uid()) returning id into v_id;
  return v_id;
end $$;

create or replace function app.low_stock_check(p_biz uuid, p_item uuid) returns void
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare i record; v numeric;
begin
  select it.name, it.reorder_level, it.item_type, u.code into i from items it join units u on u.id = it.unit_id where it.id = p_item;
  select coalesce(sum(quantity), 0) - app.reserved(p_item) into v from inventory_balances where item_id = p_item;
  if v <= 0 then
    perform app.notify(p_biz, 'inventory.view', 'low_inventory', i.name || ' is out of stock', 'Nothing is available to use or sell.', '/inventory/items/' || p_item, 'low:' || p_item);
  elsif i.reorder_level > 0 and v <= i.reorder_level then
    perform app.notify(p_biz, 'inventory.view', 'low_inventory', i.name || ' is running low',
      app.qty(v) || ' ' || i.code || ' available. Reorder level is ' || app.qty(i.reorder_level) || ' ' || i.code || '.', '/inventory/items/' || p_item, 'low:' || p_item);
  end if;
end $$;

-- Removes stock from ONE balance row at its carrying cost. Returns the value removed (positive).
create or replace function app.stock_out(p_biz uuid, p_item uuid, p_wh uuid, p_lot uuid, p_type text, p_qty numeric,
  p_src text, p_src_id uuid, p_date date, p_reason text default null, p_ignore_reserved boolean default false) returns numeric
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b inventory_balances; v_val numeric; v_free numeric; v_name text; v_unit text;
begin
  if p_qty is null or p_qty <= 0 then raise exception 'Quantity must be more than zero.'; end if;
  perform app.check_date(p_biz, p_date); perform app.lock_item(p_item);
  select i.name, u.code into v_name, v_unit from items i join units u on u.id = i.unit_id where i.id = p_item;
  select * into b from inventory_balances where item_id = p_item and warehouse_id = p_wh and lot_id is not distinct from p_lot for update;
  if not found or b.quantity < p_qty then
    raise exception 'Not enough % in stock. Needed % %, available % %.', v_name, app.qty(p_qty), v_unit, app.qty(coalesce(b.quantity, 0)), v_unit; end if;
  if not p_ignore_reserved then
    select sum(quantity) - app.reserved(p_item, p_wh) into v_free from inventory_balances where item_id = p_item and warehouse_id = p_wh;
    if v_free < p_qty then
      raise exception 'Only % % of % is free. The rest is reserved for customer orders.', app.qty(greatest(v_free, 0)), v_unit, v_name; end if;
  end if;
  v_val := case when b.quantity = p_qty then b.value else least(b.value, round(b.value * p_qty / b.quantity, 2)) end;
  update inventory_balances set quantity = quantity - p_qty, value = value - v_val, updated_at = now() where id = b.id;
  insert into inventory_movements(business_id, item_id, warehouse_id, lot_id, movement_type, quantity, value, balance_after, movement_date, source_type, source_id, reason, created_by)
  values (p_biz, p_item, p_wh, p_lot, p_type, -p_qty, -v_val, b.quantity - p_qty, p_date, p_src, p_src_id, p_reason, auth.uid());
  perform app.low_stock_check(p_biz, p_item);
  return v_val;
end $$;

-- Removes stock across lots: earliest expiry first, then oldest production.
create or replace function app.stock_issue(p_biz uuid, p_item uuid, p_wh uuid, p_type text, p_qty numeric,
  p_src text, p_src_id uuid, p_date date, p_reason text default null, p_ignore_reserved boolean default false)
returns table (lot_id uuid, quantity numeric, value numeric)
language plpgsql security definer set search_path = public, app, pg_temp as $$
#variable_conflict use_column
declare b record; v_left numeric := p_qty; v_take numeric; v_ok numeric; v_name text; v_unit text;
begin
  if p_qty is null or p_qty <= 0 then raise exception 'Quantity must be more than zero.'; end if;
  perform app.lock_item(p_item);
  select i.name, u.code into v_name, v_unit from items i join units u on u.id = i.unit_id where i.id = p_item;
  select coalesce(sum(ib.quantity), 0) into v_ok from inventory_balances ib left join inventory_lots l on l.id = ib.lot_id
    where ib.item_id = p_item and ib.warehouse_id = p_wh and (l.expiry_date is null or l.expiry_date >= app.today(p_biz));
  if v_ok < p_qty then
    raise exception 'Not enough % in stock. Needed % %, available % %.', v_name, app.qty(p_qty), v_unit, app.qty(v_ok), v_unit; end if;
  for b in select ib.lot_id as lid, ib.quantity as q from inventory_balances ib left join inventory_lots l on l.id = ib.lot_id
    where ib.item_id = p_item and ib.warehouse_id = p_wh and ib.quantity > 0 and (l.expiry_date is null or l.expiry_date >= app.today(p_biz))
    order by l.expiry_date nulls last, l.production_date, l.created_at, ib.id
  loop
    exit when v_left <= 0;
    v_take := least(b.q, v_left);
    lot_id := b.lid; quantity := v_take;
    value := app.stock_out(p_biz, p_item, p_wh, b.lid, p_type, v_take, p_src, p_src_id, p_date, p_reason, p_ignore_reserved);
    v_left := v_left - v_take;
    return next;
  end loop;
end $$;

-- ---------- Attachments passed inside a request ----------
create or replace function app.attach(p_biz uuid, p_entity text, p_id uuid, p jsonb) returns void
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare f jsonb;
begin
  if jsonb_typeof(p->'attachments') is distinct from 'array' then return; end if;
  for f in select * from jsonb_array_elements(p->'attachments') loop
    if split_part(f->>'path', '/', 1) <> p_biz::text or split_part(f->>'path', '/', 2) <> coalesce(auth.uid()::text, '') then
      raise exception 'The attached file could not be verified. Please upload it again.'; end if;
    insert into attachments(business_id, entity_type, entity_id, path, file_name, mime_type, size_bytes, uploaded_by)
    values (p_biz, p_entity, p_id, f->>'path', left(coalesce(f->>'name', 'file'), 200), f->>'mime', (f->>'size')::bigint, auth.uid());
  end loop;
end $$;

-- ---------- Guards on master data ----------
create or replace function app.items_guard() returns trigger
language plpgsql security definer set search_path = public, app, pg_temp as $$
begin
  if (new.unit_id <> old.unit_id or new.item_type <> old.item_type) and exists (select 1 from inventory_movements where item_id = old.id) then
    raise exception 'The stock unit and type of % cannot change after stock has been recorded.', old.name; end if;
  new.updated_at := now(); return new;
end $$;
create trigger items_guard before update on public.items for each row execute function app.items_guard();

-- ---------- Permission catalogue ----------
insert into public.permissions(code, module, label, sort) values
 ('dashboard.view','Dashboard','See the executive dashboard',10),
 ('purchases.view','Procurement','See purchases and prices',20),
 ('purchases.create','Procurement','Record purchases',21),
 ('purchases.approve','Procurement','Approve purchases',22),
 ('purchases.receive','Procurement','Receive deliveries into stock',23),
 ('purchases.pay','Procurement','Pay suppliers',24),
 ('suppliers.view','Procurement','See suppliers',25),
 ('suppliers.manage','Procurement','Add and edit suppliers',26),
 ('inventory.view','Inventory','See stock levels',30),
 ('inventory.manage','Inventory','Add and edit stock items',31),
 ('inventory.adjust','Inventory','Report damage, count and transfer stock',32),
 ('inventory.approve','Inventory','Approve stock adjustments and counts',33),
 ('production.view','Production','See production batches',40),
 ('production.manage','Production','Create batches and submit reports',41),
 ('production.approve','Production','Approve production reports',42),
 ('costs.view','Costing & pricing','See product costs and stock value',50),
 ('pricing.view','Costing & pricing','See selling prices',51),
 ('pricing.manage','Costing & pricing','Set selling prices',52),
 ('sales.view','Sales','See orders',60),
 ('sales.manage','Sales','Create and update orders',61),
 ('sales.dispatch','Sales','Dispatch and deliver orders',62),
 ('sales.discount','Sales','Give discounts and change prices on an order',63),
 ('invoices.view','Sales','See invoices and quotations',64),
 ('invoices.manage','Sales','Create invoices and quotations',65),
 ('payments.receive','Sales','Record customer payments',66),
 ('customers.view','Sales','See customers',67),
 ('customers.manage','Sales','Add and edit customers',68),
 ('expenses.submit','Expenses','Submit expenses',70),
 ('expenses.view','Expenses','See everyone''s expenses',71),
 ('expenses.approve','Expenses','Approve expenses',72),
 ('expenses.pay','Expenses','Record expense payments',73),
 ('assets.view','Assets','See equipment and assets',80),
 ('assets.manage','Assets','Manage equipment and assets',81),
 ('finance.view','Finance','See accounts and the ledger',90),
 ('finance.manage','Finance','Move money and close months',91),
 ('reports.operations','Reports','See operational reports',92),
 ('reports.financial','Reports','See financial reports',93),
 ('staff.view','Administration','See staff',100),
 ('staff.manage','Administration','Manage staff accounts',101),
 ('audit.view','Administration','See the activity log',102),
 ('settings.manage','Administration','Change business settings',103);

-- ---------- New business setup (service role only) ----------
create or replace function public.bootstrap_business(p_user uuid, p_name text, p_full_name text, p_only_if_empty boolean default true) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid; v_owner uuid; v_email text; rl record;
begin
  perform pg_advisory_xact_lock(hashtextextended('bootstrap', 0));
  if p_only_if_empty and exists (select 1 from businesses) then raise exception 'This system has already been set up.'; end if;
  select email into v_email from auth.users where id = p_user;
  if v_email is null then raise exception 'The owner account was not found.'; end if;
  insert into businesses(name, email) values (trim(p_name), v_email) returning id into b;

  insert into roles(business_id, key, name, description, is_owner, sort) values
   (b,'owner','Owner / Super Admin','Full access to everything',true,1),
   (b,'general_manager','General Manager','Runs the whole operation',false,2),
   (b,'factory_manager','Factory Manager','Runs production and stock',false,3),
   (b,'procurement_officer','Procurement Officer','Buys materials and equipment',false,4),
   (b,'storekeeper','Storekeeper','Receives, counts and issues stock',false,5),
   (b,'production_supervisor','Production Supervisor','Runs production batches',false,6),
   (b,'production_staff','Production Staff','Works on the factory floor',false,7),
   (b,'sales_officer','Sales Officer','Handles customers and orders',false,8),
   (b,'accountant','Accountant','Handles money and reports',false,9),
   (b,'logistics_officer','Logistics Officer','Dispatches and delivers orders',false,10);
  for rl in select * from (values
   ('general_manager', array['dashboard.view','purchases.view','purchases.create','purchases.approve','purchases.receive','suppliers.view','suppliers.manage','inventory.view','inventory.manage','inventory.adjust','inventory.approve','production.view','production.manage','production.approve','costs.view','pricing.view','pricing.manage','sales.view','sales.manage','sales.dispatch','sales.discount','invoices.view','invoices.manage','payments.receive','customers.view','customers.manage','expenses.submit','expenses.view','expenses.approve','assets.view','assets.manage','reports.operations','staff.view','audit.view']),
   ('factory_manager', array['purchases.receive','suppliers.view','inventory.view','inventory.manage','inventory.adjust','inventory.approve','production.view','production.manage','production.approve','costs.view','expenses.submit','assets.view','assets.manage','reports.operations']),
   ('procurement_officer', array['purchases.view','purchases.create','purchases.receive','suppliers.view','suppliers.manage','inventory.view','expenses.submit','assets.view']),
   ('storekeeper', array['purchases.receive','inventory.view','inventory.adjust','production.view','sales.dispatch','expenses.submit']),
   ('production_supervisor', array['production.view','production.manage','inventory.view','expenses.submit','assets.view']),
   ('production_staff', array['production.view','expenses.submit']),
   ('sales_officer', array['sales.view','sales.manage','invoices.view','invoices.manage','payments.receive','customers.view','customers.manage','pricing.view','expenses.submit']),
   ('accountant', array['dashboard.view','purchases.view','purchases.pay','suppliers.view','inventory.view','production.view','costs.view','pricing.view','sales.view','invoices.view','invoices.manage','payments.receive','customers.view','expenses.submit','expenses.view','expenses.pay','assets.view','assets.manage','finance.view','finance.manage','reports.operations','reports.financial']),
   ('logistics_officer', array['sales.dispatch','customers.view','expenses.submit'])
  ) as t(key, perms) loop
    insert into role_permissions(role_id, permission_code)
      select r.id, unnest(rl.perms) from roles r where r.business_id = b and r.key = rl.key;
  end loop;

  select id into v_owner from roles where business_id = b and is_owner;
  insert into profiles(id, business_id, role_id, full_name, email) values (p_user, b, v_owner, trim(p_full_name), v_email);

  insert into document_sequences(business_id, doc_type, prefix) values
   (b,'purchase','PO-'),(b,'receipt','GRN-'),(b,'supplier_payment','SPY-'),(b,'batch','BATCH-'),(b,'adjustment','ADJ-'),
   (b,'transfer','TRF-'),(b,'count','CNT-'),(b,'order','SO-'),(b,'delivery','DN-'),(b,'invoice','INV-'),(b,'quotation','QUO-'),
   (b,'credit','CN-'),(b,'customer_payment','RCT-'),(b,'expense','EXP-'),(b,'asset','AST-'),(b,'customer','CUS-'),(b,'staff','STF-');
  insert into staff(business_id, profile_id, staff_no, full_name, email, job_title, date_hired)
    values (b, p_user, app.next_no(b,'staff'), trim(p_full_name), v_email, 'Owner', current_date);

  insert into departments(business_id, name) values (b,'Procurement'),(b,'Production'),(b,'Warehouse'),(b,'Sales & Marketing'),(b,'Administration'),(b,'Logistics');
  insert into warehouses(business_id, name, code, is_default) values (b,'Main Store','MAIN',true);
  insert into units(business_id, code, name, dimension, factor) values
   (b,'kg','Kilogram','mass',1),(b,'g','Gram','mass',0.001),(b,'tonne','Tonne','mass',1000),
   (b,'L','Litre','volume',1),(b,'ml','Millilitre','volume',0.001),
   (b,'pcs','Piece','count',1),(b,'dozen','Dozen','count',12),
   (b,'pack','Pack','package',null),(b,'bag','Bag','package',null),(b,'carton','Carton','package',null),
   (b,'bottle','Bottle','package',null),(b,'roll','Roll','package',null),(b,'tuber','Tuber','package',null);
  insert into item_categories(business_id, item_type, name) values
   (b,'raw_material','Legumes'),(b,'raw_material','Tubers'),(b,'raw_material','Grains'),(b,'raw_material','Other produce'),
   (b,'packaging','Bags'),(b,'packaging','Labels'),(b,'packaging','Cartons'),(b,'packaging','Bottles'),(b,'packaging','Sealing materials'),
   (b,'finished_good','Flour'),(b,'finished_good','Ready to cook'),(b,'finished_good','Snacks'),(b,'supply','Consumables');
  insert into asset_categories(business_id, name, useful_life_months) values
   (b,'Processing machines',96),(b,'Power equipment',84),(b,'Cold storage',84),(b,'Weighing & sealing',60),(b,'Vehicles',60),(b,'Furniture & fittings',60);
  insert into price_lists(business_id, key, name, sort) values
   (b,'retail','Retail',1),(b,'wholesale','Wholesale',2),(b,'distributor','Distributor',3),(b,'international','International',4);

  insert into financial_accounts(business_id, code, name, account_type, report_section, is_cash, is_system) values
   (b,'1000','Cash on hand','asset','cash',true,false),(b,'1010','Bank account','asset','cash',true,false),(b,'1020','POS & mobile money','asset','cash',true,false),
   (b,'1100','Customer receivables','asset','receivable',false,true),
   (b,'1200','Raw material stock','asset','inventory',false,true),(b,'1210','Packaging stock','asset','inventory',false,true),
   (b,'1220','Finished goods stock','asset','inventory',false,true),(b,'1230','Production in progress','asset','inventory',false,true),
   (b,'1240','Supplies stock','asset','inventory',false,true),
   (b,'1500','Equipment & assets','asset','fixed_asset',false,true),(b,'1590','Accumulated depreciation','asset','fixed_asset',false,true),
   (b,'2000','Supplier payables','liability','payable',false,true),(b,'2100','Customer deposits & credit','liability','payable',false,true),
   (b,'2150','Invoiced, not yet delivered','liability','payable',false,true),
   (b,'2200','Production costs charged to batches','liability','payable',false,true),(b,'2300','Expenses payable','liability','payable',false,true),
   (b,'2400','Loans','liability','payable',false,true),
   (b,'3000','Owner''s capital','equity','equity',false,true),(b,'3100','Owner''s drawings','equity','equity',false,true),
   (b,'4000','Product sales','income','revenue',false,true),(b,'4010','Delivery income','income','revenue',false,true),
   (b,'4100','Sales discounts','income','contra_revenue',false,true),(b,'4200','Sales returns','income','contra_revenue',false,true),
   (b,'4900','Other income','income','other',false,true),(b,'4950','Gain or loss on asset disposal','income','other',false,true),
   (b,'5000','Cost of goods sold','expense','cogs',false,true),(b,'5100','Production cost variance','expense','cogs',false,true),
   (b,'5200','Stock losses & adjustments','expense','cogs',false,true),
   (b,'6000','Salaries','expense','opex',false,true),(b,'6100','Transportation','expense','opex',false,true),
   (b,'6200','Fuel','expense','opex',false,true),(b,'6210','Electricity','expense','opex',false,true),
   (b,'6300','Factory maintenance','expense','opex',false,true),(b,'6310','Repairs','expense','opex',false,true),
   (b,'6400','Marketing','expense','opex',false,true),(b,'6500','Administrative expenses','expense','opex',false,true),
   (b,'6900','Other operating expenses','expense','opex',false,true),(b,'6800','Depreciation','expense','depreciation',false,true);
  insert into expense_categories(business_id, name, treatment, account_id, sort)
    select b, v.n, v.t, (select id from financial_accounts where business_id = b and code = v.c), v.s from (values
     ('Raw materials','purchase',null,1),('Packaging','purchase',null,2),('Salaries','operating','6000',3),
     ('Factory wages & batch costs','production',null,4),('Transportation','operating','6100',5),('Fuel','operating','6200',6),
     ('Electricity','operating','6210',7),('Factory maintenance','operating','6300',8),('Marketing','operating','6400',9),
     ('Administrative expenses','operating','6500',10),('Repairs','operating','6310',11),('Other operating expenses','operating','6900',12)) v(n,t,c,s);
  perform app.audit(b,'create','business',b,'Business set up: ' || trim(p_name));
  return b;
end $$;

-- ===== 20260101000300_operations.sql =====
-- =====================================================================
-- 3. Operations: master data, procurement, inventory, production
-- =====================================================================

-- ---------- Master data (one audited path for all reference records) ----------
create or replace function app.master_rule(p_entity text, out perm text, out cols text[], out label text)
language sql immutable set search_path = '' as $$
  select v.perm, v.cols, v.label from (values
   ('suppliers','suppliers.manage',array['name','contact_person','phone','email','address','items_supplied','bank_details','notes','is_active'],'Supplier'),
   ('customers','customers.manage',array['full_name','phone','whatsapp','email','address','state','country','category','notes','is_active'],'Customer'),
   ('items','inventory.manage',array['item_type','sku','name','description','category_id','unit_id','weight_kg','reorder_level','shelf_life_days','storage_location','is_active'],'Item'),
   ('item_categories','inventory.manage',array['item_type','name','is_active'],'Item category'),
   ('item_unit_conversions','inventory.manage',array['item_id','unit_id','factor'],'Unit conversion'),
   ('units','settings.manage',array['code','name','dimension','factor','is_active'],'Unit'),
   ('warehouses','settings.manage',array['name','code','address','is_active'],'Warehouse'),
   ('departments','settings.manage',array['name','is_active'],'Department'),
   ('asset_categories','assets.manage',array['name','useful_life_months','is_active'],'Asset category'),
   ('expense_categories','settings.manage',array['name','treatment','account_id','is_active'],'Expense category')
  ) v(entity, perm, cols, label) where v.entity = p_entity
$$;

create or replace function public.master_save(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare r record; b uuid; v_prev jsonb; v_table text := p->>'entity'; v_id uuid := app.uid(p,'id'); d jsonb := coalesce(p->'data','{}');
  v_cols text; v_sets text; v_label text; k text; v_ref text; v_old jsonb;
begin
  select * into r from app.master_rule(v_table);
  if r.perm is null then raise exception 'Unknown record type.'; end if;
  b := app.guard(r.perm);
  v_prev := app.idem(b, p_key, 'master_save'); if v_prev is not null then return v_prev; end if;
  -- blank strings become null; unknown fields are dropped
  select jsonb_object_agg(e.key, case when e.value = '""'::jsonb then 'null'::jsonb else e.value end) into d
    from jsonb_each(d) e where e.key = any(r.cols);
  if d is null then raise exception 'Nothing to save.'; end if;
  -- references must belong to this business
  foreach k in array array['category_id','unit_id','item_id','account_id'] loop
    if d->>k is not null then
      v_ref := case k when 'category_id' then 'item_categories' when 'unit_id' then 'units' when 'item_id' then 'items' else 'financial_accounts' end;
      perform app.own(b, v_ref, (d->>k)::uuid, 'Linked record');
    end if;
  end loop;
  if v_table = 'items' and v_id is null and d->>'sku' is null then
    d := d || jsonb_build_object('sku', upper(left(regexp_replace(d->>'name','[^a-zA-Z0-9]','','g'),4)) || '-' || lpad((select count(*)+1 from items where business_id = b)::text,4,'0'));
  end if;
  -- How a category reaches the books is fixed when it is made, so past expenses keep their meaning
  if v_table = 'expense_categories' then
    d := d - 'treatment';
    if v_id is null then d := jsonb_build_object('account_id', app.acc(b,'6900')) || jsonb_strip_nulls(d) || jsonb_build_object('treatment','operating'); end if;
    if d->>'account_id' is not null and not exists (select 1 from financial_accounts where id = (d->>'account_id')::uuid and business_id = b and report_section = 'opex') then raise exception 'Choose an operating expense account.'; end if;
  end if;
  select string_agg(quote_ident(x), ','), string_agg(format('%1$I = s.%1$I', x), ',') into v_cols, v_sets from jsonb_object_keys(d) x;
  begin
    if v_id is null then
      if v_table = 'customers' then
        d := d || jsonb_build_object('customer_no', app.next_no(b,'customer'), 'created_by', auth.uid()); v_cols := v_cols || ',customer_no,created_by';
      elsif v_table = 'suppliers' then d := d || jsonb_build_object('created_by', auth.uid()); v_cols := v_cols || ',created_by'; end if;
      execute format('insert into public.%I (business_id, %s) select $1, %s from jsonb_populate_record(null::public.%I, $2) returning id', v_table, v_cols, v_cols, v_table) into v_id using b, d;
    else
      perform app.own(b, v_table, v_id, r.label);
      execute format('select to_jsonb(t) from public.%I t where id = $1', v_table) into v_old using v_id;
      execute format('update public.%I t set %s from jsonb_populate_record(null::public.%I, $1) s where t.id = $2', v_table, v_sets, v_table) using d, v_id;
    end if;
  exception
    when unique_violation then raise exception '% already exists. Check the name, phone number, email or code.', r.label;
    when not_null_violation then raise exception 'Please fill in all required fields.';
    when check_violation then raise exception 'One of the values entered is not allowed. Please check the form.';
  end;
  execute format('select coalesce(to_jsonb(t)->>''full_name'', to_jsonb(t)->>''name'', '''') from public.%I t where id = $1', v_table) into v_label using v_id;
  perform app.audit(b, case when v_old is null then 'create' else 'update' end, v_table, v_id, r.label || ' ' || case when v_old is null then 'added: ' else 'updated: ' end || v_label,
    case when v_old is null then d else (select jsonb_object_agg(e.key, jsonb_build_object('from', v_old->e.key, 'to', e.value)) from jsonb_each(d) e where v_old->e.key is distinct from e.value) end);
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create or replace function public.recipe_save(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage','inventory.manage'); v_prev jsonb; v_prod uuid; v_id uuid; l jsonb;
begin
  v_prev := app.idem(b, p_key, 'recipe_save'); if v_prev is not null then return v_prev; end if;
  v_prod := app.own(b,'items',app.uid(p,'product_id'),'Product');
  insert into recipes(business_id, product_id, notes) values (b, v_prod, app.txt(p,'notes'))
    on conflict (product_id) do update set notes = excluded.notes, updated_at = now() returning id into v_id;
  delete from recipe_items where recipe_id = v_id;
  for l in select * from jsonb_array_elements(coalesce(p->'items','[]')) loop
    if app.uid(l,'item_id') = v_prod then raise exception 'A product cannot be an ingredient of itself.'; end if;
    if coalesce(app.num(l,'quantity'),0) <= 0 then raise exception 'Enter a quantity for every ingredient.'; end if;
    insert into recipe_items(recipe_id, item_id, quantity) values (v_id, app.own(b,'items',app.uid(l,'item_id'),'Ingredient'), app.num(l,'quantity'));
  end loop;
  perform app.audit(b,'update','recipes',v_id,'Recipe saved for ' || (select name from items where id = v_prod));
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

-- ---------- Procurement ----------
create or replace function app.purchase_status(p_id uuid) returns void
language sql security definer set search_path = '' as $$
  update public.purchases p set updated_at = now(), status = case
    when not exists (select 1 from public.purchase_items where purchase_id = p.id and received_quantity > 0) then 'approved'
    when exists (select 1 from public.purchase_items where purchase_id = p.id and received_quantity < quantity) then 'partially_received'
    else 'received' end
  where p.id = p_id and p.status in ('approved','partially_received','received')
$$;

create or replace function public.purchase_create(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('purchases.create'); v_prev jsonb; v_id uuid; v_no text; l jsonb; v_sup uuid; v_sub numeric := 0; v_transport numeric; v_extra numeric;
  v_line numeric; v_alloc numeric; v_done numeric := 0; v_n int; v_i int := 0; v_item uuid; v_type text; v_qty numeric; v_price numeric; v_unit uuid; v_desc text; v_auto boolean; s businesses; r record; v_status text;
begin
  v_prev := app.idem(b, p_key, 'purchase_create'); if v_prev is not null then return v_prev; end if;
  select * into s from businesses where id = b;
  v_sup := app.own(b,'suppliers',app.uid(p,'supplier_id'),'Supplier');
  v_transport := round(coalesce(app.num(p,'transport_cost'),0),2); v_extra := round(coalesce(app.num(p,'additional_cost'),0),2);
  if v_transport < 0 or v_extra < 0 then raise exception 'Costs cannot be negative.'; end if;
  v_n := coalesce(jsonb_array_length(p->'items'),0);
  if v_n = 0 then raise exception 'Add at least one item to the purchase.'; end if;
  for l in select * from jsonb_array_elements(p->'items') loop
    if coalesce(app.num(l,'quantity'),0) <= 0 then raise exception 'Every item needs a quantity.'; end if;
    if coalesce(app.num(l,'unit_price'),-1) < 0 then raise exception 'Every item needs a price.'; end if;
    v_sub := v_sub + round(app.num(l,'quantity') * app.num(l,'unit_price'), 2);
  end loop;
  if v_sub <= 0 then raise exception 'The purchase total must be more than zero.'; end if;
  v_auto := not s.require_purchase_approval or app.is_owner() or v_sub + v_transport + v_extra < s.purchase_approval_threshold;
  v_no := app.next_no(b,'purchase'); v_status := case when v_auto then 'approved' else 'pending' end;
  begin
    insert into purchases(business_id, purchase_no, supplier_id, purchase_date, expected_date, supplier_invoice_no, notes, status, subtotal, transport_cost, additional_cost, total_amount, approved_by, approved_at, created_by)
    values (b, v_no, v_sup, app.dt(b,p,'purchase_date'), (nullif(p->>'expected_date',''))::date, app.txt(p,'supplier_invoice_no'), app.txt(p,'notes'), v_status, v_sub, v_transport, v_extra, v_sub+v_transport+v_extra,
      case when v_auto then auth.uid() end, case when v_auto then now() end, auth.uid()) returning id into v_id;
  exception when unique_violation then raise exception 'A purchase with this supplier invoice number was already recorded.'; end;
  for l in select * from jsonb_array_elements(p->'items') loop
    v_i := v_i + 1; v_type := coalesce(app.txt(l,'line_type'),'stock'); v_qty := round(app.num(l,'quantity'),4); v_price := round(app.num(l,'unit_price'),4);
    v_line := round(v_qty * v_price, 2); v_item := null; v_unit := app.uid(l,'unit_id'); v_desc := app.txt(l,'description');
    -- landed cost: transport and extras are shared by value; the last line takes the rounding
    v_alloc := case when v_i = v_n then v_transport + v_extra - v_done else round((v_transport + v_extra) * v_line / v_sub, 2) end; v_done := v_done + v_alloc;
    if v_type = 'stock' then
      v_item := app.own(b,'items',app.uid(l,'item_id'),'Item'); select name, unit_id into r from items where id = v_item; v_desc := r.name; v_unit := coalesce(v_unit, r.unit_id);
    elsif v_type = 'asset' then
      if v_desc is null then raise exception 'Describe the equipment being bought.'; end if;
      if v_qty <> trunc(v_qty) then raise exception 'Equipment must be bought in whole numbers.'; end if;
      if app.uid(l,'asset_category_id') is not null then perform app.own(b,'asset_categories',app.uid(l,'asset_category_id'),'Asset category'); end if;
    elsif v_desc is null then raise exception 'Describe the supply being bought.'; end if;
    insert into purchase_items(business_id, purchase_id, line_type, item_id, asset_category_id, description, quantity, unit_id, base_quantity, unit_price, line_total, landed_total)
    values (b, v_id, v_type, v_item, case when v_type='asset' then app.uid(l,'asset_category_id') end, v_desc, v_qty, v_unit,
      case when v_type='stock' then app.convert_qty(v_item, v_unit, v_qty) else v_qty end, v_price, v_line, v_line + v_alloc);
  end loop;
  perform app.attach(b,'purchase',v_id,p);
  perform app.audit(b,'create','purchases',v_id,'Purchase ' || v_no || ' recorded for ' || app.naira(v_sub+v_transport+v_extra));
  if v_auto then perform app.notify(b,'purchases.approve','new_purchase','New purchase ' || v_no, app.naira(v_sub+v_transport+v_extra) || ' from ' || (select name from suppliers where id=v_sup), '/purchases/'||v_id);
  else perform app.notify(b,'purchases.approve','pending_approval','Purchase ' || v_no || ' needs approval', app.naira(v_sub+v_transport+v_extra) || ' from ' || (select name from suppliers where id=v_sup), '/purchases/'||v_id); end if;
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no, 'status', v_status));
end $$;

create or replace function public.purchase_decide(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('purchases.approve'); v_prev jsonb; r purchases; v_ok boolean := (p->>'approve')::boolean;
begin
  v_prev := app.idem(b, p_key, 'purchase_decide'); if v_prev is not null then return v_prev; end if;
  select * into r from purchases where id = app.uid(p,'id') and business_id = b for update;
  if not found then raise exception 'Purchase was not found.'; end if;
  if r.status <> 'pending' then raise exception 'This purchase has already been decided.'; end if;
  if r.created_by = auth.uid() and not app.is_owner() then raise exception 'You cannot approve a purchase you recorded.'; end if;
  if not v_ok and app.txt(p,'note') is null then raise exception 'Give a reason for rejecting.'; end if;
  update purchases set status = case when v_ok then 'approved' else 'rejected' end, review_note = app.txt(p,'note'), approved_by = auth.uid(), approved_at = now(), updated_at = now() where id = r.id;
  perform app.audit(b, case when v_ok then 'approve' else 'reject' end,'purchases',r.id,'Purchase ' || r.purchase_no || case when v_ok then ' approved' else ' rejected: ' || app.txt(p,'note') end);
  perform app.notify(b,null,'new_purchase','Purchase ' || r.purchase_no || case when v_ok then ' was approved' else ' was rejected' end, app.txt(p,'note'), '/purchases/'||r.id, null, r.created_by);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

create or replace function public.purchase_receive(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('purchases.receive'); v_prev jsonb; r purchases; v_wh uuid; v_date date; v_rec uuid; v_no text; l jsonb; i purchase_items; v_qty numeric; v_base numeric; v_val numeric; v_total numeric := 0;
  v_lines jsonb := '[]'; v_type text; n int; v_each numeric; v_prevval numeric; v_ano text; v_aid uuid; v_life int;
begin
  v_prev := app.idem(b, p_key, 'purchase_receive'); if v_prev is not null then return v_prev; end if;
  select * into r from purchases where id = app.uid(p,'purchase_id') and business_id = b for update;
  if not found then raise exception 'Purchase was not found.'; end if;
  if r.status not in ('approved','partially_received') then raise exception 'Only approved purchases can be received.'; end if;
  v_wh := app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store'); v_date := app.dt(b,p,'receipt_date');
  if v_date < r.purchase_date then raise exception 'The delivery date is before the purchase date.'; end if;
  v_no := app.next_no(b,'receipt');
  insert into goods_receipts(business_id, receipt_no, purchase_id, warehouse_id, receipt_date, note, received_by)
    values (b, v_no, r.id, v_wh, v_date, app.txt(p,'note'), auth.uid()) returning id into v_rec;
  for l in select * from jsonb_array_elements(coalesce(p->'items','[]')) loop
    v_qty := round(coalesce(app.num(l,'quantity'),0),4); continue when v_qty = 0;
    if v_qty < 0 then raise exception 'Received quantity cannot be negative.'; end if;
    select * into i from purchase_items where id = app.uid(l,'purchase_item_id') and purchase_id = r.id for update;
    if not found then raise exception 'That item is not on this purchase.'; end if;
    if i.received_quantity + v_qty > i.quantity then raise exception 'You are receiving more % than was ordered. Only % left to receive.', i.description, app.qty(i.quantity - i.received_quantity); end if;
    -- cumulative rounding: partial deliveries always add up to the landed total
    v_val := round(i.landed_total * (i.received_quantity + v_qty) / i.quantity, 2) - round(i.landed_total * i.received_quantity / i.quantity, 2);
    v_base := round(i.base_quantity * (i.received_quantity + v_qty) / i.quantity, 4) - round(i.base_quantity * i.received_quantity / i.quantity, 4);
    insert into goods_receipt_items(receipt_id, purchase_item_id, quantity, base_quantity, value) values (v_rec, i.id, v_qty, v_base, v_val);
    update purchase_items set received_quantity = received_quantity + v_qty where id = i.id;
    v_total := v_total + v_val;
    if i.line_type = 'stock' then
      select item_type into v_type from items where id = i.item_id;
      if v_type = 'finished_good' then
        insert into inventory_lots(business_id, item_id, lot_number, production_date, quantity_produced, unit_cost)
          values (b, i.item_id, v_no, v_date, v_base, round(v_val / v_base, 4))
          on conflict (business_id, item_id, lot_number) do update set quantity_produced = inventory_lots.quantity_produced + excluded.quantity_produced returning id into v_aid;
      else v_aid := null; end if;
      perform app.stock_in(b, i.item_id, v_wh, v_aid, 'purchase_receipt', v_base, v_val, 'goods_receipt', v_rec, v_date, v_no);
      v_lines := v_lines || jsonb_build_object('a', app.inv_acc(v_type), 'd', v_val);
    elsif i.line_type = 'asset' then
      if v_qty <> trunc(v_qty) then raise exception 'Equipment must be received in whole numbers.'; end if;
      n := v_qty; v_prevval := 0;
      select coalesce(useful_life_months, 60) into v_life from asset_categories where id = i.asset_category_id;
      for k in 1..n loop
        v_each := round(v_val * k / n, 2) - v_prevval; v_prevval := v_prevval + v_each; v_ano := app.next_no(b,'asset');
        insert into assets(business_id, asset_no, name, category_id, purchase_price, purchase_date, supplier_id, purchase_id, warehouse_id, condition, useful_life_months, depreciation_start, created_by)
          values (b, v_ano, i.description, i.asset_category_id, v_each, v_date, r.supplier_id, r.id, v_wh, 'new', coalesce(v_life,60), v_date, auth.uid()) returning id into v_aid;
        insert into asset_events(business_id, asset_id, event_type, event_date, description, created_by) values (b, v_aid, 'registered', v_date, 'Bought on ' || r.purchase_no || ', received on ' || v_no, auth.uid());
      end loop;
      v_lines := v_lines || jsonb_build_object('a','1500','d',v_val);
    else v_lines := v_lines || jsonb_build_object('a','6900','d',v_val); end if;
  end loop;
  if v_total = 0 and not exists (select 1 from goods_receipt_items where receipt_id = v_rec) then raise exception 'Enter the quantity received for at least one item.'; end if;
  update goods_receipts set value = v_total where id = v_rec;
  update purchases set received_value = received_value + v_total where id = r.id;
  perform app.post(b, v_date, 'purchase_receipt', 'Goods received ' || v_no || ' for ' || r.purchase_no, 'goods_receipt', v_rec, v_lines || jsonb_build_object('a','2000','c',v_total), 'grn:' || v_rec);
  perform app.purchase_status(r.id);
  perform app.audit(b,'receive','purchases',r.id,'Delivery ' || v_no || ' received for ' || r.purchase_no);
  perform app.notify(b,null,'new_purchase','Delivery received for ' || r.purchase_no, 'Receipt ' || v_no || ' was added to stock.', '/purchases/'||r.id, null, case when r.created_by <> auth.uid() then r.created_by end)
    where r.created_by <> auth.uid();
  return app.done(p_key, jsonb_build_object('id', v_rec, 'number', v_no));
end $$;

create or replace function public.receipt_reverse(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('purchases.approve'); v_prev jsonb; g goods_receipts; pr purchases; m record; v_out numeric; v_lines jsonb := '[]'; v_reason text := app.need(p,'reason','A reason'); v_type text; v_today date := app.today(b);
begin
  v_prev := app.idem(b, p_key, 'receipt_reverse'); if v_prev is not null then return v_prev; end if;
  select * into g from goods_receipts where id = app.uid(p,'id') and business_id = b for update;
  if not found or g.reversed_at is not null then raise exception 'This receipt cannot be reversed.'; end if;
  select * into pr from purchases where id = g.purchase_id for update;
  if pr.status = 'closed' then raise exception 'This purchase is closed.'; end if;
  if exists (select 1 from goods_receipt_items gi join purchase_items i on i.id = gi.purchase_item_id where gi.receipt_id = g.id and i.line_type = 'asset') then
    raise exception 'This receipt created asset records. Dispose of the asset instead of reversing.'; end if;
  for m in select * from inventory_movements where source_type = 'goods_receipt' and source_id = g.id and movement_type = 'purchase_receipt' loop
    select item_type into v_type from items where id = m.item_id;
    v_out := app.stock_out(b, m.item_id, m.warehouse_id, m.lot_id, 'receipt_reversal', m.quantity, 'goods_receipt', g.id, v_today, v_reason);
    -- stock leaves at today's average cost; any gap from the original cost is a stock adjustment
    v_lines := v_lines || jsonb_build_object('a', app.inv_acc(v_type), 'c', v_out) || jsonb_build_object('a','5200','c', m.value - v_out);
  end loop;
  v_lines := v_lines || jsonb_build_object('a','6900','c', (select coalesce(sum(gi.value),0) from goods_receipt_items gi join purchase_items i on i.id = gi.purchase_item_id where gi.receipt_id = g.id and i.line_type='expense'));
  perform app.post(b, v_today, 'purchase_receipt', 'Receipt ' || g.receipt_no || ' reversed: ' || v_reason, 'goods_receipt', g.id, v_lines || jsonb_build_object('a','2000','d',g.value), 'grn-rev:' || g.id);
  update purchase_items i set received_quantity = received_quantity - gi.quantity from goods_receipt_items gi where gi.receipt_id = g.id and gi.purchase_item_id = i.id;
  update goods_receipts set reversed_at = now(), reversed_by = auth.uid() where id = g.id;
  update purchases set received_value = received_value - g.value where id = g.purchase_id;
  perform app.purchase_status(g.purchase_id);
  perform app.audit(b,'reverse','purchases',g.purchase_id,'Receipt ' || g.receipt_no || ' reversed: ' || v_reason);
  return app.done(p_key, jsonb_build_object('id', g.id));
end $$;

create or replace function app.pay_purchase(b uuid, p_purchase uuid, p_amount numeric, p_account uuid, p_method text, p_date date, p_ref text) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare r purchases; v_id uuid; v_no text;
begin
  select * into r from purchases where id = p_purchase and business_id = b for update;
  if not found then raise exception 'Purchase was not found.'; end if;
  if r.status in ('pending','rejected','cancelled') then raise exception 'Purchase % is not approved, so it cannot be paid.', r.purchase_no; end if;
  p_amount := round(p_amount, 2);
  if p_amount is null or p_amount <= 0 then raise exception 'Enter the amount paid.'; end if;
  if r.amount_paid + p_amount > r.total_amount then raise exception 'That is more than the balance of % on %.', app.naira(r.total_amount - r.amount_paid), r.purchase_no; end if;
  v_no := app.next_no(b,'supplier_payment');
  insert into purchase_payments(business_id, payment_no, purchase_id, supplier_id, amount, account_id, payment_method, payment_date, reference, created_by)
    values (b, v_no, r.id, r.supplier_id, p_amount, app.cash_acc(b,p_account), coalesce(p_method,'Transfer'), p_date, p_ref, auth.uid()) returning id into v_id;
  update purchases set amount_paid = amount_paid + p_amount, updated_at = now() where id = r.id;
  perform app.post(b, p_date, 'supplier_payment', 'Payment ' || v_no || ' for ' || r.purchase_no, 'purchase_payment', v_id,
    jsonb_build_array(jsonb_build_object('a','2000','d',p_amount), jsonb_build_object('id',p_account,'c',p_amount)), 'spy:' || v_id, 'supplier_payments');
  perform app.audit(b,'pay','purchases',r.id,app.naira(p_amount) || ' paid on ' || r.purchase_no);
  return v_id;
end $$;

create or replace function public.purchase_pay(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('purchases.pay'); v_prev jsonb; v_id uuid;
begin
  v_prev := app.idem(b, p_key, 'purchase_pay'); if v_prev is not null then return v_prev; end if;
  v_id := app.pay_purchase(b, app.uid(p,'purchase_id'), app.num(p,'amount'), app.uid(p,'account_id'), app.txt(p,'payment_method'), app.dt(b,p,'payment_date'), app.txt(p,'reference'));
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create or replace function app.void_purchase_payment(b uuid, p_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare y purchase_payments;
begin
  select * into y from purchase_payments where id = p_id and business_id = b for update;
  if not found or y.voided_at is not null then raise exception 'This payment cannot be voided.'; end if;
  perform app.reverse_txn((select id from financial_transactions where source_type = 'purchase_payment' and source_id = y.id and reversal_of is null), p_reason);
  update purchase_payments set voided_at = now(), voided_by = auth.uid(), void_reason = p_reason where id = y.id;
  update purchases set amount_paid = amount_paid - y.amount, updated_at = now() where id = y.purchase_id;
  perform app.audit(b,'void','purchases',y.purchase_id,'Payment ' || y.payment_no || ' voided: ' || p_reason);
end $$;

create or replace function public.purchase_payment_void(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb;
begin
  v_prev := app.idem(b, p_key, 'purchase_payment_void'); if v_prev is not null then return v_prev; end if;
  if exists (select 1 from expense_payments where purchase_payment_id = app.uid(p,'id') and voided_at is null) then raise exception 'This payment came from an expense. Void it on the expense.'; end if;
  perform app.void_purchase_payment(b, app.uid(p,'id'), app.need(p,'reason','A reason'));
  return app.done(p_key, jsonb_build_object('id', app.uid(p,'id')));
end $$;

-- Cancels an undelivered purchase, or closes the undelivered remainder.
create or replace function public.purchase_cancel(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('purchases.create','purchases.approve'); v_prev jsonb; r purchases; v_reason text := app.need(p,'reason','A reason');
begin
  v_prev := app.idem(b, p_key, 'purchase_cancel'); if v_prev is not null then return v_prev; end if;
  select * into r from purchases where id = app.uid(p,'id') and business_id = b for update;
  if not found or r.status not in ('pending','approved','partially_received') then raise exception 'This purchase cannot be cancelled.'; end if;
  if r.created_by is distinct from auth.uid() and not app.has_perm('purchases.approve') then raise exception 'Only the person who recorded it or an approver can cancel this purchase.'; end if;
  if r.amount_paid > r.received_value then raise exception 'More has been paid than was received. Void or adjust the payment first.'; end if;
  if r.received_value = 0 then update purchases set status = 'cancelled', review_note = v_reason, updated_at = now() where id = r.id;
  else update purchases set status = 'closed', total_amount = received_value, review_note = v_reason, updated_at = now() where id = r.id; end if;
  perform app.audit(b,'cancel','purchases',r.id,'Purchase ' || r.purchase_no || case when r.received_value = 0 then ' cancelled: ' else ' closed with items undelivered: ' end || v_reason);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

-- ---------- Stock adjustments ----------
create or replace function app.apply_adjustment(p_id uuid) returns void
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare a stock_adjustments; v_val numeric; v_type text; v_lot uuid; v_avg numeric; m text; x record;
begin
  select * into a from stock_adjustments where id = p_id for update;
  select item_type into v_type from items where id = a.item_id;
  if a.kind in ('opening','increase') then
    v_lot := a.lot_id;
    if v_lot is not null then select unit_cost into v_avg from inventory_lots where id = v_lot;
    else select case when sum(quantity) > 0 then sum(value)/sum(quantity) end into v_avg from inventory_balances where item_id = a.item_id; end if;
    v_val := round(a.quantity * coalesce(a.unit_cost, v_avg, 0), 2);
    if v_type = 'finished_good' and v_lot is null then
      insert into inventory_lots(business_id, item_id, lot_number, production_date, expiry_date, quantity_produced, unit_cost)
        values (a.business_id, a.item_id, a.adjustment_no, a.adjustment_date, a.expiry_date, a.quantity, coalesce(a.unit_cost, v_avg, 0)) returning id into v_lot;
    end if;
    perform app.stock_in(a.business_id, a.item_id, a.warehouse_id, v_lot, case a.kind when 'opening' then 'opening' else 'adjustment_in' end, a.quantity, v_val, 'stock_adjustment', a.id, a.adjustment_date, a.reason);
    perform app.post(a.business_id, a.adjustment_date, case a.kind when 'opening' then 'opening_stock' else 'stock_adjustment' end, a.adjustment_no || ': ' || a.reason, 'stock_adjustment', a.id,
      jsonb_build_array(jsonb_build_object('a',app.inv_acc(v_type),'d',v_val), jsonb_build_object('a',case a.kind when 'opening' then '3000' else '5200' end,'c',v_val)), 'adj:' || a.id);
  else
    m := case a.kind when 'damage' then 'damage' when 'expired' then 'expiry' else 'adjustment_out' end;
    if v_type = 'finished_good' and a.lot_id is null then
      -- no batch chosen: take the oldest stock first, including expired batches
      v_val := 0; v_avg := a.quantity;
      for x in select ib.lot_id, ib.quantity from inventory_balances ib left join inventory_lots l on l.id = ib.lot_id
        where ib.item_id = a.item_id and ib.warehouse_id = a.warehouse_id and ib.quantity > 0 order by l.expiry_date nulls last, l.production_date, ib.id loop
        exit when v_avg <= 0;
        v_val := v_val + app.stock_out(a.business_id, a.item_id, a.warehouse_id, x.lot_id, m, least(x.quantity, v_avg), 'stock_adjustment', a.id, a.adjustment_date, a.reason, true);
        v_avg := v_avg - least(x.quantity, v_avg);
      end loop;
      if v_avg > 0 then raise exception 'There is not enough stock to remove that quantity.'; end if;
    else v_val := app.stock_out(a.business_id, a.item_id, a.warehouse_id, a.lot_id, m, a.quantity, 'stock_adjustment', a.id, a.adjustment_date, a.reason, true); end if;
    perform app.post(a.business_id, a.adjustment_date, 'stock_adjustment', a.adjustment_no || ': ' || a.reason, 'stock_adjustment', a.id,
      jsonb_build_array(jsonb_build_object('a','5200','d',v_val), jsonb_build_object('a',app.inv_acc(v_type),'c',v_val)), 'adj:' || a.id);
  end if;
  update stock_adjustments set status = 'approved', value = v_val, decided_by = auth.uid(), decided_at = now() where id = a.id;
end $$;

create or replace function public.adjustment_create(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.adjust','inventory.approve'); v_prev jsonb; v_id uuid; v_no text; v_item uuid; v_kind text := app.need(p,'kind','The type of adjustment'); v_auto boolean; v_name text; v_qty numeric; v_lot uuid := app.uid(p,'lot_id');
begin
  v_prev := app.idem(b, p_key, 'adjustment_create'); if v_prev is not null then return v_prev; end if;
  v_item := app.own(b,'items',app.uid(p,'item_id'),'Item'); select name into v_name from items where id = v_item;
  v_qty := app.convert_qty(v_item, app.uid(p,'unit_id'), app.num(p,'quantity'));
  if coalesce(v_qty,0) <= 0 then raise exception 'Enter the quantity.'; end if;
  if v_lot is not null and not exists (select 1 from inventory_lots where id = v_lot and item_id = v_item) then raise exception 'That batch does not belong to this item.'; end if;
  if v_kind = 'opening' and app.num(p,'unit_cost') is null then raise exception 'Opening stock needs a cost per unit.'; end if;
  if app.num(p,'unit_cost') is not null and not app.has_perm('costs.view') then raise exception 'You do not have permission to set stock costs.' using errcode='42501'; end if;
  v_no := app.next_no(b,'adjustment');
  insert into stock_adjustments(business_id, adjustment_no, item_id, warehouse_id, lot_id, kind, quantity, unit_cost, expiry_date, adjustment_date, reason, requested_by)
    values (b, v_no, v_item, app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store'), v_lot, v_kind, v_qty, app.num(p,'unit_cost'), nullif(p->>'expiry_date','')::date, app.dt(b,p,'adjustment_date'), app.need(p,'reason','A reason'), auth.uid()) returning id into v_id;
  perform app.attach(b,'adjustment',v_id,p);
  v_auto := app.is_owner() or (app.has_perm('inventory.approve') and not (select require_adjustment_approval from businesses where id = b));
  if v_auto then perform app.apply_adjustment(v_id);
  else perform app.notify(b,'inventory.approve','pending_approval','Stock adjustment ' || v_no || ' needs approval', initcap(v_kind) || ': ' || app.qty(v_qty) || ' of ' || v_name || '. ' || app.txt(p,'reason'), '/approvals'); end if;
  perform app.audit(b,'create','stock_adjustments',v_id,'Stock adjustment ' || v_no || ' (' || v_kind || ' ' || app.qty(v_qty) || ' ' || v_name || '): ' || app.txt(p,'reason'));
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no, 'status', case when v_auto then 'approved' else 'pending' end));
end $$;

create or replace function public.adjustment_decide(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.approve'); v_prev jsonb; a stock_adjustments; v_ok boolean := (p->>'approve')::boolean;
begin
  v_prev := app.idem(b, p_key, 'adjustment_decide'); if v_prev is not null then return v_prev; end if;
  select * into a from stock_adjustments where id = app.uid(p,'id') and business_id = b for update;
  if not found or a.status <> 'pending' then raise exception 'This adjustment has already been decided.'; end if;
  if a.requested_by = auth.uid() and not app.is_owner() then raise exception 'You cannot approve your own adjustment.'; end if;
  if v_ok then perform app.apply_adjustment(a.id); update stock_adjustments set decision_note = app.txt(p,'note') where id = a.id;
  else update stock_adjustments set status = 'rejected', decided_by = auth.uid(), decided_at = now(), decision_note = app.need(p,'note','A reason') where id = a.id; end if;
  perform app.audit(b, case when v_ok then 'approve' else 'reject' end,'stock_adjustments',a.id,'Stock adjustment ' || a.adjustment_no || case when v_ok then ' approved' else ' rejected' end);
  perform app.notify(b,null,'pending_approval','Stock adjustment ' || a.adjustment_no || case when v_ok then ' was approved' else ' was rejected' end, app.txt(p,'note'), '/inventory/adjustments', null, a.requested_by);
  return app.done(p_key, jsonb_build_object('id', a.id));
end $$;

create or replace function public.stock_transfer(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.adjust'); v_prev jsonb; v_id uuid; v_no text; v_from uuid; v_to uuid; v_date date; l jsonb; x record; v_item uuid; v_n int := 0;
begin
  v_prev := app.idem(b, p_key, 'stock_transfer'); if v_prev is not null then return v_prev; end if;
  v_from := app.own(b,'warehouses',app.uid(p,'from_warehouse_id'),'The store you are moving from'); v_to := app.own(b,'warehouses',app.uid(p,'to_warehouse_id'),'The store you are moving to');
  if v_from = v_to then raise exception 'Choose two different stores.'; end if;
  v_date := app.dt(b,p,'transfer_date'); v_no := app.next_no(b,'transfer');
  insert into stock_transfers(business_id, transfer_no, from_warehouse_id, to_warehouse_id, transfer_date, note, created_by) values (b, v_no, v_from, v_to, v_date, app.txt(p,'note'), auth.uid()) returning id into v_id;
  for l in select e from jsonb_array_elements(coalesce(p->'items','[]')) e order by e->>'item_id' loop
    v_item := app.own(b,'items',app.uid(l,'item_id'),'Item'); v_n := v_n + 1;
    for x in select * from app.stock_issue(b, v_item, v_from, 'transfer_out', app.num(l,'quantity'), 'stock_transfer', v_id, v_date, v_no) loop
      perform app.stock_in(b, v_item, v_to, x.lot_id, 'transfer_in', x.quantity, x.value, 'stock_transfer', v_id, v_date, v_no);
    end loop;
  end loop;
  if v_n = 0 then raise exception 'Add at least one item to move.'; end if;
  perform app.audit(b,'transfer','stock_transfers',v_id,'Stock transfer ' || v_no || ' (' || v_n || ' items)');
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no));
end $$;

-- ---------- Physical counts ----------
create or replace function public.count_start(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.adjust'); v_prev jsonb; v_id uuid; v_no text; v_wh uuid; v_type text := app.txt(p,'item_type');
begin
  v_prev := app.idem(b, p_key, 'count_start'); if v_prev is not null then return v_prev; end if;
  v_wh := app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store'); v_no := app.next_no(b,'count');
  insert into stock_counts(business_id, count_no, warehouse_id, item_type, count_date, note, created_by) values (b, v_no, v_wh, v_type, app.today(b), app.txt(p,'note'), auth.uid()) returning id into v_id;
  insert into stock_count_items(count_id, item_id, lot_id, system_qty)
    select v_id, i.id, ib.lot_id, coalesce(ib.quantity,0) from items i left join inventory_balances ib on ib.item_id = i.id and ib.warehouse_id = v_wh and (ib.quantity > 0 or ib.lot_id is null)
    where i.business_id = b and i.is_active and (v_type is null or i.item_type = v_type) and (i.item_type <> 'finished_good' or ib.quantity > 0);
  if not found then raise exception 'There is nothing to count in this store.'; end if;
  perform app.audit(b,'create','stock_counts',v_id,'Stock count ' || v_no || ' started');
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no));
end $$;

create or replace function public.count_submit(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.adjust'); v_prev jsonb; c stock_counts; l jsonb; v_thr numeric; x record;
begin
  v_prev := app.idem(b, p_key, 'count_submit'); if v_prev is not null then return v_prev; end if;
  select * into c from stock_counts where id = app.uid(p,'id') and business_id = b for update;
  if not found or c.status <> 'counting' then raise exception 'This count has already been submitted.'; end if;
  for l in select * from jsonb_array_elements(coalesce(p->'items','[]')) loop
    if app.num(l,'counted_qty') < 0 then raise exception 'A counted quantity cannot be negative.'; end if;
    update stock_count_items set counted_qty = app.num(l,'counted_qty') where id = app.uid(l,'id') and count_id = c.id;
  end loop;
  if not exists (select 1 from stock_count_items where count_id = c.id and counted_qty is not null) then raise exception 'Enter at least one counted quantity.'; end if;
  -- system quantity as at the moment of submission
  update stock_count_items ci set system_qty = coalesce((select ib.quantity from inventory_balances ib where ib.item_id = ci.item_id and ib.warehouse_id = c.warehouse_id and ib.lot_id is not distinct from ci.lot_id),0) where count_id = c.id;
  update stock_counts set status = 'submitted' where id = c.id;
  select discrepancy_threshold_pct into v_thr from businesses where id = b;
  for x in select i.name, ci.* from stock_count_items ci join items i on i.id = ci.item_id where ci.count_id = c.id and counted_qty is not null
      and abs(counted_qty - system_qty) > greatest(system_qty, 0.0001) * v_thr / 100 loop
    perform app.notify(b,'inventory.approve','stock_discrepancy','Stock difference on ' || x.name, 'System says ' || app.qty(x.system_qty) || ', counted ' || app.qty(x.counted_qty) || '.', '/inventory/counts/' || c.id);
  end loop;
  perform app.notify(b,'inventory.approve','pending_approval','Stock count ' || c.count_no || ' needs approval', null, '/inventory/counts/' || c.id);
  perform app.audit(b,'submit','stock_counts',c.id,'Stock count ' || c.count_no || ' submitted');
  return app.done(p_key, jsonb_build_object('id', c.id));
end $$;

create or replace function public.count_decide(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.approve'); v_prev jsonb; c stock_counts; x record; v_diff numeric; v_val numeric; v_today date := app.today(b); v_lines jsonb := '[]'; v_avg numeric; v_ok boolean := (p->>'approve')::boolean;
begin
  v_prev := app.idem(b, p_key, 'count_decide'); if v_prev is not null then return v_prev; end if;
  select * into c from stock_counts where id = app.uid(p,'id') and business_id = b for update;
  if not found or c.status <> 'submitted' then raise exception 'This count is not waiting for approval.'; end if;
  if c.created_by = auth.uid() and not app.is_owner() then raise exception 'You cannot approve your own count.'; end if;
  if v_ok then
    -- the variance found at submission is applied, so movements since then are respected
    for x in select ci.*, i.item_type from stock_count_items ci join items i on i.id = ci.item_id where ci.count_id = c.id and counted_qty is not null and counted_qty <> system_qty order by ci.item_id loop
      v_diff := x.counted_qty - x.system_qty;
      if v_diff > 0 then
        select coalesce((select unit_cost from inventory_lots where id = x.lot_id), case when sum(quantity) > 0 then sum(value)/sum(quantity) end,
          (select pi.landed_total / pi.base_quantity from purchase_items pi join purchases pu on pu.id = pi.purchase_id where pi.item_id = x.item_id and pi.received_quantity > 0 order by pu.purchase_date desc limit 1), 0)
          into v_avg from inventory_balances where item_id = x.item_id;
        v_val := round(v_diff * v_avg, 2);
        perform app.stock_in(b, x.item_id, c.warehouse_id, x.lot_id, 'count_in', v_diff, v_val, 'stock_count', c.id, v_today, c.count_no);
        v_lines := v_lines || jsonb_build_object('a',app.inv_acc(x.item_type),'d',v_val) || jsonb_build_object('a','5200','c',v_val);
      else
        v_val := app.stock_out(b, x.item_id, c.warehouse_id, x.lot_id, 'count_out', -v_diff, 'stock_count', c.id, v_today, c.count_no, true);
        v_lines := v_lines || jsonb_build_object('a',app.inv_acc(x.item_type),'c',v_val) || jsonb_build_object('a','5200','d',v_val);
      end if;
    end loop;
    if jsonb_array_length(v_lines) > 0 then perform app.post(b, v_today, 'stock_adjustment', 'Stock count ' || c.count_no, 'stock_count', c.id, v_lines, 'cnt:' || c.id); end if;
  end if;
  update stock_counts set status = case when v_ok then 'approved' else 'cancelled' end, approved_by = auth.uid(), approved_at = now() where id = c.id;
  perform app.audit(b, case when v_ok then 'approve' else 'reject' end,'stock_counts',c.id,'Stock count ' || c.count_no || case when v_ok then ' approved' else ' rejected' end);
  return app.done(p_key, jsonb_build_object('id', c.id));
end $$;

-- ---------- Production ----------
create or replace function app.batch_lock(b uuid, p_id uuid, variadic p_status text[]) returns production_batches
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare r production_batches;
begin
  select * into r from production_batches where id = p_id and business_id = b for update;
  if not found then raise exception 'Batch was not found.'; end if;
  if not r.status = any(p_status) then raise exception 'Batch % is %, so this cannot be done.', r.batch_number, replace(r.status,'_',' '); end if;
  return r;
end $$;

create or replace function public.batch_create(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; v_id uuid; v_no text; l jsonb; v_item uuid; v_out uuid; e jsonb;
begin
  v_prev := app.idem(b, p_key, 'batch_create'); if v_prev is not null then return v_prev; end if;
  if coalesce(jsonb_array_length(p->'outputs'),0) = 0 then raise exception 'Choose the product being made.'; end if;
  v_no := app.next_no(b,'batch');
  insert into production_batches(business_id, batch_number, batch_type, production_date, warehouse_id, allocation_method, supervisor_id, notes, created_by)
    values (b, v_no, coalesce(app.txt(p,'batch_type'),'production'), app.dt(b,p,'production_date'), app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store'),
      coalesce(app.txt(p,'allocation_method'),'quantity'), coalesce(app.own(b,'profiles',coalesce(app.uid(p,'supervisor_id'),auth.uid()),'Supervisor')), app.txt(p,'notes'), auth.uid()) returning id into v_id;
  for l in select * from jsonb_array_elements(p->'outputs') loop
    v_item := app.own(b,'items',app.uid(l,'item_id'),'Product');
    if (select item_type from items where id = v_item) <> 'finished_good' then raise exception 'Only finished products can be produced.'; end if;
    begin insert into production_outputs(business_id, batch_id, item_id, expected_qty, cost_share_pct) values (b, v_id, v_item, coalesce(app.num(l,'expected_qty'),0), app.num(l,'cost_share_pct'));
    exception when unique_violation then raise exception 'The same product is listed twice.'; end;
  end loop;
  for l in select * from jsonb_array_elements(coalesce(p->'inputs','[]')) loop
    v_item := app.own(b,'items',app.uid(l,'item_id'),'Material'); v_out := null;
    if coalesce(app.num(l,'quantity'),0) <= 0 then raise exception 'Enter a quantity for every material.'; end if;
    if exists (select 1 from production_outputs where batch_id = v_id and item_id = v_item) then raise exception 'A product cannot be used to make itself.'; end if;
    if app.uid(l,'for_item_id') is not null then select id into v_out from production_outputs where batch_id = v_id and item_id = app.uid(l,'for_item_id'); end if;
    begin insert into production_inputs(business_id, batch_id, item_id, output_id, planned_qty) values (b, v_id, v_item, v_out, app.convert_qty(v_item, app.uid(l,'unit_id'), app.num(l,'quantity')));
    exception when unique_violation then raise exception 'The same material is listed twice.'; end;
  end loop;
  for e in select * from jsonb_array_elements(coalesce(p->'expenses','[]')) loop
    insert into production_expenses(business_id, batch_id, cost_type, description, amount, created_by) values (b, v_id, app.txt(e,'cost_type'), app.txt(e,'description'), round(app.num(e,'amount'),2), auth.uid());
  end loop;
  perform app.audit(b,'create','production_batches',v_id,'Batch ' || v_no || ' created');
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no));
end $$;

-- Issues materials from the store. items omitted = issue everything planned but not yet issued.
create or replace function public.batch_issue(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage','inventory.adjust'); v_prev jsonb; r production_batches; l jsonb; v_items jsonb; v_item uuid; v_out uuid; v_qty numeric; v_val numeric; v_lines jsonb := '[]'; v_total numeric := 0; v_type text; v_n int := 0;
begin
  v_prev := app.idem(b, p_key, 'batch_issue'); if v_prev is not null then return v_prev; end if;
  r := app.batch_lock(b, app.uid(p,'batch_id'), 'draft','in_progress');
  v_items := coalesce(p->'items', (select jsonb_agg(jsonb_build_object('item_id',item_id,'output_id',output_id,'quantity',planned_qty-issued_qty)) from production_inputs where batch_id = r.id and planned_qty > issued_qty));
  for l in select e from jsonb_array_elements(coalesce(v_items,'[]')) e order by e->>'item_id' loop
    v_item := app.own(b,'items',app.uid(l,'item_id'),'Material'); v_out := app.uid(l,'output_id');
    if v_out is not null and not exists (select 1 from production_outputs where id = v_out and batch_id = r.id) then raise exception 'That product is not part of this batch.'; end if;
    if exists (select 1 from production_outputs where batch_id = r.id and item_id = v_item) then raise exception 'A product cannot be used to make itself.'; end if;
    v_qty := app.convert_qty(v_item, app.uid(l,'unit_id'), app.num(l,'quantity')); select item_type into v_type from items where id = v_item;
    select sum(value) into v_val from app.stock_issue(b, v_item, r.warehouse_id, 'production_issue', v_qty, 'production_batch', r.id, r.production_date, r.batch_number);
    insert into production_inputs(business_id, batch_id, item_id, output_id, planned_qty, issued_qty, total_cost) values (b, r.id, v_item, v_out, v_qty, v_qty, v_val)
      on conflict (batch_id, item_id, output_id) do update set issued_qty = production_inputs.issued_qty + excluded.issued_qty, total_cost = production_inputs.total_cost + excluded.total_cost,
        planned_qty = greatest(production_inputs.planned_qty, production_inputs.issued_qty + excluded.issued_qty);
    v_lines := v_lines || jsonb_build_object('a',app.inv_acc(v_type),'c',v_val); v_total := v_total + v_val; v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'There are no materials left to issue.'; end if;
  perform app.post(b, r.production_date, 'production_issue', 'Materials issued to ' || r.batch_number, 'production_batch', r.id, v_lines || jsonb_build_object('a','1230','d',v_total), 'issue:' || p_key);
  update production_batches set status = 'in_progress', updated_at = now() where id = r.id;
  perform app.audit(b,'issue','production_batches',r.id,v_n || ' material(s) issued to ' || r.batch_number);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

-- Returns unused material to the store at the cost it was issued.
create or replace function public.batch_return(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage','inventory.adjust'); v_prev jsonb; r production_batches; i production_inputs; v_qty numeric; v_val numeric; v_lot uuid; v_type text; v_date date := app.today(b);
begin
  v_prev := app.idem(b, p_key, 'batch_return'); if v_prev is not null then return v_prev; end if;
  r := app.batch_lock(b, app.uid(p,'batch_id'), 'in_progress'); v_qty := round(app.num(p,'quantity'),4);
  select * into i from production_inputs where id = app.uid(p,'input_id') and batch_id = r.id for update;
  if not found then raise exception 'Material was not found on this batch.'; end if;
  if coalesce(v_qty,0) <= 0 or v_qty > i.issued_qty then raise exception 'You can return up to %.', app.qty(i.issued_qty); end if;
  v_val := case when v_qty = i.issued_qty then i.total_cost else round(i.total_cost * v_qty / i.issued_qty, 2) end;
  select item_type into v_type from items where id = i.item_id;
  select lot_id into v_lot from inventory_movements where source_type='production_batch' and source_id = r.id and item_id = i.item_id and movement_type='production_issue' order by id desc limit 1;
  if v_lot is not null and v_qty > (select -sum(quantity) from inventory_movements where source_type='production_batch' and source_id = r.id and item_id = i.item_id and lot_id = v_lot) then
    raise exception 'That is more than was taken from the last batch used. Return a smaller quantity.'; end if;
  perform app.stock_in(b, i.item_id, r.warehouse_id, v_lot, 'production_return', v_qty, v_val, 'production_batch', r.id, v_date, r.batch_number);
  update production_inputs set issued_qty = issued_qty - v_qty, planned_qty = issued_qty - v_qty, total_cost = total_cost - v_val where id = i.id;
  perform app.post(b, v_date, 'production_issue', 'Unused material returned from ' || r.batch_number, 'production_batch', r.id, jsonb_build_array(jsonb_build_object('a',app.inv_acc(v_type),'d',v_val), jsonb_build_object('a','1230','c',v_val)), 'return:' || p_key);
  perform app.audit(b,'return','production_batches',r.id,app.qty(v_qty) || ' returned to store from ' || r.batch_number);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

create or replace function public.batch_expense_add(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; r production_batches; v_id uuid;
begin
  v_prev := app.idem(b, p_key, 'batch_expense_add'); if v_prev is not null then return v_prev; end if;
  r := app.batch_lock(b, app.uid(p,'batch_id'), 'draft','in_progress');
  if coalesce(app.num(p,'amount'),0) <= 0 then raise exception 'Enter the amount.'; end if;
  insert into production_expenses(business_id, batch_id, cost_type, description, amount, created_by)
    values (b, r.id, app.need(p,'cost_type','The type of cost'), app.txt(p,'description'), round(app.num(p,'amount'),2), auth.uid()) returning id into v_id;
  perform app.audit(b,'create','production_batches',r.id,'Cost added to ' || r.batch_number || ': ' || (p->>'cost_type') || ' ' || app.naira(app.num(p,'amount')));
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create or replace function public.batch_expense_remove(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; r production_batches; x production_expenses;
begin
  v_prev := app.idem(b, p_key, 'batch_expense_remove'); if v_prev is not null then return v_prev; end if;
  r := app.batch_lock(b, app.uid(p,'batch_id'), 'draft','in_progress');
  delete from production_expenses where id = app.uid(p,'id') and batch_id = r.id returning * into x;
  if x.id is null then raise exception 'That cost was not found.'; end if;
  perform app.audit(b,'delete','production_batches',r.id,'Cost removed from ' || r.batch_number || ': ' || x.cost_type || ' ' || app.naira(x.amount));
  return app.done(p_key, jsonb_build_object('id', x.id));
end $$;

-- Closes a batch: shares cost across outputs, creates lots, moves WIP to finished goods.
create or replace function app.complete_batch(p_id uuid) returns void
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare r production_batches; o record; s record; n int; k int := 0; v_basis numeric; v_share numeric; v_in numeric; v_out numeric; v_unknown boolean; v_lot uuid;
  c_raw numeric := 0; c_pack numeric := 0; c_lab numeric := 0; c_fuel numeric := 0; c_trans numeric := 0; c_other numeric := 0; c_total numeric;
  d_raw numeric := 0; d_pack numeric := 0; d_lab numeric := 0; d_fuel numeric := 0; d_trans numeric := 0; d_other numeric := 0;
  x_raw numeric; x_pack numeric; x_lab numeric; x_fuel numeric; x_trans numeric; x_other numeric; x_total numeric; v_prev numeric; st businesses; v_exp date;
begin
  select * into r from production_batches where id = p_id for update; select * into st from businesses where id = r.business_id;
  select coalesce(sum(i.total_cost) filter (where it.item_type <> 'packaging'),0), coalesce(sum(i.total_cost) filter (where it.item_type = 'packaging'),0) into c_raw, c_pack
    from production_inputs i join items it on it.id = i.item_id where i.batch_id = r.id;
  select coalesce(sum(amount) filter (where cost_type='labour'),0), coalesce(sum(amount) filter (where cost_type in ('fuel','electricity')),0),
    coalesce(sum(amount) filter (where cost_type='transportation'),0), coalesce(sum(amount) filter (where cost_type='other'),0) into c_lab, c_fuel, c_trans, c_other from production_expenses where batch_id = r.id;
  c_total := c_raw + c_pack + c_lab + c_fuel + c_trans + c_other;
  -- processing costs become part of the product, not an operating expense
  perform app.post(r.business_id, r.production_date, 'production_cost', 'Processing costs on ' || r.batch_number, 'production_batch', r.id,
    jsonb_build_array(jsonb_build_object('a','1230','d',c_lab+c_fuel+c_trans+c_other), jsonb_build_object('a','2200','c',c_lab+c_fuel+c_trans+c_other)), 'batch-cost:' || r.id);
  select sum(app.item_weight(i.item_id, i.issued_qty)) into v_in from production_inputs i join items it on it.id = i.item_id where i.batch_id = r.id and it.item_type in ('raw_material','finished_good');
  select count(*) filter (where actual_qty > 0), bool_or(actual_qty > 0 and app.item_weight(item_id, actual_qty) is null), sum(app.item_weight(item_id, actual_qty)) into n, v_unknown, v_out from production_outputs where batch_id = r.id;
  if n = 0 then
    perform app.post(r.business_id, r.production_date, 'production_loss', 'Batch ' || r.batch_number || ' produced nothing', 'production_batch', r.id, jsonb_build_array(jsonb_build_object('a','5200','d',c_total), jsonb_build_object('a','1230','c',c_total)), 'batch-out:' || r.id);
    v_out := 0;
  else
    select sum(case when r.allocation_method='manual' then coalesce(cost_share_pct,0) when v_unknown then actual_qty else app.item_weight(item_id, actual_qty) end) into v_basis from production_outputs where batch_id = r.id and actual_qty > 0;
    if coalesce(v_basis,0) <= 0 then raise exception 'Enter how the cost should be shared between the products.'; end if;
    for o in select po.*, i.name, i.shelf_life_days, u.code from production_outputs po join items i on i.id = po.item_id join units u on u.id = i.unit_id where po.batch_id = r.id and po.actual_qty > 0 order by po.id loop
      k := k + 1;
      v_share := (case when r.allocation_method='manual' then coalesce(o.cost_share_pct,0) when v_unknown then o.actual_qty else app.item_weight(o.item_id, o.actual_qty) end) / v_basis;
      if k = n then x_raw := c_raw-d_raw; x_pack := c_pack-d_pack; x_lab := c_lab-d_lab; x_fuel := c_fuel-d_fuel; x_trans := c_trans-d_trans; x_other := c_other-d_other;
      else
        select coalesce(sum(i.total_cost) filter (where it.item_type <> 'packaging' and i.output_id = o.id),0) + coalesce(sum(i.total_cost) filter (where it.item_type <> 'packaging' and i.output_id is null),0) * v_share as raw,
               coalesce(sum(i.total_cost) filter (where it.item_type = 'packaging' and i.output_id = o.id),0) + coalesce(sum(i.total_cost) filter (where it.item_type = 'packaging' and i.output_id is null),0) * v_share as pack
          into s from production_inputs i join items it on it.id = i.item_id where i.batch_id = r.id;
        x_raw := round(s.raw,2); x_pack := round(s.pack,2); x_lab := round(c_lab*v_share,2); x_fuel := round(c_fuel*v_share,2); x_trans := round(c_trans*v_share,2); x_other := round(c_other*v_share,2);
        d_raw := d_raw+x_raw; d_pack := d_pack+x_pack; d_lab := d_lab+x_lab; d_fuel := d_fuel+x_fuel; d_trans := d_trans+x_trans; d_other := d_other+x_other;
      end if;
      x_total := x_raw+x_pack+x_lab+x_fuel+x_trans+x_other; v_exp := coalesce(o.expiry_date, r.production_date + o.shelf_life_days);
      select unit_cost into v_prev from product_cost_records where item_id = o.item_id and not is_void order by created_at desc limit 1;
      insert into inventory_lots(business_id, item_id, lot_number, batch_id, production_date, expiry_date, quantity_produced, unit_cost)
        values (r.business_id, o.item_id, r.batch_number, r.id, r.production_date, v_exp, o.actual_qty, round(x_total/o.actual_qty,4)) returning id into v_lot;
      perform app.stock_in(r.business_id, o.item_id, r.warehouse_id, v_lot, 'production_output', o.actual_qty, x_total, 'production_batch', r.id, r.production_date, r.batch_number);
      update production_outputs set total_cost = x_total, unit_cost = round(x_total/o.actual_qty,4), expiry_date = v_exp where id = o.id;
      insert into product_cost_records(business_id, item_id, batch_id, lot_id, cost_date, quantity, raw_materials, labour, fuel_electricity, transportation, other, packaging, total, unit_production_cost, unit_packaging_cost, unit_cost)
        values (r.business_id, o.item_id, r.id, v_lot, r.production_date, o.actual_qty, x_raw, x_lab, x_fuel, x_trans, x_other, x_pack, x_total, round((x_total-x_pack)/o.actual_qty,4), round(x_pack/o.actual_qty,4), round(x_total/o.actual_qty,4));
      if v_prev > 0 and round(x_total/o.actual_qty,4) > v_prev * (1 + st.cost_increase_threshold_pct/100) then
        update items set price_review_needed = true where id = o.item_id;
        perform app.notify(r.business_id,'pricing.manage','cost_increase','Cost of ' || o.name || ' went up', 'From ' || app.naira(v_prev) || ' to ' || app.naira(x_total/o.actual_qty) || ' per ' || o.code || '. Review the selling price.', '/costing/' || o.item_id, 'cost:' || o.item_id);
      end if;
    end loop;
    perform app.post(r.business_id, r.production_date, 'production_output', 'Batch ' || r.batch_number || ' to finished goods', 'production_batch', r.id, jsonb_build_array(jsonb_build_object('a','1220','d',c_total), jsonb_build_object('a','1230','c',c_total)), 'batch-out:' || r.id);
  end if;
  update production_batches set status='approved', approved_by = auth.uid(), approved_at = now(), updated_at = now(), input_weight_kg = v_in, output_weight_kg = case when v_unknown then null else v_out end,
    yield_pct = case when v_in > 0 and not coalesce(v_unknown,false) then round(v_out/v_in*100,2) end, loss_kg = case when v_in > 0 and not coalesce(v_unknown,false) then v_in - v_out end,
    material_cost = c_raw, packaging_cost = c_pack, labour_cost = c_lab, overhead_cost = c_fuel+c_trans+c_other, total_cost = c_total where id = r.id returning * into r;
  perform app.audit(r.business_id,'approve','production_batches',r.id,'Batch ' || r.batch_number || ' completed. Total cost ' || app.naira(c_total));
  perform app.notify(r.business_id,'production.view','production_completed','Batch ' || r.batch_number || ' completed',
    (select string_agg(app.qty(po.actual_qty) || ' ' || u.code || ' ' || i.name, ', ') from production_outputs po join items i on i.id=po.item_id join units u on u.id=i.unit_id where po.batch_id=r.id and po.actual_qty > 0), '/production/' || r.id);
  if r.loss_kg > 0 and v_in > 0 and r.loss_kg/v_in*100 > st.wastage_threshold_pct then
    perform app.notify(r.business_id,'production.approve','high_wastage','High loss on batch ' || r.batch_number, app.qty(round(r.loss_kg/v_in*100,1)) || '% of the material was lost. The limit is ' || app.qty(st.wastage_threshold_pct) || '%.', '/production/' || r.id);
  end if;
end $$;

create or replace function public.batch_submit(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; r production_batches; l jsonb; v_auto boolean; v_in numeric; e jsonb;
begin
  v_prev := app.idem(b, p_key, 'batch_submit'); if v_prev is not null then return v_prev; end if;
  r := app.batch_lock(b, app.uid(p,'batch_id'), 'in_progress');
  for l in select * from jsonb_array_elements(coalesce(p->'outputs','[]')) loop
    update production_outputs set actual_qty = round(app.num(l,'actual_qty'),4), expiry_date = nullif(l->>'expiry_date','')::date, cost_share_pct = coalesce(app.num(l,'cost_share_pct'),cost_share_pct)
      where id = app.uid(l,'id') and batch_id = r.id;
  end loop;
  for e in select * from jsonb_array_elements(coalesce(p->'expenses','[]')) loop
    insert into production_expenses(business_id, batch_id, cost_type, description, amount, created_by) values (b, r.id, app.txt(e,'cost_type'), app.txt(e,'description'), round(app.num(e,'amount'),2), auth.uid());
  end loop;
  if exists (select 1 from production_outputs where batch_id = r.id and actual_qty is null) then raise exception 'Enter the finished quantity for every product. Use 0 if none was made.'; end if;
  if not exists (select 1 from production_inputs where batch_id = r.id and issued_qty > 0) then raise exception 'Issue the materials before submitting.'; end if;
  select sum(app.item_weight(i.item_id, i.issued_qty)) into v_in from production_inputs i join items it on it.id = i.item_id where i.batch_id = r.id and it.item_type <> 'packaging';
  if coalesce(app.num(p,'wastage_kg'),0) > coalesce(v_in, 1e12) then raise exception 'Wastage cannot be more than the material used.'; end if;
  update production_batches set status='submitted', submitted_at = now(), wastage_kg = coalesce(app.num(p,'wastage_kg'),0), wastage_reason = app.txt(p,'wastage_reason'), review_note = null, updated_at = now() where id = r.id;
  perform app.attach(b,'production_batch',r.id,p);
  perform app.audit(b,'submit','production_batches',r.id,'Production report submitted for ' || r.batch_number);
  v_auto := app.is_owner() or not (select require_production_approval from businesses where id = b);
  if v_auto then perform app.complete_batch(r.id);
  else perform app.notify(b,'production.approve','pending_approval','Batch ' || r.batch_number || ' needs approval', 'The production report is ready to review.', '/production/' || r.id); end if;
  return app.done(p_key, jsonb_build_object('id', r.id, 'status', case when v_auto then 'approved' else 'submitted' end));
end $$;

create or replace function public.batch_decide(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.approve'); v_prev jsonb; r production_batches;
begin
  v_prev := app.idem(b, p_key, 'batch_decide'); if v_prev is not null then return v_prev; end if;
  r := app.batch_lock(b, app.uid(p,'id'), 'submitted');
  if auth.uid() in (r.created_by, r.supervisor_id) and not app.is_owner() then raise exception 'You cannot approve your own production report.'; end if;
  if (p->>'approve')::boolean then perform app.complete_batch(r.id);
  else
    update production_batches set status='in_progress', review_note = app.need(p,'note','A reason'), updated_at = now() where id = r.id;
    perform app.audit(b,'reject','production_batches',r.id,'Batch ' || r.batch_number || ' sent back: ' || (p->>'note'));
  end if;
  perform app.notify(b,null,'pending_approval','Batch ' || r.batch_number || case when (p->>'approve')::boolean then ' was approved' else ' was sent back' end, app.txt(p,'note'), '/production/' || r.id, null, r.supervisor_id);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

-- Cancels an unfinished batch (materials go back) or reverses a completed one whose output is untouched.
create or replace function public.batch_cancel(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage','production.approve'); v_prev jsonb; r production_batches; m record; v_reason text := app.need(p,'reason','A reason'); t record; v_today date := app.today(b); v_done boolean; v_net record;
begin
  v_prev := app.idem(b, p_key, 'batch_cancel'); if v_prev is not null then return v_prev; end if;
  r := app.batch_lock(b, app.uid(p,'id'), 'draft','in_progress','submitted','approved'); v_done := r.status = 'approved';
  if v_done and not app.has_perm('production.approve') then raise exception 'Only an approver can reverse a completed batch.' using errcode='42501'; end if;
  if v_done then
    for m in select * from inventory_movements where source_type='production_batch' and source_id=r.id and movement_type='production_output' loop
      if coalesce((select quantity from inventory_balances where item_id=m.item_id and warehouse_id=m.warehouse_id and lot_id=m.lot_id),0) < m.quantity then
        raise exception 'Some of batch % has already been used or sold, so it cannot be reversed.', r.batch_number; end if;
      perform app.stock_out(b, m.item_id, m.warehouse_id, m.lot_id, 'production_reversal', m.quantity, 'production_batch', r.id, v_today, v_reason);
    end loop;
    update product_cost_records set is_void = true where batch_id = r.id;
  end if;
  -- net material still charged to the batch goes back at issue cost
  for v_net in select item_id, warehouse_id, lot_id, -sum(quantity) as q, -sum(value) as v from inventory_movements
      where source_type='production_batch' and source_id=r.id and movement_type in ('production_issue','production_return') group by 1,2,3 having -sum(quantity) > 0 order by item_id loop
    perform app.stock_in(b, v_net.item_id, v_net.warehouse_id, v_net.lot_id, 'production_return', v_net.q, v_net.v, 'production_batch', r.id, v_today, v_reason);
  end loop;
  for t in select id from financial_transactions ft where source_type='production_batch' and source_id=r.id and reversal_of is null and not exists (select 1 from financial_transactions x where x.reversal_of=ft.id) order by txn_no loop
    perform app.reverse_txn(t.id, v_reason); end loop;
  update production_batches set status = case when v_done then 'reversed' else 'cancelled' end, review_note = v_reason, updated_at = now() where id = r.id;
  perform app.audit(b, case when v_done then 'reverse' else 'cancel' end,'production_batches',r.id,'Batch ' || r.batch_number || case when v_done then ' reversed: ' else ' cancelled: ' end || v_reason);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

-- ===== 20260101000400_commercial.sql =====
-- =====================================================================
-- 4. Commercial & finance: pricing, sales, invoicing, expenses, assets
--
-- Revenue rule: revenue and cost of goods sold are both recognised when
-- goods are dispatched. Issuing an invoice creates the receivable against
-- 2150 "Invoiced, not yet delivered"; dispatch releases it to revenue.
-- =====================================================================

-- ---------- Pricing (the only place selling prices are computed) ----------
create or replace function public.suggest_price(p_cost numeric, p_method text, p_pct numeric) returns numeric
language plpgsql immutable set search_path = '' as $$
begin
  if p_cost is null or p_cost < 0 or p_pct is null or p_pct < 0 then raise exception 'Enter a valid cost and percentage.'; end if;
  if p_method = 'markup' then return round(p_cost * (1 + p_pct / 100), 2);
  elsif p_method = 'margin' then
    if p_pct >= 100 then raise exception 'Margin must be less than 100%%.'; end if;
    return round(p_cost / (1 - p_pct / 100), 2);
  end if;
  raise exception 'Unknown pricing method.';
end $$;

create or replace function public.price_save(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('pricing.manage'); v_prev jsonb; v_item uuid; v_list uuid; v_cost numeric := 0; c jsonb; v_m text := app.need(p,'method','The pricing method'); v_sug numeric; v_price numeric; v_id uuid; v_old numeric; v_name text;
begin
  v_prev := app.idem(b, p_key, 'price_save'); if v_prev is not null then return v_prev; end if;
  v_item := app.own(b,'items',app.uid(p,'item_id'),'Product'); v_list := app.own(b,'price_lists',app.uid(p,'price_list_id'),'Price list');
  select name into v_name from items where id = v_item;
  for c in select * from jsonb_array_elements(coalesce(p->'components','[]')) loop
    if coalesce(app.num(c,'amount'),0) < 0 then raise exception 'Cost components cannot be negative.'; end if;
    v_cost := v_cost + coalesce(app.num(c,'amount'),0);
  end loop;
  if v_m in ('markup','margin') then v_sug := public.suggest_price(v_cost, v_m, app.num(p,'pct')); end if;
  v_price := round(coalesce(app.num(p,'price'), v_sug), 2);
  if coalesce(v_price,0) <= 0 then raise exception 'The selling price must be more than zero.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('price:' || v_item || v_list, 0));
  update product_prices set effective_to = now() where item_id = v_item and price_list_id = v_list and effective_to is null returning price into v_old;
  insert into product_prices(business_id, item_id, price_list_id, price, method, method_pct, suggested_price, unit_cost, components, note, created_by)
    values (b, v_item, v_list, v_price, case when v_sug is null or v_price <> v_sug then 'manual' else v_m end, app.num(p,'pct'), v_sug, round(v_cost,4), coalesce(p->'components','[]'), app.txt(p,'note'), auth.uid()) returning id into v_id;
  update items set price_review_needed = false where id = v_item;
  perform app.audit(b,'price','items',v_item,'Price of ' || v_name || ' (' || (select name from price_lists where id=v_list) || ') set to ' || app.naira(v_price) || coalesce(' from ' || app.naira(v_old),''));
  return app.done(p_key, jsonb_build_object('id', v_id, 'price', v_price));
end $$;

create or replace function app.current_price(p_item uuid, p_channel text) returns numeric
language sql stable security definer set search_path = '' as $$
  select pp.price from public.product_prices pp join public.price_lists pl on pl.id = pp.price_list_id where pp.item_id = p_item and pl.key = p_channel and pp.effective_to is null
$$;

-- ---------- Order maths shared by quotations and orders ----------
create or replace function app.price_lines(b uuid, p jsonb, out lines jsonb, out subtotal numeric, out line_discount numeric, out order_discount numeric, out delivery numeric, out total numeric)
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare l jsonb; v_item uuid; v_price numeric; v_saved numeric; v_qty numeric; v_gross numeric; v_disc numeric; v_can boolean := app.has_perm('sales.discount'); n int; v_share numeric; v_given numeric := 0; v_cum numeric := 0; v_out jsonb := '[]'; v_name text; r record;
begin
  lines := '[]'; subtotal := 0; line_discount := 0; n := coalesce(jsonb_array_length(p->'items'),0);
  if n = 0 then raise exception 'Add at least one product.'; end if;
  order_discount := round(coalesce(app.num(p,'order_discount'),0),2); delivery := round(coalesce(app.num(p,'delivery_charge'),0),2);
  if order_discount < 0 or delivery < 0 then raise exception 'Discount and delivery cannot be negative.'; end if;
  for l in select * from jsonb_array_elements(p->'items') loop
    v_item := app.own(b,'items',app.uid(l,'item_id'),'Product'); select name, item_type, is_active into r from items where id = v_item; v_name := r.name;
    if r.item_type <> 'finished_good' or not r.is_active then raise exception '% is not a product you can sell.', v_name; end if;
    v_qty := round(app.num(l,'quantity'),4); if coalesce(v_qty,0) <= 0 then raise exception 'Enter a quantity for %.', v_name; end if;
    v_saved := app.current_price(v_item, p->>'channel'); v_price := round(coalesce(app.num(l,'unit_price'), v_saved),2);
    if v_price is null then raise exception 'No % price is set for %. Set it in Pricing first.', p->>'channel', v_name; end if;
    if v_price < 0 then raise exception 'Price cannot be negative.'; end if;
    v_disc := round(coalesce(app.num(l,'discount'),0),2); v_gross := round(v_qty * v_price, 2);
    if v_disc < 0 or v_disc > v_gross then raise exception 'The discount on % is not valid.', v_name; end if;
    if not v_can and (v_price is distinct from v_saved or v_disc > 0 or order_discount > 0) then raise exception 'You do not have permission to change prices or give discounts.' using errcode='42501'; end if;
    subtotal := subtotal + v_gross; line_discount := line_discount + v_disc;
    v_out := v_out || jsonb_build_object('item_id',v_item,'name',v_name,'quantity',v_qty,'unit_price',v_price,'gross',v_gross,'discount',v_disc);
  end loop;
  if order_discount > subtotal - line_discount then raise exception 'The order discount is more than the order value.'; end if;
  for l in select * from jsonb_array_elements(v_out) loop
    v_gross := (l->>'gross')::numeric - (l->>'discount')::numeric;
    -- cumulative rounding keeps the shares adding up to the order discount exactly
    v_cum := v_cum + v_gross; v_share := case when subtotal = line_discount then 0 else round(order_discount * v_cum / (subtotal - line_discount),2) - v_given end; v_given := v_given + v_share;
    lines := lines || (l || jsonb_build_object('share',v_share,'net',v_gross - v_share));
  end loop;
  total := subtotal - line_discount - order_discount + delivery;
end $$;

create or replace function app.insert_order(b uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare t record; v_id uuid; v_no text; c customers; l jsonb; v_wh uuid;
begin
  perform app.own(b,'customers',app.uid(p,'customer_id'),'Customer'); select * into c from customers where id = app.uid(p,'customer_id');
  if app.txt(p,'channel') is null then p := p || jsonb_build_object('channel', case when c.category in ('wholesale','distributor','international') then c.category else 'retail' end); end if;
  select * into t from app.price_lines(b, p); v_no := app.next_no(b,'order');
  v_wh := coalesce(app.uid(p,'warehouse_id'), (select id from warehouses where business_id = b and is_default)); perform app.own(b,'warehouses',v_wh,'Store');
  insert into sales_orders(business_id, order_no, customer_id, channel, order_date, warehouse_id, subtotal, line_discount, order_discount, delivery_charge, total_amount,
      delivery_name, delivery_phone, delivery_address, delivery_state, delivery_country, delivery_note, expected_delivery, display_currency, display_rate, notes, created_by)
    values (b, v_no, c.id, p->>'channel', app.dt(b,p,'order_date'), v_wh, t.subtotal, t.line_discount, t.order_discount, t.delivery, t.total,
      coalesce(app.txt(p,'delivery_name'),c.full_name), coalesce(app.txt(p,'delivery_phone'),c.phone), coalesce(app.txt(p,'delivery_address'),c.address), coalesce(app.txt(p,'delivery_state'),c.state), coalesce(app.txt(p,'delivery_country'),c.country),
      app.txt(p,'delivery_note'), nullif(p->>'expected_delivery','')::date, app.txt(p,'display_currency'), app.num(p,'display_rate'), app.txt(p,'notes'), auth.uid()) returning id into v_id;
  for l in select * from jsonb_array_elements(t.lines) loop
    insert into sales_order_items(business_id, order_id, item_id, quantity, unit_price, gross, discount, order_discount_share, net)
      values (b, v_id, (l->>'item_id')::uuid, (l->>'quantity')::numeric, (l->>'unit_price')::numeric, (l->>'gross')::numeric, (l->>'discount')::numeric, (l->>'share')::numeric, (l->>'net')::numeric);
  end loop;
  perform app.audit(b,'create','sales_orders',v_id,'Order ' || v_no || ' for ' || c.full_name || ', ' || app.naira(t.total));
  perform app.notify(b,'sales.view','new_order','New order ' || v_no, c.full_name || ', ' || app.naira(t.total), '/orders/' || v_id);
  return v_id;
end $$;

create or replace function public.order_create(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('sales.manage'); v_prev jsonb; v_id uuid;
begin
  v_prev := app.idem(b, p_key, 'order_create'); if v_prev is not null then return v_prev; end if;
  v_id := app.insert_order(b, p);
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', (select order_no from sales_orders where id = v_id)));
end $$;

create or replace function app.order_lock(b uuid, p_id uuid, variadic p_status text[]) returns sales_orders
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare r sales_orders;
begin
  select * into r from sales_orders where id = p_id and business_id = b for update;
  if not found then raise exception 'Order was not found.'; end if;
  if not r.status = any(p_status) then raise exception 'Order % is %, so this cannot be done.', r.order_no, replace(r.status,'_',' '); end if;
  return r;
end $$;

-- Reserves whatever is free for every undelivered line. Returns the quantity still short.
create or replace function app.reserve_order(p_order uuid) returns numeric
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare s record; v_wh uuid; v_free numeric; v_need numeric; v_take numeric; v_short numeric := 0;
begin
  select warehouse_id into v_wh from sales_orders where id = p_order;
  for s in select * from sales_order_items where order_id = p_order order by item_id, id for update loop
    v_need := s.quantity - s.fulfilled_qty - s.cancelled_qty - s.reserved_qty; continue when v_need <= 0;
    perform app.lock_item(s.item_id);
    select coalesce(sum(ib.quantity),0) - app.reserved(s.item_id, v_wh) into v_free from inventory_balances ib left join inventory_lots l on l.id = ib.lot_id
      where ib.item_id = s.item_id and ib.warehouse_id = v_wh and (l.expiry_date is null or l.expiry_date >= app.today(s.business_id));
    v_take := greatest(least(v_need, v_free),0); v_short := v_short + v_need - v_take;
    if v_take > 0 then update sales_order_items set reserved_qty = reserved_qty + v_take where id = s.id; perform app.low_stock_check(s.business_id, s.item_id); end if;
  end loop;
  return v_short;
end $$;

create or replace function public.order_confirm(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('sales.manage'); v_prev jsonb; r sales_orders; v_short numeric;
begin
  v_prev := app.idem(b, p_key, 'order_confirm'); if v_prev is not null then return v_prev; end if;
  r := app.order_lock(b, app.uid(p,'id'), 'new','confirmed','processing','ready','partially_dispatched');
  v_short := app.reserve_order(r.id);
  if r.status = 'new' then update sales_orders set status = 'confirmed', updated_at = now() where id = r.id;
    perform app.notify(b,'sales.dispatch','new_order','Order ' || r.order_no || ' confirmed', 'Prepare it for dispatch.', '/orders/' || r.id); end if;
  perform app.audit(b,'confirm','sales_orders',r.id,'Order ' || r.order_no || case when r.status='new' then ' confirmed' else ' stock reserved' end || case when v_short > 0 then ', short by ' || app.qty(v_short) else '' end);
  return app.done(p_key, jsonb_build_object('id', r.id, 'short', v_short));
end $$;

create or replace function public.order_status(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('sales.manage','sales.dispatch'); v_prev jsonb; r sales_orders; v_to text := p->>'status';
begin
  v_prev := app.idem(b, p_key, 'order_status'); if v_prev is not null then return v_prev; end if;
  if v_to = 'processing' then r := app.order_lock(b, app.uid(p,'id'), 'confirmed');
  elsif v_to = 'ready' then r := app.order_lock(b, app.uid(p,'id'), 'confirmed','processing');
  elsif v_to = 'delivered' then r := app.order_lock(b, app.uid(p,'id'), 'dispatched');
  else raise exception 'Unknown order stage.'; end if;
  update sales_orders set status = v_to, delivered_at = case when v_to = 'delivered' then now() end, updated_at = now() where id = r.id;
  perform app.audit(b,'update','sales_orders',r.id,'Order ' || r.order_no || ' marked ' || v_to);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

create or replace function public.order_dispatch(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('sales.dispatch'); v_prev jsonb; r sales_orders; v_id uuid; v_no text; v_date date; l jsonb; s sales_order_items; q numeric; v_items jsonb; x record; f0 numeric; f1 numeric;
  v_cogs numeric := 0; v_gross numeric := 0; v_net numeric := 0; v_deliv numeric := 0; v_n int := 0;
begin
  v_prev := app.idem(b, p_key, 'order_dispatch'); if v_prev is not null then return v_prev; end if;
  r := app.order_lock(b, app.uid(p,'id'), 'confirmed','processing','ready','partially_dispatched');
  v_date := app.dt(b,p,'dispatch_date'); if v_date < r.order_date then raise exception 'The dispatch date is before the order date.'; end if;
  v_no := app.next_no(b,'delivery');
  insert into sales_deliveries(business_id, delivery_no, order_id, dispatch_date, driver, vehicle, tracking_no, note, created_by)
    values (b, v_no, r.id, v_date, app.txt(p,'driver'), app.txt(p,'vehicle'), app.txt(p,'tracking_no'), app.txt(p,'note'), auth.uid()) returning id into v_id;
  v_items := coalesce(p->'items', (select jsonb_agg(jsonb_build_object('order_item_id',id,'quantity',quantity-fulfilled_qty-cancelled_qty)) from sales_order_items where order_id = r.id and quantity > fulfilled_qty + cancelled_qty));
  for l in select e from jsonb_array_elements(coalesce(v_items,'[]')) e order by (select item_id from sales_order_items where id = (e->>'order_item_id')::uuid) loop
    q := round(coalesce(app.num(l,'quantity'),0),4); continue when q = 0; if q < 0 then raise exception 'Quantity cannot be negative.'; end if;
    select * into s from sales_order_items where id = app.uid(l,'order_item_id') and order_id = r.id for update;
    if not found then raise exception 'That product is not on this order.'; end if;
    if s.fulfilled_qty + s.cancelled_qty + q > s.quantity then raise exception 'You are dispatching more than was ordered.'; end if;
    -- this order's own reservation is released first, so it can use the stock held for it
    update sales_order_items set reserved_qty = greatest(reserved_qty - q, 0), fulfilled_qty = fulfilled_qty + q where id = s.id;
    for x in select * from app.stock_issue(b, s.item_id, r.warehouse_id, 'sale_dispatch', q, 'sales_delivery', v_id, v_date, v_no) loop
      insert into sales_delivery_items(delivery_id, order_item_id, item_id, lot_id, quantity, cost) values (v_id, s.id, s.item_id, x.lot_id, x.quantity, x.value);
      v_cogs := v_cogs + x.value;
    end loop;
    f0 := s.fulfilled_qty / s.quantity; f1 := (s.fulfilled_qty + q) / s.quantity;
    v_gross := v_gross + round(s.gross*f1,2) - round(s.gross*f0,2); v_net := v_net + round(s.net*f1,2) - round(s.net*f0,2); v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Enter the quantity to dispatch.'; end if;
  if not r.delivery_recognised then v_deliv := r.delivery_charge; end if;
  update sales_deliveries set cogs = v_cogs, revenue = v_net + v_deliv where id = v_id;
  perform app.post(b, v_date, 'sale', 'Goods dispatched ' || v_no || ' for ' || r.order_no, 'sales_delivery', v_id, jsonb_build_array(
    jsonb_build_object('a','2150','d',v_net+v_deliv), jsonb_build_object('a','4100','d',v_gross-v_net), jsonb_build_object('a','4000','c',v_gross), jsonb_build_object('a','4010','c',v_deliv)), 'sale:' || v_id);
  perform app.post(b, v_date, 'cogs', 'Cost of goods on ' || v_no, 'sales_delivery', v_id, jsonb_build_array(jsonb_build_object('a','5000','d',v_cogs), jsonb_build_object('a','1220','c',v_cogs)), 'cogs:' || v_id);
  update sales_orders set delivery_recognised = true, updated_at = now(), status = case when exists (select 1 from sales_order_items where order_id = r.id and fulfilled_qty + cancelled_qty < quantity) then 'partially_dispatched' else 'dispatched' end where id = r.id;
  perform app.audit(b,'dispatch','sales_orders',r.id,'Order ' || r.order_no || ' dispatched on ' || v_no);
  perform app.notify(b,null,'new_order','Order ' || r.order_no || ' dispatched', 'Delivery note ' || v_no, '/orders/' || r.id, null, r.created_by) where r.created_by <> auth.uid();
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no));
end $$;

-- ---------- Invoice internals ----------
create or replace function app.invoice_refresh(p_id uuid) returns void
language sql security definer set search_path = '' as $$
  update public.invoices i set amount_paid = a.paid, status = case when i.status in ('draft','cancelled') then i.status
      when a.paid + i.credited_amount >= i.total_amount then 'paid' when a.paid > 0 then 'partially_paid' else 'sent' end
  from (select coalesce(sum(amount),0) as paid from public.payment_allocations where invoice_id = p_id) a where i.id = p_id
$$;

-- Moves customer credit held on payments onto an invoice.
create or replace function app.apply_credit(p_invoice uuid, p_order_only boolean) returns numeric
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare i invoices; y record; v_take numeric; v_sum numeric := 0; v_due numeric;
begin
  select * into i from invoices where id = p_invoice for update; v_due := i.total_amount - i.credited_amount - i.amount_paid;
  for y in select * from customer_payments where customer_id = i.customer_id and voided_at is null and unallocated_amount > 0 and (not p_order_only or order_id = i.order_id) order by payment_date, created_at for update loop
    exit when v_due <= 0; v_take := least(v_due, y.unallocated_amount);
    insert into payment_allocations(payment_id, invoice_id, amount) values (y.id, i.id, v_take) on conflict (payment_id, invoice_id) do update set amount = payment_allocations.amount + excluded.amount;
    update customer_payments set unallocated_amount = unallocated_amount - v_take where id = y.id; v_due := v_due - v_take; v_sum := v_sum + v_take;
  end loop;
  if v_sum > 0 then
    perform app.post(i.business_id, app.today(i.business_id), 'credit_applied', 'Customer credit applied to ' || i.invoice_no, 'invoice', i.id, jsonb_build_array(jsonb_build_object('a','2100','d',v_sum), jsonb_build_object('a','1100','c',v_sum)), 'credit:' || gen_random_uuid());
    perform app.invoice_refresh(i.id);
  end if;
  return v_sum;
end $$;

-- Takes money back off an invoice and holds it as customer credit.
create or replace function app.release_paid(p_invoice uuid, p_amount numeric) returns void
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare a record; v_left numeric := p_amount; v_take numeric; i invoices;
begin
  if p_amount <= 0 then return; end if; select * into i from invoices where id = p_invoice;
  for a in select * from payment_allocations where invoice_id = p_invoice and amount > 0 order by created_at desc for update loop
    exit when v_left <= 0; v_take := least(v_left, a.amount);
    update payment_allocations set amount = amount - v_take where id = a.id; update customer_payments set unallocated_amount = unallocated_amount + v_take where id = a.payment_id; v_left := v_left - v_take;
  end loop;
  perform app.post(i.business_id, app.today(i.business_id), 'credit_applied', 'Payment on ' || i.invoice_no || ' held as customer credit', 'invoice', i.id, jsonb_build_array(jsonb_build_object('a','1100','d',p_amount), jsonb_build_object('a','2100','c',p_amount)), 'release:' || gen_random_uuid());
  perform app.invoice_refresh(p_invoice);
end $$;

create or replace function app.make_invoice(b uuid, p_order uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare o sales_orders; v_id uuid; v_no text; s businesses; v_date date := app.dt(b,p,'invoice_date'); v_due date;
begin
  select * into o from sales_orders where id = p_order and business_id = b for update;
  if not found then raise exception 'Order was not found.'; end if;
  if o.status in ('cancelled') then raise exception 'A cancelled order cannot be invoiced.'; end if;
  if exists (select 1 from invoices where order_id = o.id and status <> 'cancelled') then raise exception 'Order % already has an invoice.', o.order_no; end if;
  select * into s from businesses where id = b; v_due := coalesce(nullif(p->>'due_date','')::date, v_date + s.invoice_terms_days);
  if v_due < v_date then raise exception 'The due date is before the invoice date.'; end if;
  v_no := app.next_no(b,'invoice');
  insert into invoices(business_id, invoice_no, order_id, customer_id, invoice_date, due_date, subtotal, discount, delivery_charge, adjustment, total_amount, display_currency, display_rate, notes, created_by)
    values (b, v_no, o.id, o.customer_id, v_date, v_due, o.subtotal, o.line_discount + o.order_discount, o.delivery_charge, o.adjusted_amount, o.total_amount - o.adjusted_amount, o.display_currency, o.display_rate, coalesce(app.txt(p,'notes'), s.invoice_notes), auth.uid()) returning id into v_id;
  insert into invoice_items(invoice_id, item_id, description, unit_code, quantity, unit_price, discount, line_total)
    select v_id, i.id, i.name, u.code, x.quantity, x.unit_price, x.discount, x.gross - x.discount from sales_order_items x join items i on i.id = x.item_id join units u on u.id = i.unit_id where x.order_id = o.id;
  perform app.audit(b,'create','invoices',v_id,'Invoice ' || v_no || ' created for ' || o.order_no);
  return v_id;
end $$;

create or replace function app.issue_invoice(p_id uuid) returns void
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare i invoices;
begin
  select * into i from invoices where id = p_id for update;
  if i.status <> 'draft' then raise exception 'Invoice % has already been sent.', i.invoice_no; end if;
  perform app.post(i.business_id, i.invoice_date, 'invoice', 'Invoice ' || i.invoice_no, 'invoice', i.id, jsonb_build_array(jsonb_build_object('a','1100','d',i.total_amount), jsonb_build_object('a','2150','c',i.total_amount)), 'inv:' || i.id);
  update invoices set status = 'sent', issued_at = now() where id = i.id; perform app.invoice_refresh(i.id);
  perform app.apply_credit(i.id, true);
  perform app.audit(i.business_id,'issue','invoices',i.id,'Invoice ' || i.invoice_no || ' issued for ' || app.naira(i.total_amount));
end $$;

-- From an order (order_id) or directly (customer + items, which records the order too).
create or replace function public.invoice_create(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('invoices.manage'); v_prev jsonb; v_order uuid := app.uid(p,'order_id'); v_id uuid;
begin
  v_prev := app.idem(b, p_key, 'invoice_create'); if v_prev is not null then return v_prev; end if;
  if v_order is null then
    perform app.guard('sales.manage'); v_order := app.insert_order(b, p || jsonb_build_object('order_date', coalesce(p->>'invoice_date','')));
    perform app.reserve_order(v_order); update sales_orders set status = 'confirmed' where id = v_order;
  end if;
  v_id := app.make_invoice(b, v_order, p);
  if coalesce((p->>'issue')::boolean, false) then perform app.issue_invoice(v_id); end if;
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', (select invoice_no from invoices where id = v_id)));
end $$;

create or replace function public.invoice_issue(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('invoices.manage'); v_prev jsonb;
begin
  v_prev := app.idem(b, p_key, 'invoice_issue'); if v_prev is not null then return v_prev; end if;
  perform app.issue_invoice(app.own(b,'invoices',app.uid(p,'id'),'Invoice'));
  return app.done(p_key, jsonb_build_object('id', app.uid(p,'id')));
end $$;

create or replace function app.cancel_invoice(p_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare i invoices; v_open numeric;
begin
  select * into i from invoices where id = p_id for update;
  if i.status = 'cancelled' then raise exception 'Invoice % is already cancelled.', i.invoice_no; end if;
  if i.status <> 'draft' then
    perform app.release_paid(i.id, i.amount_paid); v_open := i.total_amount - i.credited_amount;
    perform app.post(i.business_id, app.today(i.business_id), 'invoice', 'Invoice ' || i.invoice_no || ' cancelled: ' || p_reason, 'invoice', i.id, jsonb_build_array(jsonb_build_object('a','2150','d',v_open), jsonb_build_object('a','1100','c',v_open)), 'inv-cancel:' || i.id);
  end if;
  update invoices set status='cancelled', cancelled_at = now(), cancel_reason = p_reason where id = i.id;
  perform app.audit(i.business_id,'cancel','invoices',i.id,'Invoice ' || i.invoice_no || ' cancelled: ' || p_reason);
end $$;

create or replace function public.invoice_cancel(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('invoices.manage'); v_prev jsonb;
begin
  v_prev := app.idem(b, p_key, 'invoice_cancel'); if v_prev is not null then return v_prev; end if;
  perform app.cancel_invoice(app.own(b,'invoices',app.uid(p,'id'),'Invoice'), app.need(p,'reason','A reason'));
  return app.done(p_key, jsonb_build_object('id', app.uid(p,'id')));
end $$;

create or replace function public.invoice_apply_credit(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('payments.receive'); v_prev jsonb; v numeric; i invoices;
begin
  v_prev := app.idem(b, p_key, 'invoice_apply_credit'); if v_prev is not null then return v_prev; end if;
  select * into i from invoices where id = app.uid(p,'id') and business_id = b;
  if not found or i.status not in ('sent','partially_paid') then raise exception 'Credit can only be used on an unpaid invoice.'; end if;
  v := app.apply_credit(i.id, false); if v = 0 then raise exception 'This customer has no credit to use.'; end if;
  perform app.audit(b,'pay','invoices',i.id,app.naira(v) || ' customer credit used on ' || i.invoice_no);
  return app.done(p_key, jsonb_build_object('id', i.id, 'amount', v));
end $$;

-- ---------- Credit notes: returns, short-closing, cancelling ----------
create or replace function app.credit_order(b uuid, o sales_orders, p_kind text, p_amount numeric, p_date date, p_reason text) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare i invoices; v_id uuid; v_no text; v_over numeric; v_from text := case p_kind when 'return' then '4200' else '2150' end;
begin
  select * into i from invoices where order_id = o.id and status not in ('cancelled') for update;
  update sales_orders set adjusted_amount = adjusted_amount + p_amount where id = o.id;
  v_no := app.next_no(b,'credit');
  insert into credit_notes(business_id, credit_no, order_id, invoice_id, customer_id, kind, amount, credit_date, reason, created_by)
    values (b, v_no, o.id, i.id, o.customer_id, p_kind, p_amount, p_date, p_reason, auth.uid()) returning id into v_id;
  if i.id is not null and i.status <> 'draft' then
    v_over := greatest(i.amount_paid + i.credited_amount + p_amount - i.total_amount, 0);
    perform app.release_paid(i.id, v_over);
    update invoices set credited_amount = credited_amount + p_amount where id = i.id; perform app.invoice_refresh(i.id);
    perform app.post(b, p_date, case p_kind when 'return' then 'sales_return' else 'invoice' end, 'Credit note ' || v_no || ': ' || p_reason, 'credit_note', v_id, jsonb_build_array(jsonb_build_object('a',v_from,'d',p_amount), jsonb_build_object('a','1100','c',p_amount)), 'cn:' || v_id);
  else
    if i.id is not null then update invoices set adjustment = adjustment + p_amount, total_amount = total_amount - p_amount where id = i.id; end if;
    if p_kind = 'return' then perform app.post(b, p_date, 'sales_return', 'Credit note ' || v_no || ': ' || p_reason, 'credit_note', v_id, jsonb_build_array(jsonb_build_object('a','4200','d',p_amount), jsonb_build_object('a','2150','c',p_amount)), 'cn:' || v_id); end if;
  end if;
  return v_id;
end $$;

create or replace function public.order_return(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('sales.discount'); v_prev jsonb; r sales_orders; s sales_order_items; l jsonb; q numeric; v_amt numeric := 0; v_cost numeric := 0; d record; v_left numeric; v_take numeric; v_c numeric; v_date date; v_reason text := app.need(p,'reason','A reason'); v_restock boolean := coalesce((p->>'restock')::boolean,true); v_id uuid; v_n int := 0;
begin
  v_prev := app.idem(b, p_key, 'order_return'); if v_prev is not null then return v_prev; end if;
  r := app.order_lock(b, app.uid(p,'id'), 'partially_dispatched','dispatched','delivered'); v_date := app.dt(b,p,'return_date'); v_id := gen_random_uuid();
  for l in select * from jsonb_array_elements(coalesce(p->'items','[]')) loop
    q := round(coalesce(app.num(l,'quantity'),0),4); continue when q = 0; if q < 0 then raise exception 'Quantity cannot be negative.'; end if;
    select * into s from sales_order_items where id = app.uid(l,'order_item_id') and order_id = r.id for update;
    if not found or q > s.fulfilled_qty - s.returned_qty then raise exception 'You can only return goods that were delivered.'; end if;
    v_amt := v_amt + round(s.net*(s.returned_qty+q)/s.quantity,2) - round(s.net*s.returned_qty/s.quantity,2); v_n := v_n + 1;
    update sales_order_items set returned_qty = returned_qty + q where id = s.id; v_left := q;
    for d in select di.* from sales_delivery_items di join sales_deliveries sd on sd.id = di.delivery_id where di.order_item_id = s.id and di.quantity > di.returned_qty order by sd.created_at desc for update of di loop
      exit when v_left <= 0; v_take := least(v_left, d.quantity - d.returned_qty);
      v_c := case when v_take = d.quantity - d.returned_qty then d.cost - d.returned_cost else round(d.cost * v_take / d.quantity,2) end;
      update sales_delivery_items set returned_qty = returned_qty + v_take, returned_cost = returned_cost + v_c where id = d.id;
      if v_restock then perform app.stock_in(b, d.item_id, r.warehouse_id, d.lot_id, 'sale_return', v_take, v_c, 'sales_order', r.id, v_date, v_reason); v_cost := v_cost + v_c; end if;
      v_left := v_left - v_take;
    end loop;
  end loop;
  if v_n = 0 then raise exception 'Enter the quantity returned.'; end if;
  perform app.post(b, v_date, 'cogs', 'Goods returned on ' || r.order_no, 'sales_order', r.id, jsonb_build_array(jsonb_build_object('a','1220','d',v_cost), jsonb_build_object('a','5000','c',v_cost)), 'return:' || p_key);
  v_id := app.credit_order(b, r, 'return', v_amt, v_date, v_reason);
  perform app.audit(b,'return','sales_orders',r.id,'Goods returned on ' || r.order_no || ' worth ' || app.naira(v_amt) || ': ' || v_reason);
  return app.done(p_key, jsonb_build_object('id', v_id, 'amount', v_amt));
end $$;

-- Cancels an order, or the undelivered part of a partly dispatched order.
create or replace function public.order_cancel(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('sales.manage'); v_prev jsonb; r sales_orders; v_reason text := app.need(p,'reason','A reason'); v_inv uuid; s sales_order_items; v_amt numeric := 0; v_rem numeric;
begin
  v_prev := app.idem(b, p_key, 'order_cancel'); if v_prev is not null then return v_prev; end if;
  r := app.order_lock(b, app.uid(p,'id'), 'new','confirmed','processing','ready','partially_dispatched');
  if r.status = 'partially_dispatched' then
    for s in select * from sales_order_items where order_id = r.id and fulfilled_qty + cancelled_qty < quantity for update loop
      v_rem := s.quantity - s.fulfilled_qty - s.cancelled_qty; v_amt := v_amt + s.net - round(s.net * (s.quantity - v_rem)/s.quantity,2);
      update sales_order_items set cancelled_qty = cancelled_qty + v_rem, reserved_qty = 0 where id = s.id;
    end loop;
    perform app.credit_order(b, r, 'short_close', v_amt, app.today(b), v_reason);
    update sales_orders set status = 'dispatched', cancel_reason = v_reason, updated_at = now() where id = r.id;
  else
    select id into v_inv from invoices where order_id = r.id and status <> 'cancelled'; if v_inv is not null then perform app.cancel_invoice(v_inv, v_reason); end if;
    update sales_order_items set reserved_qty = 0, cancelled_qty = quantity where order_id = r.id;
    update sales_orders set status = 'cancelled', cancel_reason = v_reason, updated_at = now() where id = r.id;
  end if;
  perform app.audit(b,'cancel','sales_orders',r.id,'Order ' || r.order_no || case when r.status='partially_dispatched' then ' closed without the remaining items: ' else ' cancelled: ' end || v_reason);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

-- ---------- Customer payments ----------
create or replace function public.payment_receive(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('payments.receive'); v_prev jsonb; i invoices; v_order uuid := app.uid(p,'order_id'); v_cust uuid; v_amt numeric := round(app.num(p,'amount'),2); v_alloc numeric := 0; v_id uuid; v_no text; v_date date; v_acc uuid; v_name text;
begin
  v_prev := app.idem(b, p_key, 'payment_receive'); if v_prev is not null then return v_prev; end if;
  if coalesce(v_amt,0) <= 0 then raise exception 'Enter the amount received.'; end if;
  v_date := app.dt(b,p,'payment_date'); v_acc := app.cash_acc(b, app.uid(p,'account_id'));
  if app.uid(p,'invoice_id') is not null then
    select * into i from invoices where id = app.uid(p,'invoice_id') and business_id = b for update;
    if not found then raise exception 'Invoice was not found.'; end if;
    if i.status = 'draft' then raise exception 'Send the invoice before recording a payment.'; end if;
    if i.status in ('paid','cancelled') then raise exception 'Invoice % is already %.', i.invoice_no, i.status; end if;
    v_cust := i.customer_id; v_order := i.order_id; v_alloc := least(v_amt, i.total_amount - i.credited_amount - i.amount_paid);
  elsif v_order is not null then select customer_id into v_cust from sales_orders where id = v_order and business_id = b and status <> 'cancelled';
    if v_cust is null then raise exception 'Order was not found.'; end if;
  else v_cust := app.own(b,'customers',app.uid(p,'customer_id'),'Customer'); end if;
  if app.txt(p,'reference') is not null and exists (select 1 from customer_payments where business_id = b and customer_id = v_cust and lower(reference) = lower(app.txt(p,'reference')) and amount = v_amt and voided_at is null) then
    raise exception 'A payment with this reference and amount is already recorded for this customer.'; end if;
  v_no := app.next_no(b,'customer_payment');
  insert into customer_payments(business_id, payment_no, customer_id, order_id, amount, unallocated_amount, account_id, payment_method, payment_date, reference, note, created_by)
    values (b, v_no, v_cust, v_order, v_amt, v_amt - v_alloc, v_acc, coalesce(app.txt(p,'payment_method'),'Transfer'), v_date, app.txt(p,'reference'), app.txt(p,'note'), auth.uid()) returning id into v_id;
  if v_alloc > 0 then insert into payment_allocations(payment_id, invoice_id, amount) values (v_id, i.id, v_alloc); perform app.invoice_refresh(i.id); end if;
  select full_name into v_name from customers where id = v_cust;
  perform app.post(b, v_date, 'customer_payment', 'Payment ' || v_no || ' from ' || v_name, 'customer_payment', v_id, jsonb_build_array(jsonb_build_object('id',v_acc,'d',v_amt), jsonb_build_object('a','1100','c',v_alloc), jsonb_build_object('a','2100','c',v_amt - v_alloc)), 'rct:' || v_id, 'customer_collections');
  -- a deposit on an order that already has an open invoice goes straight onto it
  if i.id is null and v_order is not null then
    select * into i from invoices where order_id = v_order and status in ('sent','partially_paid'); if i.id is not null then perform app.apply_credit(i.id, true); end if;
  end if;
  perform app.attach(b,'customer_payment',v_id,p);
  perform app.audit(b,'receive','customer_payments',v_id,app.naira(v_amt) || ' received from ' || v_name || coalesce(' for ' || i.invoice_no,''));
  perform app.notify(b,'finance.view','payment_received',app.naira(v_amt) || ' received', v_name || coalesce(', ' || i.invoice_no,''), coalesce('/invoices/' || i.id, '/customers/' || v_cust));
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no));
end $$;

create or replace function public.payment_void(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; y customer_payments; a record; v_reason text := app.need(p,'reason','A reason'); v_alloc numeric; v_free numeric;
begin
  v_prev := app.idem(b, p_key, 'payment_void'); if v_prev is not null then return v_prev; end if;
  select * into y from customer_payments where id = app.uid(p,'id') and business_id = b for update;
  if not found or y.voided_at is not null then raise exception 'This payment cannot be voided.'; end if;
  if y.refunded_amount > 0 then raise exception 'Part of this payment was refunded, so it cannot be voided.'; end if;
  select coalesce(sum(amount),0) into v_alloc from payment_allocations where payment_id = y.id; v_free := y.amount - v_alloc;
  for a in select * from payment_allocations where payment_id = y.id loop update payment_allocations set amount = 0 where id = a.id; perform app.invoice_refresh(a.invoice_id); end loop;
  update customer_payments set voided_at = now(), voided_by = auth.uid(), void_reason = v_reason, unallocated_amount = 0 where id = y.id;
  perform app.post(b, app.today(b), 'customer_payment', 'Payment ' || y.payment_no || ' voided: ' || v_reason, 'customer_payment', y.id, jsonb_build_array(jsonb_build_object('a','1100','d',v_alloc), jsonb_build_object('a','2100','d',v_free), jsonb_build_object('id',y.account_id,'c',y.amount)), 'rct-void:' || y.id, 'customer_collections');
  perform app.audit(b,'void','customer_payments',y.id,'Payment ' || y.payment_no || ' voided: ' || v_reason);
  return app.done(p_key, jsonb_build_object('id', y.id));
end $$;

create or replace function public.customer_refund(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; v_cust uuid; v_amt numeric := round(app.num(p,'amount'),2); v_left numeric; y record; v_take numeric; v_id uuid; v_acc uuid; v_date date;
begin
  v_prev := app.idem(b, p_key, 'customer_refund'); if v_prev is not null then return v_prev; end if;
  v_cust := app.own(b,'customers',app.uid(p,'customer_id'),'Customer'); v_acc := app.cash_acc(b,app.uid(p,'account_id')); v_date := app.dt(b,p,'refund_date');
  if coalesce(v_amt,0) <= 0 then raise exception 'Enter the amount refunded.'; end if; v_left := v_amt;
  for y in select * from customer_payments where customer_id = v_cust and voided_at is null and unallocated_amount > 0 order by payment_date for update loop
    exit when v_left <= 0; v_take := least(v_left, y.unallocated_amount); v_left := v_left - v_take;
    update customer_payments set unallocated_amount = unallocated_amount - v_take, refunded_amount = refunded_amount + v_take where id = y.id;
  end loop;
  if v_left > 0 then raise exception 'The customer only has % in credit.', app.naira(v_amt - v_left); end if;
  insert into customer_refunds(business_id, customer_id, amount, account_id, refund_date, reason, created_by) values (b, v_cust, v_amt, v_acc, v_date, app.need(p,'reason','A reason'), auth.uid()) returning id into v_id;
  perform app.post(b, v_date, 'customer_refund', 'Refund to ' || (select full_name from customers where id = v_cust), 'customer_refund', v_id, jsonb_build_array(jsonb_build_object('a','2100','d',v_amt), jsonb_build_object('id',v_acc,'c',v_amt)), 'refund:' || v_id, 'customer_refunds');
  perform app.audit(b,'refund','customers',v_cust,app.naira(v_amt) || ' refunded: ' || (p->>'reason'));
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

-- ---------- Quotations ----------
create or replace function public.quotation_create(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('invoices.manage'); v_prev jsonb; t record; c customers; v_id uuid; v_no text; v_date date; v_until date; l jsonb;
begin
  v_prev := app.idem(b, p_key, 'quotation_create'); if v_prev is not null then return v_prev; end if;
  perform app.own(b,'customers',app.uid(p,'customer_id'),'Customer'); select * into c from customers where id = app.uid(p,'customer_id');
  if app.txt(p,'channel') is null then p := p || jsonb_build_object('channel', case when c.category in ('wholesale','distributor','international') then c.category else 'retail' end); end if;
  select * into t from app.price_lines(b, p); v_date := app.dt(b,p,'quote_date'); v_until := coalesce(nullif(p->>'valid_until','')::date, v_date + 14);
  if v_until < v_date then raise exception 'The quotation expires before its date.'; end if; v_no := app.next_no(b,'quotation');
  insert into quotations(business_id, quotation_no, customer_id, channel, quote_date, valid_until, subtotal, line_discount, order_discount, delivery_charge, total_amount, notes, display_currency, display_rate, created_by)
    values (b, v_no, c.id, p->>'channel', v_date, v_until, t.subtotal, t.line_discount, t.order_discount, t.delivery, t.total, app.txt(p,'notes'), app.txt(p,'display_currency'), app.num(p,'display_rate'), auth.uid()) returning id into v_id;
  for l in select * from jsonb_array_elements(t.lines) loop
    insert into quotation_items(quotation_id, item_id, quantity, unit_price, discount, line_total) values (v_id, (l->>'item_id')::uuid, (l->>'quantity')::numeric, (l->>'unit_price')::numeric, (l->>'discount')::numeric, (l->>'gross')::numeric - (l->>'discount')::numeric);
  end loop;
  perform app.audit(b,'create','quotations',v_id,'Quotation ' || v_no || ' for ' || c.full_name || ', ' || app.naira(t.total));
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no));
end $$;

create or replace function public.quotation_status(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('invoices.manage'); v_prev jsonb; r quotations; v_to text := p->>'status';
begin
  v_prev := app.idem(b, p_key, 'quotation_status'); if v_prev is not null then return v_prev; end if;
  select * into r from quotations where id = app.uid(p,'id') and business_id = b for update; if not found then raise exception 'Quotation was not found.'; end if;
  if v_to not in ('sent','accepted','rejected') or r.status in ('converted','rejected') then raise exception 'This quotation cannot be changed.'; end if;
  update quotations set status = v_to where id = r.id; perform app.audit(b,'update','quotations',r.id,'Quotation ' || r.quotation_no || ' marked ' || v_to);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

create or replace function public.quotation_convert(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('sales.manage'); v_prev jsonb; q quotations; v_order uuid; v_no text; v_inv uuid; v_given numeric := 0; v_cum numeric := 0; l record; v_share numeric; c customers; v_base numeric;
begin
  v_prev := app.idem(b, p_key, 'quotation_convert'); if v_prev is not null then return v_prev; end if;
  select * into q from quotations where id = app.uid(p,'id') and business_id = b for update; if not found then raise exception 'Quotation was not found.'; end if;
  if q.status in ('converted','rejected') then raise exception 'This quotation was already %.', q.status; end if;
  if q.valid_until < app.today(b) then raise exception 'This quotation expired on %. Create a new one with current prices.', to_char(q.valid_until,'DD Mon YYYY'); end if;
  select * into c from customers where id = q.customer_id; v_no := app.next_no(b,'order');
  -- quoted prices are honoured exactly as agreed
  insert into sales_orders(business_id, order_no, customer_id, channel, order_date, warehouse_id, subtotal, line_discount, order_discount, delivery_charge, total_amount, delivery_name, delivery_phone, delivery_address, delivery_state, delivery_country, display_currency, display_rate, notes, created_by)
    values (b, v_no, q.customer_id, q.channel, app.dt(b,'{}','x'), (select id from warehouses where business_id=b and is_default), q.subtotal, q.line_discount, q.order_discount, q.delivery_charge, q.total_amount, c.full_name, c.phone, c.address, c.state, c.country, q.display_currency, q.display_rate, 'From quotation ' || q.quotation_no, auth.uid()) returning id into v_order;
  select sum(line_total) into v_base from quotation_items where quotation_id = q.id;
  for l in select * from quotation_items where quotation_id = q.id order by id loop
    v_cum := v_cum + l.line_total; v_share := case when v_base = 0 then 0 else round(q.order_discount * v_cum / v_base,2) - v_given end; v_given := v_given + v_share;
    insert into sales_order_items(business_id, order_id, item_id, quantity, unit_price, gross, discount, order_discount_share, net) values (b, v_order, l.item_id, l.quantity, l.unit_price, l.line_total + l.discount, l.discount, v_share, l.line_total - v_share);
  end loop;
  perform app.reserve_order(v_order); update sales_orders set status='confirmed' where id = v_order; update quotations set status='converted', order_id = v_order where id = q.id;
  if coalesce((p->>'invoice')::boolean,false) then perform app.guard('invoices.manage'); v_inv := app.make_invoice(b, v_order, '{}'); perform app.issue_invoice(v_inv); end if;
  perform app.audit(b,'convert','quotations',q.id,'Quotation ' || q.quotation_no || ' became order ' || v_no);
  perform app.notify(b,'sales.view','new_order','New order ' || v_no, c.full_name || ', ' || app.naira(q.total_amount), '/orders/' || v_order);
  return app.done(p_key, jsonb_build_object('id', v_order, 'number', v_no, 'invoice_id', v_inv));
end $$;

-- ---------- Expenses ----------
create or replace function app.approve_expense(p_id uuid, p_note text) returns void
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare e expenses; v_acc uuid;
begin
  select * into e from expenses where id = p_id for update;
  -- Purchase expenses settle a supplier when paid; the cost itself entered the books on delivery.
  if e.treatment <> 'purchase' then
    v_acc := case when e.treatment = 'production' then app.acc(e.business_id,'2200') else (select account_id from expense_categories where id = e.category_id) end;
    perform app.post(e.business_id, e.expense_date, 'expense', e.expense_no || ': ' || e.description, 'expense', e.id, jsonb_build_array(jsonb_build_object('id',v_acc,'d',e.amount), jsonb_build_object('a','2300','c',e.amount)), 'exp:' || e.id);
  end if;
  update expenses set status='approved', approved_by = auth.uid(), approved_at = now(), updated_at = now() where id = e.id;
  insert into expense_approvals(business_id, expense_id, action, note, acted_by) values (e.business_id, e.id, 'approved', p_note, auth.uid());
end $$;

create or replace function app.new_expense(b uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare v_id uuid; v_no text; c expense_categories; v_amt numeric := round(app.num(p,'amount'),2); v_date date := app.dt(b,p,'expense_date'); v_t text; v_dup text; v_desc text := app.need(p,'description','A description');
begin
  perform app.own(b,'expense_categories',app.uid(p,'category_id'),'Expense category'); select * into c from expense_categories where id = app.uid(p,'category_id');
  if coalesce(v_amt,0) <= 0 then raise exception 'Enter the amount.'; end if;
  v_t := case when c.treatment = 'operating' and coalesce((p->>'charged_to_production')::boolean,false) then 'production' else c.treatment end;
  if v_t = 'purchase' then
    if app.uid(p,'purchase_id') is null then raise exception 'Choose the purchase this % expense belongs to. Materials are recorded under Purchases so they are not counted twice.', lower(c.name); end if;
    if not exists (select 1 from purchases where id = app.uid(p,'purchase_id') and business_id = b and status not in ('cancelled','rejected')) then raise exception 'Purchase was not found.'; end if;
  end if;
  if app.uid(p,'department_id') is not null then perform app.own(b,'departments',app.uid(p,'department_id'),'Department'); end if;
  if app.uid(p,'asset_id') is not null then perform app.own(b,'assets',app.uid(p,'asset_id'),'Asset'); end if;
  if not coalesce((p->>'confirm_duplicate')::boolean,false) then
    select expense_no into v_dup from expenses where business_id = b and amount = v_amt and category_id = c.id and expense_date = v_date and lower(trim(description)) = lower(v_desc) and status not in ('rejected','cancelled') limit 1;
    if v_dup is not null then raise exception 'This looks the same as % already submitted.', v_dup using errcode = 'P0409', hint = 'duplicate'; end if;
  end if;
  v_no := app.next_no(b,'expense');
  insert into expenses(business_id, expense_no, description, amount, category_id, treatment, expense_date, department_id, payee, payment_method, purchase_id, asset_id, submitted_by)
    values (b, v_no, v_desc, v_amt, c.id, v_t, v_date, app.uid(p,'department_id'), app.txt(p,'payee'), app.txt(p,'payment_method'), case when v_t='purchase' then app.uid(p,'purchase_id') end, app.uid(p,'asset_id'), auth.uid()) returning id into v_id;
  insert into expense_approvals(business_id, expense_id, action, acted_by) values (b, v_id, 'submitted', auth.uid());
  perform app.attach(b,'expense',v_id,p);
  perform app.audit(b,'create','expenses',v_id,'Expense ' || v_no || ' submitted: ' || v_desc || ', ' || app.naira(v_amt));
  if app.is_owner() then perform app.approve_expense(v_id, null);
  else perform app.notify(b,'expenses.approve','new_expense','Expense ' || v_no || ' needs approval', v_desc || ', ' || app.naira(v_amt), '/expenses/' || v_id); end if;
  return v_id;
end $$;

create or replace function public.expense_create(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('expenses.submit'); v_prev jsonb; v_id uuid;
begin
  v_prev := app.idem(b, p_key, 'expense_create'); if v_prev is not null then return v_prev; end if;
  v_id := app.new_expense(b, p);
  return app.done(p_key, (select jsonb_build_object('id', id, 'number', expense_no, 'status', status) from expenses where id = v_id));
end $$;

create or replace function public.expense_decide(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('expenses.approve'); v_prev jsonb; e expenses; a text := p->>'action'; v_note text := app.txt(p,'note');
begin
  v_prev := app.idem(b, p_key, 'expense_decide'); if v_prev is not null then return v_prev; end if;
  select * into e from expenses where id = app.uid(p,'id') and business_id = b for update;
  if not found then raise exception 'Expense was not found.'; end if;
  if e.status not in ('pending','clarification') then raise exception 'This expense has already been %.', e.status; end if;
  if e.submitted_by = auth.uid() and not app.is_owner() then raise exception 'You cannot approve your own expense.'; end if;
  if a = 'approved' then
    if p ? 'charged_to_production' and e.treatment <> 'purchase' then update expenses set treatment = case when (p->>'charged_to_production')::boolean then 'production' else (select case when treatment='purchase' then 'operating' else treatment end from expense_categories where id = e.category_id) end where id = e.id; end if;
    perform app.approve_expense(e.id, v_note);
  elsif a in ('rejected','clarification') then
    if v_note is null then raise exception 'Please add a short note for the staff member.'; end if;
    update expenses set status = a, updated_at = now() where id = e.id; insert into expense_approvals(business_id, expense_id, action, note, acted_by) values (b, e.id, a, v_note, auth.uid());
  else raise exception 'Unknown decision.'; end if;
  perform app.audit(b,a,'expenses',e.id,'Expense ' || e.expense_no || ' ' || case a when 'clarification' then 'needs clarification' else a end);
  perform app.notify(b,null,'new_expense','Expense ' || e.expense_no || case a when 'approved' then ' was approved' when 'rejected' then ' was rejected' else ' needs more information' end, v_note, '/expenses/' || e.id, null, e.submitted_by);
  return app.done(p_key, jsonb_build_object('id', e.id));
end $$;

create or replace function public.expense_respond(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('expenses.submit'); v_prev jsonb; e expenses;
begin
  v_prev := app.idem(b, p_key, 'expense_respond'); if v_prev is not null then return v_prev; end if;
  select * into e from expenses where id = app.uid(p,'id') and business_id = b and submitted_by = auth.uid() for update;
  if not found or e.status <> 'clarification' then raise exception 'This expense is not waiting for a reply.'; end if;
  update expenses set status='pending', updated_at=now() where id = e.id;
  insert into expense_approvals(business_id, expense_id, action, note, acted_by) values (b, e.id, 'responded', app.need(p,'note','A reply'), auth.uid()); perform app.attach(b,'expense',e.id,p);
  perform app.notify(b,'expenses.approve','new_expense','Reply on expense ' || e.expense_no, p->>'note', '/expenses/' || e.id);
  return app.done(p_key, jsonb_build_object('id', e.id));
end $$;

create or replace function public.expense_cancel(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('expenses.submit','expenses.approve'); v_prev jsonb; e expenses; v_reason text := app.need(p,'reason','A reason');
begin
  v_prev := app.idem(b, p_key, 'expense_cancel'); if v_prev is not null then return v_prev; end if;
  select * into e from expenses where id = app.uid(p,'id') and business_id = b for update;
  if not found or e.status in ('cancelled','rejected') then raise exception 'This expense cannot be cancelled.'; end if;
  if e.status = 'approved' then perform app.guard('expenses.approve'); elsif e.submitted_by <> auth.uid() then perform app.guard('expenses.approve'); end if;
  if e.amount_paid > 0 then raise exception 'Void the payment before cancelling this expense.'; end if;
  if e.status = 'approved' and e.treatment <> 'purchase' then perform app.reverse_txn((select id from financial_transactions where business_id = b and dedupe_key = 'exp:' || e.id), v_reason); end if;
  update expenses set status='cancelled', updated_at = now() where id = e.id;
  insert into expense_approvals(business_id, expense_id, action, note, acted_by) values (b, e.id, 'cancelled', v_reason, auth.uid());
  perform app.audit(b,'cancel','expenses',e.id,'Expense ' || e.expense_no || ' cancelled: ' || v_reason);
  return app.done(p_key, jsonb_build_object('id', e.id));
end $$;

create or replace function public.expense_pay(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('expenses.pay'); v_prev jsonb; e expenses; v_amt numeric := round(app.num(p,'amount'),2); v_id uuid; v_acc uuid; v_date date; v_pp uuid; v_m text;
begin
  v_prev := app.idem(b, p_key, 'expense_pay'); if v_prev is not null then return v_prev; end if;
  select * into e from expenses where id = app.uid(p,'id') and business_id = b for update;
  if not found then raise exception 'Expense was not found.'; end if;
  if e.status <> 'approved' then raise exception 'Only approved expenses can be paid.'; end if;
  if coalesce(v_amt,0) <= 0 then raise exception 'Enter the amount paid.'; end if;
  if e.amount_paid + v_amt > e.amount then raise exception 'Only % is left to pay on this expense.', app.naira(e.amount - e.amount_paid); end if;
  v_acc := app.cash_acc(b,app.uid(p,'account_id')); v_date := app.dt(b,p,'payment_date'); v_m := coalesce(app.txt(p,'payment_method'),'Transfer');
  if e.treatment = 'purchase' then v_pp := app.pay_purchase(b, e.purchase_id, v_amt, v_acc, v_m, v_date, coalesce(app.txt(p,'reference'), e.expense_no)); end if;
  insert into expense_payments(business_id, expense_id, amount, account_id, purchase_payment_id, payment_method, payment_date, reference, created_by) values (b, e.id, v_amt, v_acc, v_pp, v_m, v_date, app.txt(p,'reference'), auth.uid()) returning id into v_id;
  if v_pp is null then perform app.post(b, v_date, 'expense_payment', 'Paid ' || e.expense_no || ': ' || e.description, 'expense_payment', v_id, jsonb_build_array(jsonb_build_object('a','2300','d',v_amt), jsonb_build_object('id',v_acc,'c',v_amt)), 'expay:' || v_id, 'operating_payments'); end if;
  update expenses set amount_paid = amount_paid + v_amt, updated_at = now() where id = e.id;
  perform app.audit(b,'pay','expenses',e.id,app.naira(v_amt) || ' paid on ' || e.expense_no);
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create or replace function public.expense_payment_void(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; y expense_payments; v_reason text := app.need(p,'reason','A reason');
begin
  v_prev := app.idem(b, p_key, 'expense_payment_void'); if v_prev is not null then return v_prev; end if;
  select * into y from expense_payments where id = app.uid(p,'id') and business_id = b for update;
  if not found or y.voided_at is not null then raise exception 'This payment cannot be voided.'; end if;
  if y.purchase_payment_id is not null then perform app.void_purchase_payment(b, y.purchase_payment_id, v_reason);
  else perform app.reverse_txn((select id from financial_transactions where business_id = b and dedupe_key = 'expay:' || y.id), v_reason); end if;
  update expense_payments set voided_at = now(), voided_by = auth.uid(), void_reason = v_reason where id = y.id; update expenses set amount_paid = amount_paid - y.amount where id = y.expense_id;
  perform app.audit(b,'void','expenses',y.expense_id,'Expense payment of ' || app.naira(y.amount) || ' voided: ' || v_reason);
  return app.done(p_key, jsonb_build_object('id', y.id));
end $$;

-- ---------- Assets ----------
create or replace function public.asset_save(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('assets.manage'); v_prev jsonb; v_id uuid := app.uid(p,'id'); v_no text; v_price numeric := round(app.num(p,'purchase_price'),2); v_date date; v_src text := coalesce(app.txt(p,'funded_by'),'opening'); v_open numeric := round(coalesce(app.num(p,'opening_depreciation'),0),2); v_name text := app.need(p,'name','The asset name'); a assets;
begin
  v_prev := app.idem(b, p_key, 'asset_save'); if v_prev is not null then return v_prev; end if;
  if app.uid(p,'category_id') is not null then perform app.own(b,'asset_categories',app.uid(p,'category_id'),'Asset category'); end if;
  if app.uid(p,'supplier_id') is not null then perform app.own(b,'suppliers',app.uid(p,'supplier_id'),'Supplier'); end if;
  if app.uid(p,'assigned_staff_id') is not null then perform app.own(b,'staff',app.uid(p,'assigned_staff_id'),'Staff member'); end if;
  if app.uid(p,'warehouse_id') is not null then perform app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store'); end if;
  if v_id is null then
    if coalesce(v_price,0) <= 0 then raise exception 'Enter the purchase price.'; end if;
    if v_open > v_price - coalesce(app.num(p,'salvage_value'),0) then raise exception 'Depreciation so far is more than the asset can lose.'; end if;
    v_date := coalesce(nullif(p->>'purchase_date','')::date, app.today(b)); if v_date > app.today(b) then raise exception 'The purchase date cannot be in the future.'; end if; v_no := app.next_no(b,'asset');
    insert into assets(business_id, asset_no, name, category_id, purchase_price, purchase_date, supplier_id, serial_number, warehouse_id, location, assigned_staff_id, condition, warranty_expiry, warranty_details, maintenance_interval_days, next_maintenance, useful_life_months, salvage_value, depreciation_start, opening_depreciation, accumulated_depreciation, notes, created_by)
      values (b, v_no, v_name, app.uid(p,'category_id'), v_price, v_date, app.uid(p,'supplier_id'), app.txt(p,'serial_number'), app.uid(p,'warehouse_id'), app.txt(p,'location'), app.uid(p,'assigned_staff_id'), coalesce(app.txt(p,'condition'),'good'), nullif(p->>'warranty_expiry','')::date, app.txt(p,'warranty_details'), app.num(p,'maintenance_interval_days')::int, nullif(p->>'next_maintenance','')::date,
        coalesce(app.num(p,'useful_life_months')::int, (select useful_life_months from asset_categories where id = app.uid(p,'category_id')), 60), coalesce(app.num(p,'salvage_value'),0), case when v_src = 'opening' then date_trunc('month', app.today(b))::date else v_date end, v_open, v_open, app.txt(p,'notes'), auth.uid()) returning id into v_id;
    -- An asset already owned comes in as owner's capital; one bought now comes out of cash. Never an operating expense.
    if v_src = 'opening' then perform app.post(b, app.today(b), 'asset_opening', v_no || ' ' || v_name || ' brought into the register', 'asset', v_id, jsonb_build_array(jsonb_build_object('a','1500','d',v_price), jsonb_build_object('a','1590','c',v_open), jsonb_build_object('a','3000','c',v_price - v_open)), 'asset:' || v_id);
    else perform app.post(b, app.check_date(b,v_date), 'asset_purchase', v_no || ' ' || v_name || ' bought', 'asset', v_id, jsonb_build_array(jsonb_build_object('a','1500','d',v_price), jsonb_build_object('id',app.cash_acc(b,app.uid(p,'account_id')),'c',v_price)), 'asset:' || v_id, 'asset_purchases'); end if;
    insert into asset_events(business_id, asset_id, event_type, event_date, description, created_by) values (b, v_id, 'registered', v_date, 'Asset registered', auth.uid());
    perform app.attach(b,'asset',v_id,p);
  else
    perform app.own(b,'assets',v_id,'Asset'); select * into a from assets where id = v_id for update;
    if a.status = 'disposed' then raise exception 'This asset has been disposed of.'; end if;
    update assets set name = v_name, category_id = app.uid(p,'category_id'), supplier_id = coalesce(app.uid(p,'supplier_id'),supplier_id), serial_number = app.txt(p,'serial_number'), location = app.txt(p,'location'), condition = coalesce(app.txt(p,'condition'),condition), warranty_expiry = nullif(p->>'warranty_expiry','')::date, warranty_details = app.txt(p,'warranty_details'),
      maintenance_interval_days = app.num(p,'maintenance_interval_days')::int, next_maintenance = nullif(p->>'next_maintenance','')::date, useful_life_months = coalesce(app.num(p,'useful_life_months')::int,useful_life_months), salvage_value = coalesce(app.num(p,'salvage_value'),salvage_value), notes = app.txt(p,'notes'), updated_at = now() where id = v_id;
  end if;
  perform app.audit(b, case when v_no is null then 'update' else 'create' end,'assets',v_id,'Asset ' || v_name || case when v_no is null then ' updated' else ' registered' end);
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create or replace function public.asset_transfer(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('assets.manage'); v_prev jsonb; a assets; v_txt text;
begin
  v_prev := app.idem(b, p_key, 'asset_transfer'); if v_prev is not null then return v_prev; end if;
  select * into a from assets where id = app.uid(p,'id') and business_id = b for update; if not found or a.status='disposed' then raise exception 'This asset cannot be moved.'; end if;
  if app.uid(p,'warehouse_id') is not null then perform app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store'); end if; if app.uid(p,'assigned_staff_id') is not null then perform app.own(b,'staff',app.uid(p,'assigned_staff_id'),'Staff member'); end if;
  update assets set warehouse_id = coalesce(app.uid(p,'warehouse_id'),warehouse_id), location = coalesce(app.txt(p,'location'),location), assigned_staff_id = coalesce(app.uid(p,'assigned_staff_id'),assigned_staff_id), updated_at = now() where id = a.id returning * into a;
  v_txt := 'Moved to ' || concat_ws(', ', (select name from warehouses where id = a.warehouse_id), a.location, (select 'assigned to ' || full_name from staff where id = a.assigned_staff_id)) || coalesce('. ' || app.txt(p,'note'),'');
  insert into asset_events(business_id, asset_id, event_type, event_date, description, created_by) values (b, a.id, 'transfer', app.dt(b,p,'event_date'), v_txt, auth.uid());
  perform app.audit(b,'transfer','assets',a.id,a.asset_no || ' ' || v_txt);
  return app.done(p_key, jsonb_build_object('id', a.id));
end $$;

create or replace function public.asset_maintenance_report(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('assets.manage','assets.view'); v_prev jsonb; a assets; v_id uuid; v_kind text := app.need(p,'kind','The type'); v_date date;
begin
  v_prev := app.idem(b, p_key, 'asset_maintenance_report'); if v_prev is not null then return v_prev; end if;
  select * into a from assets where id = app.uid(p,'asset_id') and business_id = b for update; if not found or a.status='disposed' then raise exception 'Asset was not found.'; end if; v_date := app.dt(b,p,'reported_on');
  insert into asset_maintenance(business_id, asset_id, kind, reported_on, description, vendor, created_by) values (b, a.id, v_kind, v_date, app.need(p,'description','A description'), app.txt(p,'vendor'), auth.uid()) returning id into v_id;
  update assets set status = case v_kind when 'breakdown' then 'broken_down' when 'repair' then 'under_repair' else status end, condition = case when v_kind = 'breakdown' then 'faulty' else condition end, updated_at = now() where id = a.id;
  insert into asset_events(business_id, asset_id, event_type, event_date, description, created_by) values (b, a.id, v_kind, v_date, p->>'description', auth.uid());
  perform app.notify(b,'assets.manage','equipment_maintenance',case v_kind when 'breakdown' then a.name || ' has broken down' when 'repair' then a.name || ' needs repair' else a.name || ' is being serviced' end, p->>'description', '/assets/' || a.id);
  perform app.audit(b,'create','assets',a.id,a.asset_no || ' ' || v_kind || ' reported: ' || (p->>'description'));
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create or replace function public.asset_maintenance_complete(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('assets.manage'); v_prev jsonb; m asset_maintenance; a assets; v_cost numeric := round(coalesce(app.num(p,'cost'),0),2); v_exp uuid; v_date date;
begin
  v_prev := app.idem(b, p_key, 'asset_maintenance_complete'); if v_prev is not null then return v_prev; end if;
  select * into m from asset_maintenance where id = app.uid(p,'id') and business_id = b for update; if not found or m.status = 'completed' then raise exception 'This job is already completed.'; end if;
  if v_cost < 0 then raise exception 'Cost cannot be negative.'; end if;
  select * into a from assets where id = m.asset_id for update; v_date := app.dt(b,p,'completed_on');
  -- the cost goes through the normal expense approval, so it reaches the books exactly once
  if v_cost > 0 then v_exp := app.new_expense(b, jsonb_build_object('description', initcap(m.kind) || ' of ' || a.name || ' (' || a.asset_no || ')', 'amount', v_cost, 'expense_date', v_date, 'asset_id', a.id, 'payee', coalesce(app.txt(p,'vendor'),m.vendor), 'confirm_duplicate', true,
    'category_id', (select id from expense_categories where business_id = b and treatment='operating' and account_id = app.acc(b, case when m.kind='scheduled' then '6300' else '6310' end) limit 1))); end if;
  update asset_maintenance set status='completed', completed_on = v_date, cost = v_cost, vendor = coalesce(app.txt(p,'vendor'),vendor), expense_id = v_exp where id = m.id;
  update assets set status='active', condition = coalesce(app.txt(p,'condition'),case when condition='faulty' then 'good' else condition end), next_maintenance = coalesce(nullif(p->>'next_maintenance','')::date, case when maintenance_interval_days is not null then v_date + maintenance_interval_days else next_maintenance end), updated_at = now() where id = a.id;
  insert into asset_events(business_id, asset_id, event_type, event_date, description, created_by) values (b, a.id, 'maintenance_done', v_date, initcap(m.kind) || ' completed' || case when v_cost > 0 then ', cost ' || app.naira(v_cost) else '' end, auth.uid());
  perform app.audit(b,'update','assets',a.id,a.asset_no || ' maintenance completed');
  return app.done(p_key, jsonb_build_object('id', m.id, 'expense_id', v_exp));
end $$;

-- Posts straight-line depreciation for every open month up to p_through. Safe to run repeatedly.
create or replace function app.depreciate_assets(b uuid, p_through date, p_asset uuid default null) returns int
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare a record; m date; v_left numeric; v_amt numeric; v_dep uuid; v_n int := 0; v_date date;
begin
  for a in select * from assets where business_id = b and status <> 'disposed' and (p_asset is null or id = p_asset) for update loop
    v_left := a.purchase_price - a.salvage_value - a.accumulated_depreciation;
    for m in select generate_series(date_trunc('month',a.depreciation_start), date_trunc('month',p_through), interval '1 month')::date loop
      exit when v_left <= 0;
      continue when exists (select 1 from asset_depreciation where asset_id = a.id and period_start = m) or exists (select 1 from reporting_periods where business_id = b and period_start = m and status='closed');
      v_amt := least(v_left, round((a.purchase_price - a.salvage_value)/a.useful_life_months, 2)); continue when v_amt <= 0;
      v_date := least((m + interval '1 month - 1 day')::date, app.today(b));
      insert into asset_depreciation(business_id, asset_id, period_start, amount) values (b, a.id, m, v_amt) returning id into v_dep;
      update asset_depreciation set transaction_id = app.post(b, v_date, 'depreciation', 'Depreciation of ' || a.name || ', ' || to_char(m,'FMMonth YYYY'), 'asset', a.id, jsonb_build_array(jsonb_build_object('a','6800','d',v_amt), jsonb_build_object('a','1590','c',v_amt)), 'dep:' || a.id || ':' || m) where id = v_dep;
      v_left := v_left - v_amt; v_n := v_n + 1; update assets set accumulated_depreciation = accumulated_depreciation + v_amt where id = a.id;
    end loop;
  end loop;
  return v_n;
end $$;

create or replace function public.depreciation_run(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; n int; v_m date := date_trunc('month', coalesce(nullif(p->>'month','')::date, app.today(b)))::date;
begin
  v_prev := app.idem(b, p_key, 'depreciation_run'); if v_prev is not null then return v_prev; end if;
  if v_m > app.today(b) then raise exception 'You cannot depreciate a future month.'; end if;
  n := app.depreciate_assets(b, v_m); perform app.audit(b,'depreciate','assets',null,'Depreciation posted up to ' || to_char(v_m,'FMMonth YYYY') || ' (' || n || ' entries)');
  return app.done(p_key, jsonb_build_object('entries', n));
end $$;

create or replace function public.asset_dispose(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('assets.manage'); v_prev jsonb; a assets; v_p numeric := round(coalesce(app.num(p,'proceeds'),0),2); v_date date; v_book numeric; v_lines jsonb;
begin
  v_prev := app.idem(b, p_key, 'asset_dispose'); if v_prev is not null then return v_prev; end if;
  select * into a from assets where id = app.uid(p,'id') and business_id = b for update; if not found or a.status='disposed' then raise exception 'This asset has already been disposed of.'; end if;
  if v_p < 0 then raise exception 'Proceeds cannot be negative.'; end if;
  if app.uid(p,'replaced_by') is not null then perform app.own(b,'assets',app.uid(p,'replaced_by'),'Replacement asset'); end if;
  v_date := app.dt(b,p,'disposed_on'); v_book := a.purchase_price - a.accumulated_depreciation;
  v_lines := jsonb_build_array(jsonb_build_object('a','1590','d',a.accumulated_depreciation), jsonb_build_object('a','1500','c',a.purchase_price), jsonb_build_object('a','4950','c',v_p - v_book));
  if v_p > 0 then v_lines := v_lines || jsonb_build_object('id',app.cash_acc(b,app.uid(p,'account_id')),'d',v_p); end if;
  perform app.post(b, v_date, 'asset_disposal', a.asset_no || ' ' || a.name || ' disposed', 'asset', a.id, v_lines, 'dispose:' || a.id, 'asset_sales');
  update assets set status='disposed', disposed_on = v_date, disposal_proceeds = v_p, replaced_by = app.uid(p,'replaced_by'), updated_at = now() where id = a.id;
  insert into asset_events(business_id, asset_id, event_type, event_date, description, created_by) values (b, a.id, 'disposed', v_date, app.need(p,'reason','A reason') || case when v_p > 0 then '. Sold for ' || app.naira(v_p) else '' end, auth.uid());
  perform app.audit(b,'dispose','assets',a.id,a.asset_no || ' ' || a.name || ' disposed: ' || (p->>'reason'));
  return app.done(p_key, jsonb_build_object('id', a.id));
end $$;

-- ---------- Money in, money out, months ----------
create or replace function public.money_record(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; k text := p->>'kind'; v_amt numeric := round(app.num(p,'amount'),2); v_acc uuid; v_to uuid; v_other text; v_in boolean; v_cat text; v_id uuid; v_date date; v_desc text := app.need(p,'description','A description');
begin
  v_prev := app.idem(b, p_key, 'money_record'); if v_prev is not null then return v_prev; end if;
  if coalesce(v_amt,0) <= 0 then raise exception 'Enter the amount.'; end if; v_acc := app.cash_acc(b,app.uid(p,'account_id')); v_date := app.dt(b,p,'date');
  if k = 'transfer' then
    v_to := app.cash_acc(b,app.uid(p,'to_account_id')); if v_to = v_acc then raise exception 'Choose two different accounts.'; end if;
    v_id := app.post(b, v_date, 'cash_transfer', v_desc, 'manual', null, jsonb_build_array(jsonb_build_object('id',v_to,'d',v_amt), jsonb_build_object('id',v_acc,'c',v_amt)), 'man:' || p_key, 'transfer');
  else
    select x.a, x.i, x.c into v_other, v_in, v_cat from (values ('capital','3000',true,'owner_capital'),('drawing','3100',false,'owner_drawings'),('other_income','4900',true,'other_income'),('loan_received','2400',true,'loans'),('loan_repaid','2400',false,'loans')) x(k2,a,i,c) where x.k2 = k;
    if v_other is null then raise exception 'Choose what this money is for.'; end if;
    v_id := app.post(b, v_date, k, v_desc, 'manual', null, case when v_in then jsonb_build_array(jsonb_build_object('id',v_acc,'d',v_amt), jsonb_build_object('a',v_other,'c',v_amt)) else jsonb_build_array(jsonb_build_object('a',v_other,'d',v_amt), jsonb_build_object('id',v_acc,'c',v_amt)) end, 'man:' || p_key, v_cat);
  end if;
  perform app.audit(b,'create','financial_transactions',v_id,initcap(replace(k,'_',' ')) || ' of ' || app.naira(v_amt) || ': ' || v_desc);
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create or replace function public.money_reverse(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; v_id uuid;
begin
  v_prev := app.idem(b, p_key, 'money_reverse'); if v_prev is not null then return v_prev; end if;
  if not exists (select 1 from financial_transactions where id = app.uid(p,'id') and business_id = b and source_type = 'manual') then raise exception 'Only manual entries can be reversed here. Reverse the original record instead.'; end if;
  v_id := app.reverse_txn(app.uid(p,'id'), app.need(p,'reason','A reason')); perform app.audit(b,'reverse','financial_transactions',app.uid(p,'id'),'Manual entry reversed: ' || (p->>'reason'));
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create or replace function public.cash_account_save(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; v_id uuid := app.uid(p,'id'); v_name text := app.need(p,'name','The account name');
begin
  v_prev := app.idem(b, p_key, 'cash_account_save'); if v_prev is not null then return v_prev; end if;
  begin
    if v_id is null then insert into financial_accounts(business_id, code, name, account_type, report_section, is_cash, bank_name, account_number)
      values (b, (select (max(code::int)+1)::text from financial_accounts where business_id=b and code::int between 1000 and 1098), v_name, 'asset','cash',true, app.txt(p,'bank_name'), app.txt(p,'account_number')) returning id into v_id;
    else update financial_accounts set name = v_name, bank_name = app.txt(p,'bank_name'), account_number = app.txt(p,'account_number'), is_active = coalesce((p->>'is_active')::boolean,is_active) where id = v_id and business_id = b and is_cash;
      if not found then raise exception 'Account was not found.'; end if; end if;
  exception when unique_violation then raise exception 'An account with this name already exists.'; end;
  perform app.audit(b,'update','financial_accounts',v_id,'Cash account saved: ' || v_name);
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

-- Clears the gap between processing costs charged to batches and what was really paid.
create or replace function public.production_variance_settle(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; v_bal numeric; v_id uuid;
begin
  v_prev := app.idem(b, p_key, 'production_variance_settle'); if v_prev is not null then return v_prev; end if;
  select coalesce(sum(credit-debit),0) into v_bal from financial_entries where account_id = app.acc(b,'2200'); if v_bal = 0 then raise exception 'There is no difference to clear.'; end if;
  v_id := app.post(b, app.dt(b,p,'date'), 'production_variance', 'Production cost difference cleared' || coalesce(': ' || app.txt(p,'note'),''), 'manual', null, jsonb_build_array(jsonb_build_object('a','2200','d',v_bal), jsonb_build_object('a','5100','c',v_bal)), 'var:' || p_key);
  perform app.audit(b,'create','financial_transactions',v_id,'Production cost difference of ' || app.naira(v_bal) || ' cleared');
  return app.done(p_key, jsonb_build_object('id', v_id, 'amount', v_bal));
end $$;

-- ===== 20260101000500_reports.sql =====
-- =====================================================================
-- 5. Staff, reports, dashboard and scheduled jobs
-- app.rep_* take a business id and are reused by the API, by month-end
-- snapshots and by the dashboard, so each figure has one definition.
-- =====================================================================

-- ---------- Staff & access ----------
create or replace function public.get_me() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'full_name', p.full_name, 'email', p.email, 'role', r.name, 'role_key', r.key, 'is_owner', r.is_owner,
    'permissions', (select coalesce(jsonb_agg(x.code), '[]') from public.permissions x where app.user_has(p.id, x.code)),
    'business', to_jsonb(b), 'today', app.today(b.id),
    'unread', (select count(*) from public.notifications n where n.user_id = p.id and n.read_at is null))
  from public.profiles p join public.roles r on r.id = p.role_id join public.businesses b on b.id = p.business_id
  where p.id = auth.uid() and p.is_active
$$;

create or replace function public.setup_needed() returns boolean
language sql stable security definer set search_path = '' as $$ select not exists (select 1 from public.businesses) $$;

create or replace function app.can_grant_role(b uuid, p_role uuid) returns void
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare r roles;
begin
  select * into r from roles where id = p_role and business_id = b; if not found then raise exception 'Role was not found.'; end if;
  if app.is_owner() then return; end if;
  if r.is_owner or exists (select 1 from role_permissions where role_id = r.id and not app.has_perm(permission_code)) then
    raise exception 'Only the owner can give this role.' using errcode='42501'; end if;
end $$;

-- p.user_id is set by the server after it creates the login for a new staff member.
create or replace function public.staff_save(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('staff.manage'); v_prev jsonb; v_id uuid := app.uid(p,'id'); s staff; v_user uuid := app.uid(p,'user_id'); v_role uuid := app.uid(p,'role_id'); v_email text; v_name text := app.need(p,'full_name','Full name'); v_active boolean := coalesce((p->>'is_active')::boolean,true); v_new boolean := v_id is null; v_old uuid;
begin
  v_prev := app.idem(b, p_key, 'staff_save'); if v_prev is not null then return v_prev; end if;
  if app.uid(p,'department_id') is not null then perform app.own(b,'departments',app.uid(p,'department_id'),'Department'); end if;
  if v_new then insert into staff(business_id, staff_no, full_name) values (b, app.next_no(b,'staff'), v_name) returning * into s;
  else select * into s from staff where id = v_id and business_id = b for update; if not found then raise exception 'Staff member was not found.'; end if; end if;
  if s.profile_id is not null then
    if app.is_owner(s.profile_id) and not app.is_owner() then raise exception 'Only the owner can edit this account.' using errcode='42501'; end if;
    if s.profile_id = auth.uid() and not v_active then raise exception 'You cannot deactivate your own account.'; end if;
    if s.profile_id = auth.uid() and v_role is not null and v_role <> (select role_id from profiles where id = s.profile_id) then raise exception 'You cannot change your own role.'; end if;
    select role_id into v_old from profiles where id = s.profile_id;
    if v_role is not null and v_role <> v_old then perform app.can_grant_role(b, v_role); end if;
    update profiles set full_name = v_name, phone = app.txt(p,'phone'), role_id = coalesce(v_role, role_id), is_active = v_active, updated_at = now() where id = s.profile_id;
  elsif v_user is not null then
    if v_role is null then raise exception 'Choose a role for this login.'; end if; perform app.can_grant_role(b, v_role);
    select email into v_email from auth.users where id = v_user; if v_email is null or exists (select 1 from profiles where id = v_user) then raise exception 'That login cannot be used.'; end if;
    insert into profiles(id, business_id, role_id, full_name, email, phone) values (v_user, b, v_role, v_name, v_email, app.txt(p,'phone')); s.profile_id := v_user;
  end if;
  update staff set profile_id = s.profile_id, full_name = v_name, phone = app.txt(p,'phone'), email = coalesce(v_email, app.txt(p,'email'), email), job_title = app.txt(p,'job_title'), department_id = app.uid(p,'department_id'), date_hired = nullif(p->>'date_hired','')::date, address = app.txt(p,'address'), emergency_contact = app.txt(p,'emergency_contact'), notes = app.txt(p,'notes'), is_active = v_active, updated_at = now() where id = s.id;
  perform app.audit(b, case when v_new then 'create' else 'update' end,'staff',s.id, v_name || case when v_new then ' added to staff' when not v_active and s.is_active then ' deactivated' else ' updated' end, jsonb_strip_nulls(jsonb_build_object('role', (select name from roles where id = v_role), 'active', v_active)));
  return app.done(p_key, jsonb_build_object('id', s.id));
end $$;

create or replace function public.role_save(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('staff.manage'); v_prev jsonb; r roles; v_id uuid := app.uid(p,'id');
begin
  if not app.is_owner() then raise exception 'Only the owner can change what a role can do.' using errcode='42501'; end if;
  v_prev := app.idem(b, p_key, 'role_save'); if v_prev is not null then return v_prev; end if;
  if v_id is null then insert into roles(business_id, key, name, description, sort) values (b, 'custom_' || left(replace(gen_random_uuid()::text,'-',''),8), app.need(p,'name','Role name'), app.txt(p,'description'), 50) returning * into r;
  else select * into r from roles where id = v_id and business_id = b; if not found or r.is_owner then raise exception 'This role cannot be changed.'; end if;
    update roles set name = coalesce(app.txt(p,'name'),name), description = coalesce(app.txt(p,'description'),description) where id = r.id returning * into r; end if;
  delete from role_permissions where role_id = r.id;
  insert into role_permissions(role_id, permission_code) select r.id, x from jsonb_array_elements_text(coalesce(p->'permissions','[]')) x where exists (select 1 from permissions where code = x);
  perform app.audit(b,'update','roles',r.id,'Access changed for role ' || r.name, p->'permissions');
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

create or replace function public.staff_access(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('staff.manage'); v_prev jsonb; v_user uuid := app.uid(p,'user_id'); e record;
begin
  if not app.is_owner() then raise exception 'Only the owner can change personal access.' using errcode='42501'; end if;
  v_prev := app.idem(b, p_key, 'staff_access'); if v_prev is not null then return v_prev; end if;
  if not exists (select 1 from profiles where id = v_user and business_id = b) or app.is_owner(v_user) then raise exception 'Access cannot be changed for this person.'; end if;
  delete from user_permission_overrides where user_id = v_user;
  for e in select key, value from jsonb_each(coalesce(p->'overrides','{}')) loop
    if jsonb_typeof(e.value) = 'boolean' and exists (select 1 from permissions where code = e.key) then insert into user_permission_overrides values (v_user, e.key, e.value::text::boolean); end if; end loop;
  perform app.audit(b,'update','profiles',v_user,'Personal access changed for ' || (select full_name from profiles where id = v_user), p->'overrides');
  return app.done(p_key, jsonb_build_object('id', v_user));
end $$;

-- ---------- Settings & notifications ----------
create or replace function public.settings_save(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('settings.manage'); v_prev jsonb; v_cols text[] := array['name','rc_number','tagline','address','city','state','country','phone','email','website','logo_path','bank_name','bank_account_name','bank_account_number','bank_extra','invoice_terms_days','invoice_notes','require_purchase_approval','purchase_approval_threshold','require_production_approval','require_adjustment_approval','wastage_threshold_pct','cost_increase_threshold_pct','discrepancy_threshold_pct']; d jsonb; v_sets text; s jsonb;
begin
  v_prev := app.idem(b, p_key, 'settings_save'); if v_prev is not null then return v_prev; end if;
  select jsonb_object_agg(key, case when value = '""'::jsonb then 'null'::jsonb else value end) into d from jsonb_each(p) where key = any(v_cols);
  if d ? 'logo_path' and d->>'logo_path' is not null and split_part(d->>'logo_path','/',1) <> b::text then raise exception 'The logo could not be verified.'; end if;
  if d is not null then
    select string_agg(format('%1$I = s.%1$I', k), ',') into v_sets from jsonb_object_keys(d) k;
    begin execute format('update businesses t set %s, updated_at = now() from jsonb_populate_record(null::businesses, $1) s where t.id = $2', v_sets) using d, b;
    exception when check_violation or not_null_violation then raise exception 'One of the settings has a value that is not allowed.'; end;
  end if;
  for s in select * from jsonb_array_elements(coalesce(p->'sequences','[]')) loop
    if app.num(s,'next_number') < (select next_number from document_sequences where business_id = b and doc_type = s->>'doc_type') then raise exception 'The next % number cannot go backwards.', replace(s->>'doc_type','_',' '); end if;
    update document_sequences set prefix = left(coalesce(s->>'prefix',''),20), next_number = app.num(s,'next_number')::bigint, padding = app.num(s,'padding')::int where business_id = b and doc_type = s->>'doc_type';
  end loop;
  perform app.audit(b,'update','businesses',b,'Business settings changed', p);
  return app.done(p_key, jsonb_build_object('id', b));
end $$;

create or replace function public.warehouse_default(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('settings.manage'); v_prev jsonb; v uuid;
begin
  v_prev := app.idem(b, p_key, 'warehouse_default'); if v_prev is not null then return v_prev; end if;
  v := app.own(b,'warehouses',app.uid(p,'id'),'Store'); update warehouses set is_default = false where business_id = b and is_default; update warehouses set is_default = true, is_active = true where id = v;
  perform app.audit(b,'update','warehouses',v,'Main store changed');
  return app.done(p_key, jsonb_build_object('id', v));
end $$;

create or replace function public.notifications_read(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.biz();
begin
  if b is null then raise exception 'Not signed in.' using errcode='42501'; end if;
  update notifications set read_at = now() where user_id = auth.uid() and read_at is null and (app.uid(p,'id') is null or id = app.uid(p,'id'));
  return '{"ok":true}';
end $$;

create or replace function public.notification_prefs_save(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
begin
  if app.biz() is null then raise exception 'Not signed in.' using errcode='42501'; end if;
  insert into notification_preferences(user_id, type, enabled) select auth.uid(), key, value::text::boolean from jsonb_each(coalesce(p->'prefs','{}')) where jsonb_typeof(value) = 'boolean' and length(key) < 60
    on conflict (user_id, type) do update set enabled = excluded.enabled;
  return '{"ok":true}';
end $$;

-- ---------- Report building blocks ----------
create or replace function app.rep_pnl(b uuid, f date, t date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with x as (
    select a.code, a.name, a.report_section as sec, sum(e.credit - e.debit) as net
    from public.financial_entries e join public.financial_accounts a on a.id = e.account_id
    where e.business_id = b and e.txn_date between f and t and a.account_type in ('income','expense') group by 1,2,3),
  s as (select
    coalesce(sum(net) filter (where sec='revenue'),0) as gross_sales, -coalesce(sum(net) filter (where sec='contra_revenue'),0) as deductions,
    -coalesce(sum(net) filter (where sec='cogs'),0) as cogs, -coalesce(sum(net) filter (where sec='opex'),0) as opex,
    -coalesce(sum(net) filter (where sec='depreciation'),0) as depreciation, coalesce(sum(net) filter (where sec='other'),0) as other from x)
  select jsonb_build_object('gross_sales', gross_sales, 'deductions', deductions, 'net_revenue', gross_sales - deductions, 'cogs', cogs,
    'gross_profit', gross_sales - deductions - cogs, 'operating_expenses', opex, 'depreciation', depreciation, 'other_income', other,
    'net_profit', gross_sales - deductions - cogs - opex - depreciation + other,
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('section', sec, 'code', code, 'name', name, 'amount', case when sec in ('revenue','other') then net else -net end) order by code), '[]') from x where net <> 0)) from s
$$;

create or replace function app.rep_cash(b uuid, f date, t date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with e as (select e.*, ft.cash_category, a.id as aid, a.name as aname, a.code from public.financial_entries e join public.financial_accounts a on a.id = e.account_id and a.is_cash join public.financial_transactions ft on ft.id = e.transaction_id where e.business_id = b and e.txn_date <= t),
  p as (select cash_category as cat, sum(debit - credit) as net from e where txn_date >= f and cash_category <> 'transfer' group by 1),
  g as (select cat, net, net > 0 or (net = 0) as inflow from p)
  select jsonb_build_object(
    'opening', (select coalesce(sum(debit-credit),0) from e where txn_date < f), 'closing', (select coalesce(sum(debit-credit),0) from e),
    'inflows', (select coalesce(sum(net),0) from g where net > 0), 'outflows', (select -coalesce(sum(net),0) from g where net < 0),
    'categories', (select coalesce(jsonb_agg(jsonb_build_object('category',cat,'amount',net) order by net desc),'[]') from g where net <> 0),
    'accounts', (select coalesce(jsonb_agg(jsonb_build_object('name',aname,'opening',o,'inflow',i,'outflow',u,'closing',o+i-u) order by code),'[]') from (
      select aid, aname, code, coalesce(sum(debit-credit) filter (where txn_date < f),0) o, coalesce(sum(debit) filter (where txn_date >= f),0) i, coalesce(sum(credit) filter (where txn_date >= f),0) u from e group by 1,2,3) q))
$$;

create or replace function app.rep_procurement(b uuid, f date, t date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with l as (
    select pi.*, p.supplier_id, case when pi.line_type='asset' then 'equipment' when pi.line_type='expense' then 'other' else i.item_type end as cat, coalesce(i.name, pi.description) as item, u.code as unit
    from public.purchase_items pi join public.purchases p on p.id = pi.purchase_id left join public.items i on i.id = pi.item_id left join public.units u on u.id = i.unit_id
    where p.business_id = b and p.purchase_date between f and t and p.status not in ('cancelled','rejected','pending')),
  p as (select * from public.purchases where business_id = b and purchase_date between f and t and status not in ('cancelled','rejected','pending'))
  select jsonb_build_object(
    'count', (select count(*) from p), 'total', (select coalesce(sum(total_amount),0) from p), 'received', (select coalesce(sum(received_value),0) from p),
    'paid', (select coalesce(sum(amount),0) from public.purchase_payments where business_id=b and voided_at is null and payment_date between f and t),
    'outstanding', (select coalesce(sum(received_value - amount_paid),0) from public.purchases where business_id = b),
    'by_category', (select coalesce(jsonb_agg(jsonb_build_object('category',cat,'amount',a) order by a desc),'[]') from (select cat, sum(landed_total) a from l group by 1) x),
    'by_supplier', (select coalesce(jsonb_agg(jsonb_build_object('supplier',name,'purchases',n,'amount',a,'outstanding',o) order by a desc),'[]') from (select s.name, count(*) n, sum(p.total_amount) a, sum(p.received_value - p.amount_paid) o from p join public.suppliers s on s.id = p.supplier_id group by 1) x),
    'by_item', (select coalesce(jsonb_agg(jsonb_build_object('item',item,'category',cat,'quantity',q,'unit',unit,'amount',a,'unit_cost',round(a/nullif(q,0),2)) order by a desc),'[]') from (select item, cat, unit, sum(base_quantity) q, sum(landed_total) a from l group by 1,2,3) x))
$$;

create or replace function app.rep_inventory(b uuid, f date, t date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with m as (
    select i.item_type, i.name, u.code as unit, i.id,
      coalesce(sum(m.quantity) filter (where m.movement_date < f),0) as opening, coalesce(sum(m.value) filter (where m.movement_date < f),0) as opening_value,
      coalesce(sum(m.quantity) filter (where m.movement_date >= f and m.movement_type in ('purchase_receipt','receipt_reversal')),0) as purchased,
      -coalesce(sum(m.quantity) filter (where m.movement_date >= f and m.movement_type in ('production_issue','production_return')),0) as issued,
      coalesce(sum(m.quantity) filter (where m.movement_date >= f and m.movement_type in ('production_output','production_reversal')),0) as produced,
      -coalesce(sum(m.quantity) filter (where m.movement_date >= f and m.movement_type in ('sale_dispatch','sale_return')),0) as sold,
      coalesce(sum(m.quantity) filter (where m.movement_date >= f and m.movement_type in ('damage','expiry','adjustment_in','adjustment_out','count_in','count_out','opening')),0) as adjusted,
      sum(m.quantity) as closing, sum(m.value) as closing_value
    from public.inventory_movements m join public.items i on i.id = m.item_id join public.units u on u.id = i.unit_id
    where m.business_id = b and m.movement_date <= t group by 1,2,3,4)
  select jsonb_build_object('items', coalesce((select jsonb_agg(to_jsonb(m) - 'id' order by name) from m),'[]'),
    'totals', coalesce((select jsonb_object_agg(item_type, jsonb_build_object('opening',o,'closing',c)) from (select item_type, sum(opening_value) o, sum(closing_value) c from m group by 1) x),'{}'))
$$;

create or replace function app.rep_production(b uuid, f date, t date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with pb as (select * from public.production_batches where business_id = b and status = 'approved' and production_date between f and t)
  select jsonb_build_object(
    'batches', (select count(*) from pb), 'total_cost', (select coalesce(sum(total_cost),0) from pb),
    'input_kg', (select coalesce(sum(input_weight_kg),0) from pb), 'output_kg', (select coalesce(sum(output_weight_kg),0) from pb),
    'loss_kg', (select coalesce(sum(loss_kg),0) from pb), 'wastage_kg', (select coalesce(sum(wastage_kg),0) from pb),
    'yield_pct', (select round(sum(output_weight_kg) / nullif(sum(input_weight_kg),0) * 100, 2) from pb where yield_pct is not null),
    'open_batches', (select count(*) from public.production_batches where business_id = b and status in ('draft','in_progress','submitted')),
    'costs', (select jsonb_build_object('Raw materials',coalesce(sum(material_cost),0),'Packaging',coalesce(sum(packaging_cost),0),'Labour',coalesce(sum(labour_cost),0),'Other processing',coalesce(sum(overhead_cost),0)) from pb),
    'by_product', (select coalesce(jsonb_agg(jsonb_build_object('product',name,'unit',unit,'batches',n,'expected',e,'quantity',q,'cost',c,'unit_cost',round(c/nullif(q,0),2)) order by c desc),'[]') from (
      select i.name, u.code as unit, count(*) n, sum(o.expected_qty) e, sum(o.actual_qty) q, sum(coalesce(o.total_cost,0)) c from public.production_outputs o join pb on pb.id = o.batch_id join public.items i on i.id = o.item_id join public.units u on u.id = i.unit_id group by 1,2) x),
    'materials', (select coalesce(jsonb_agg(jsonb_build_object('material',name,'category',item_type,'quantity',q,'unit',unit,'cost',c) order by c desc),'[]') from (
      select i.name, i.item_type, u.code as unit, sum(x.issued_qty) q, sum(x.total_cost) c from public.production_inputs x join pb on pb.id = x.batch_id join public.items i on i.id = x.item_id join public.units u on u.id = i.unit_id group by 1,2,3) y),
    'list', (select coalesce(jsonb_agg(jsonb_build_object('batch',batch_number,'date',production_date,'products',(select string_agg(i.name,', ') from public.production_outputs o join public.items i on i.id=o.item_id where o.batch_id=pb.id),'input_kg',input_weight_kg,'output_kg',output_weight_kg,'loss_kg',loss_kg,'wastage_kg',wastage_kg,'yield_pct',yield_pct,'cost',total_cost) order by production_date, batch_number),'[]') from pb))
$$;

create or replace function app.rep_sales(b uuid, f date, t date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with d as (  -- goods dispatched in the period, net of discounts
    select di.item_id, di.quantity, di.cost, s.net * di.quantity / s.quantity as revenue, o.customer_id, o.id as order_id, coalesce(o.delivery_state, c.state) as st, coalesce(o.delivery_country, c.country) as country, c.category, o.channel
    from public.sales_delivery_items di join public.sales_deliveries sd on sd.id = di.delivery_id join public.sales_order_items s on s.id = di.order_item_id join public.sales_orders o on o.id = sd.order_id join public.customers c on c.id = o.customer_id
    where sd.business_id = b and sd.dispatch_date between f and t),
  o as (select * from public.sales_orders where business_id = b and order_date between f and t and status <> 'cancelled'), pl as (select app.rep_pnl(b, f, t) as j)
  select jsonb_build_object(
    'net_sales', (select (j->>'net_revenue')::numeric from pl), 'gross_sales', (select (j->>'gross_sales')::numeric from pl), 'deductions', (select (j->>'deductions')::numeric from pl),
    'orders', (select count(*) from o), 'order_value', (select coalesce(sum(total_amount - adjusted_amount),0) from o), 'customers', (select count(distinct customer_id) from o),
    'new_customers', (select count(*) from public.customers where business_id = b and registered_on between f and t),
    'payments_received', (select coalesce(sum(amount),0) from public.customer_payments where business_id = b and voided_at is null and payment_date between f and t),
    'outstanding', (select coalesce(sum(total_amount-credited_amount-amount_paid),0) from public.invoices where business_id = b and status in ('sent','partially_paid')),
    'by_product', (select coalesce(jsonb_agg(jsonb_build_object('product',name,'quantity',q,'unit',unit,'revenue',round(r,2),'cost',c,'profit',round(r-c,2),'margin_pct',round((r-c)/nullif(r,0)*100,1)) order by r desc),'[]') from (select i.name, u.code as unit, sum(quantity) q, sum(revenue) r, sum(cost) c from d join public.items i on i.id = d.item_id join public.units u on u.id = i.unit_id group by 1,2) x),
    'by_category', (select coalesce(jsonb_agg(jsonb_build_object('category',category,'orders',n,'revenue',round(r,2)) order by r desc),'[]') from (select category, count(distinct order_id) n, sum(revenue) r from d group by 1) x),
    'by_location', (select coalesce(jsonb_agg(jsonb_build_object('location',loc,'orders',n,'revenue',round(r,2)) order by r desc),'[]') from (select case when country ilike 'nigeria' then coalesce(nullif(st,''),'Not stated') else coalesce(country,'Not stated') end loc, count(distinct order_id) n, sum(revenue) r from d group by 1) x),
    'by_customer', (select coalesce(jsonb_agg(jsonb_build_object('customer',full_name,'orders',n,'revenue',round(r,2)) order by r desc),'[]') from (select c.full_name, count(distinct order_id) n, sum(revenue) r from d join public.customers c on c.id = d.customer_id group by 1 order by 3 desc limit 50) x),
    'unpaid_invoices', (select coalesce(jsonb_agg(jsonb_build_object('invoice',i.invoice_no,'customer',c.full_name,'due',i.due_date,'days_overdue',greatest(app.today(b)-i.due_date,0),'balance',i.total_amount-i.credited_amount-i.amount_paid) order by i.due_date),'[]') from public.invoices i join public.customers c on c.id = i.customer_id where i.business_id = b and i.status in ('sent','partially_paid')))
$$;

create or replace function app.rep_expenses(b uuid, f date, t date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with e as (select x.*, c.name as cat, coalesce(d.name,'Not stated') as dept, p.full_name as staff from public.expenses x join public.expense_categories c on c.id = x.category_id left join public.departments d on d.id = x.department_id join public.profiles p on p.id = x.submitted_by where x.business_id = b and x.expense_date between f and t),
  a as (select * from e where status = 'approved')
  select jsonb_build_object('total', (select coalesce(sum(amount),0) from a), 'count', (select count(*) from a),
    'pending', (select coalesce(sum(amount),0) from e where status in ('pending','clarification')), 'pending_count', (select count(*) from e where status in ('pending','clarification')),
    'paid', (select coalesce(sum(amount),0) from public.expense_payments where business_id = b and voided_at is null and payment_date between f and t),
    'unpaid', (select coalesce(sum(amount-amount_paid),0) from a),
    'by_treatment', (select coalesce(jsonb_object_agg(treatment, s),'{}') from (select treatment, sum(amount) s from a group by 1) x),
    'by_category', (select coalesce(jsonb_agg(jsonb_build_object('category',cat,'count',n,'amount',s) order by s desc),'[]') from (select cat, count(*) n, sum(amount) s from a group by 1) x),
    'by_department', (select coalesce(jsonb_agg(jsonb_build_object('department',dept,'count',n,'amount',s) order by s desc),'[]') from (select dept, count(*) n, sum(amount) s from a group by 1) x),
    'by_staff', (select coalesce(jsonb_agg(jsonb_build_object('staff',staff,'count',n,'amount',s) order by s desc),'[]') from (select staff, count(*) n, sum(amount) s from a group by 1) x),
    'list', (select coalesce(jsonb_agg(jsonb_build_object('expense',expense_no,'date',expense_date,'description',description,'category',cat,'staff',staff,'status',status,'amount',amount,'paid',amount_paid) order by expense_date, expense_no),'[]') from e where status not in ('cancelled','rejected')))
$$;

create or replace function app.rep_months(b uuid, p_end date, p_n int) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg((app.rep_pnl(b, m, (m + interval '1 month - 1 day')::date) - 'lines') || jsonb_build_object('month', m,
      'money_in', (c.j->>'inflows')::numeric, 'money_out', (c.j->>'outflows')::numeric,
      'purchases', (select coalesce(sum(value),0) from public.goods_receipts g where g.business_id = b and g.reversed_at is null and g.receipt_date between m and (m + interval '1 month - 1 day')::date)) order by m), '[]')
  from (select generate_series(date_trunc('month', p_end) - make_interval(months => least(greatest(p_n,1),24) - 1), date_trunc('month', p_end), interval '1 month')::date as m) s
  cross join lateral (select app.rep_cash(b, m, (m + interval '1 month - 1 day')::date) as j) c
$$;

-- Assets = liabilities + equity, and stock on hand = stock in the books.
create or replace function app.rep_balance(b uuid, t date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with a as (select fa.code, fa.name, fa.account_type as ty, coalesce(sum(e.debit - e.credit),0) as net from public.financial_accounts fa left join public.financial_entries e on e.account_id = fa.id and e.txn_date <= t where fa.business_id = b group by 1,2,3)
  select jsonb_build_object('assets', (select sum(net) from a where ty='asset'), 'liabilities', (select -sum(net) from a where ty='liability'), 'equity', (select -sum(net) from a where ty='equity'),
    'retained_profit', (select -sum(net) from a where ty in ('income','expense')),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('type',ty,'code',code,'name',name,'amount',case when ty='asset' then net else -net end) order by code),'[]') from a where net <> 0 and ty in ('asset','liability','equity')),
    'stock_in_books', (select sum(net) from a where code in ('1200','1210','1220','1240')), 'stock_on_hand', (select coalesce(sum(value),0) from public.inventory_movements where business_id = b and movement_date <= t))
$$;

create or replace function app.run_report(b uuid, p_type text, f date, t date) returns jsonb
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
begin
  return case p_type when 'pnl' then app.rep_pnl(b,f,t) when 'cashflow' then app.rep_cash(b,f,t) when 'procurement' then app.rep_procurement(b,f,t) when 'inventory' then app.rep_inventory(b,f,t)
    when 'production' then app.rep_production(b,f,t) when 'sales' then app.rep_sales(b,f,t) when 'expenses' then app.rep_expenses(b,f,t) when 'balance' then app.rep_balance(b,t) when 'months' then app.rep_months(b,t,12) end;
end $$;

create or replace function public.get_report(p_type text, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare b uuid; v jsonb;
begin
  if p_type in ('pnl','cashflow','expenses','sales','balance','months') then b := app.guard('reports.financial'); else b := app.guard('reports.operations','reports.financial'); end if;
  if p_type in ('procurement','inventory','production') and not app.has_perm('costs.view') then raise exception 'You do not have permission to see costs.' using errcode='42501'; end if;
  if p_from is null or p_to is null or p_from > p_to then raise exception 'Choose a valid date range.'; end if;
  v := app.run_report(b, p_type, p_from, p_to); if v is null then raise exception 'Unknown report.'; end if; return v;
end $$;

-- ---------- Dashboard ----------
create or replace function public.get_dashboard(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('dashboard.view'); v_fin boolean := app.has_perm('reports.financial'); v_cost boolean := app.has_perm('costs.view'); c jsonb := app.rep_cash(b,p_from,p_to); s jsonb := app.rep_sales(b,p_from,p_to); pr jsonb := app.rep_production(b,p_from,p_to);
begin
  return jsonb_build_object(
    'pnl', case when v_fin then app.rep_pnl(b,p_from,p_to) - 'lines' end,
    'cash', case when v_fin then c - 'accounts' end,
    'months', case when v_fin then app.rep_months(b, p_to, 6) end,
    'sales', s - 'unpaid_invoices' - 'by_customer' - 'by_location' - case when v_cost then '' else 'by_product' end,
    'production', case when v_cost then pr - 'list' - 'materials' else pr - 'list' - 'materials' - 'costs' - 'total_cost' - 'by_product' end,
    'inventory', (select jsonb_build_object(
        'raw_value', case when v_cost then coalesce(sum(value) filter (where item_type='raw_material'),0) end, 'finished_value', case when v_cost then coalesce(sum(value) filter (where item_type='finished_good'),0) end, 'packaging_value', case when v_cost then coalesce(sum(value) filter (where item_type='packaging'),0) end,
        'raw_items', count(*) filter (where item_type='raw_material' and on_hand > 0), 'finished_items', count(*) filter (where item_type='finished_good' and on_hand > 0), 'packaging_items', count(*) filter (where item_type='packaging' and on_hand > 0),
        'low', count(*) filter (where stock_status='low'), 'out', count(*) filter (where stock_status='out'), 'reserved_items', count(*) filter (where reserved > 0),
        'alerts', (select coalesce(jsonb_agg(x),'[]') from (select id, name, unit, available, reorder_level, stock_status, item_type from public.v_stock where is_active and stock_status in ('low','out') order by stock_status desc, name limit 8) x)) from public.v_stock where is_active),
    'expenses', case when v_fin then (app.rep_expenses(b,p_from,p_to) - 'list' - 'by_staff') end,
    'payables', case when v_fin then (select coalesce(sum(received_value - amount_paid),0) from purchases where business_id = b) end,
    'approvals', (select count(*) from public.v_approvals),
    'recent', jsonb_build_object(
      'purchases', (select coalesce(jsonb_agg(x),'[]') from (select id, purchase_no as ref, supplier as title, total_amount as amount, status, purchase_date as date from public.v_purchases order by created_at desc limit 5) x),
      'expenses', (select coalesce(jsonb_agg(x),'[]') from (select id, expense_no as ref, description as title, amount, status, expense_date as date from public.v_expenses order by created_at desc limit 5) x),
      'production', (select coalesce(jsonb_agg(x),'[]') from (select id, batch_number as ref, products as title, total_cost as amount, status, production_date as date from public.v_batches order by created_at desc limit 5) x),
      'orders', (select coalesce(jsonb_agg(x),'[]') from (select id, order_no as ref, customer as title, total_amount as amount, status, order_date as date from public.v_orders order by created_at desc limit 5) x),
      'movements', (select coalesce(jsonb_agg(x),'[]') from (select id, item, item_id, movement_type, quantity, unit, warehouse, created_at from public.v_movements order by id desc limit 6) x),
      'activity', case when app.has_perm('audit.view') then (select coalesce(jsonb_agg(x),'[]') from (select id, staff, summary, created_at from public.v_audit order by id desc limit 8) x) end));
end $$;

-- ---------- Month end ----------
create or replace function app.snapshot(b uuid, m date) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_object_agg(x, app.run_report(b, x, m, (m + interval '1 month - 1 day')::date)) from unnest(array['pnl','cashflow','procurement','inventory','production','sales','expenses']) x
$$;

create or replace function public.period_close(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; m date := date_trunc('month', app.need(p,'month','Month')::date)::date;
begin
  v_prev := app.idem(b, p_key, 'period_close'); if v_prev is not null then return v_prev; end if;
  if (m + interval '1 month')::date > app.today(b) then raise exception 'You can only close a month after it has ended.'; end if;
  if exists (select 1 from reporting_periods where business_id = b and period_start = m and status='closed') then raise exception 'This month is already closed.'; end if;
  perform app.depreciate_assets(b, m);
  insert into reporting_periods(business_id, period_start, status, snapshot, generated_at, closed_by, closed_at) values (b, m, 'closed', app.snapshot(b,m), now(), auth.uid(), now())
    on conflict (business_id, period_start) do update set status='closed', snapshot = excluded.snapshot, generated_at = now(), closed_by = auth.uid(), closed_at = now();
  perform app.audit(b,'close','reporting_periods',null,to_char(m,'FMMonth YYYY') || ' closed');
  return app.done(p_key, jsonb_build_object('month', m));
end $$;

create or replace function public.period_reopen(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('finance.manage'); v_prev jsonb; m date := date_trunc('month', app.need(p,'month','Month')::date)::date;
begin
  if not app.is_owner() then raise exception 'Only the owner can reopen a closed month.' using errcode='42501'; end if;
  v_prev := app.idem(b, p_key, 'period_reopen'); if v_prev is not null then return v_prev; end if;
  update reporting_periods set status='open' where business_id = b and period_start = m and status='closed'; if not found then raise exception 'This month is not closed.'; end if;
  perform app.audit(b,'reopen','reporting_periods',null,to_char(m,'FMMonth YYYY') || ' reopened: ' || app.need(p,'reason','A reason'));
  return app.done(p_key, jsonb_build_object('month', m));
end $$;

-- ---------- Daily jobs (called by the scheduler with the service role) ----------
create or replace function public.run_daily_jobs() returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b record; r record; v_today date; m date; v_over int := 0; v_maint int := 0; v_dep int := 0; v_rep int := 0; v_exp int := 0;
begin
  for b in select * from businesses loop
    v_today := app.today(b.id); m := (date_trunc('month', v_today) - interval '1 month')::date;
    for r in select i.*, c.full_name from invoices i join customers c on c.id = i.customer_id where i.business_id = b.id and i.status in ('sent','partially_paid') and i.due_date < v_today and i.overdue_notified_at is null for update of i loop
      perform app.notify(b.id,'invoices.view','overdue_invoice','Invoice ' || r.invoice_no || ' is overdue', r.full_name || ' owes ' || app.naira(r.total_amount-r.credited_amount-r.amount_paid), '/invoices/' || r.id, 'overdue:' || r.id);
      update invoices set overdue_notified_at = now() where id = r.id; v_over := v_over + 1;
    end loop;
    for r in select * from assets where business_id = b.id and status <> 'disposed' and next_maintenance <= v_today + 7 loop
      perform app.notify(b.id,'assets.manage','equipment_maintenance',r.name || ' is due for maintenance', 'Due ' || to_char(r.next_maintenance,'DD Mon YYYY'), '/assets/' || r.id, 'maint:' || r.id || ':' || r.next_maintenance); v_maint := v_maint + 1; end loop;
    for r in select distinct l.id, l.lot_number, l.expiry_date, i.name, i.id as iid from inventory_lots l join inventory_balances ib on ib.lot_id = l.id and ib.quantity > 0 join items i on i.id = l.item_id where l.business_id = b.id and l.expiry_date <= v_today + 14 loop
      perform app.notify(b.id,'inventory.view','low_inventory',r.name || case when r.expiry_date < v_today then ' has expired stock' else ' is close to expiry' end, 'Batch ' || r.lot_number || ', expiry ' || to_char(r.expiry_date,'DD Mon YYYY'), '/inventory/items/' || r.iid, 'expiry:' || r.id); v_exp := v_exp + 1; end loop;
    v_dep := v_dep + app.depreciate_assets(b.id, m);
    if exists (select 1 from financial_transactions where business_id = b.id and txn_date < (m + interval '1 month')) and not exists (select 1 from reporting_periods where business_id = b.id and period_start = m) then
      insert into reporting_periods(business_id, period_start, snapshot, generated_at) values (b.id, m, app.snapshot(b.id,m), now());
      perform app.notify(b.id,'reports.financial','monthly_report','Your ' || to_char(m,'FMMonth YYYY') || ' report is ready', 'See profit, cash, stock and sales for the month.', '/reports/pnl?range=custom&from=' || m || '&to=' || (m + interval '1 month - 1 day')::date, 'month:' || m); v_rep := v_rep + 1;
    end if;
    delete from notifications where business_id = b.id and read_at < now() - interval '90 days';
  end loop;
  delete from idempotency_keys where created_at < now() - interval '180 days';
  return jsonb_build_object('overdue', v_over, 'maintenance', v_maint, 'expiring', v_exp, 'depreciation', v_dep, 'reports', v_rep);
end $$;

-- Once somebody decides a request, the "needs approval" notice stops shouting at everyone else.
create or replace function app.clear_request_notice() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_no text := to_jsonb(new)->>tg_argv[0];
begin
  if new.status is distinct from old.status and old.status in ('pending','submitted','clarification') then
    update public.notifications set read_at = now() where business_id = new.business_id and type in ('pending_approval','new_expense') and read_at is null and title like '%' || v_no || ' needs approval';
  end if;
  return null;
end $$;
create index notifications_open_requests on public.notifications(business_id) where type in ('pending_approval','new_expense') and read_at is null;
create trigger clear_notice after update of status on public.purchases for each row execute function app.clear_request_notice('purchase_no');
create trigger clear_notice after update of status on public.expenses for each row execute function app.clear_request_notice('expense_no');
create trigger clear_notice after update of status on public.stock_adjustments for each row execute function app.clear_request_notice('adjustment_no');
create trigger clear_notice after update of status on public.stock_counts for each row execute function app.clear_request_notice('count_no');
create trigger clear_notice after update of status on public.production_batches for each row execute function app.clear_request_notice('batch_number');

-- ===== 20260101000600_access.sql =====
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

-- ===== 20270102000100_factory.sql =====
-- =====================================================================
-- 7. Factory: configurable stages, bag assignments, processed stock,
--    packing sessions, material costing and pack prices.
--
-- raw material lot -> job (bag) -> daily output -> processed lot
--    -> packing session(s) -> finished packs -> sale
--
-- Adds to the existing ledgers; nothing already recorded is changed.
-- Safe to run once on a live database. A second run stops at the first line.
-- =====================================================================
do $$ begin if to_regclass('public.products') is not null then raise exception 'The factory update is already installed. Nothing was changed.'; end if; end $$;

-- ---------- Small edits to existing functions, checked as they are made ----------
create function app.patch(p_fn regprocedure, variadic p_pairs text[]) returns void language plpgsql set search_path = '' as $$
declare s text := replace(pg_get_functiondef(p_fn), chr(13), ''); i int := 1; v_find text;
begin
  while i < array_length(p_pairs, 1) loop
    -- Spacing is ignored: text pasted into a browser can arrive with other line endings or indents
    v_find := regexp_replace(regexp_replace(p_pairs[i], '([^[:alnum:]_[:space:]])', '\\\1', 'g'), '[[:space:]]+', '\\s+', 'g');
    if s !~ v_find then raise exception 'Could not update %: "%" not found.', p_fn, left(p_pairs[i], 80); end if;
    s := regexp_replace(s, v_find, replace(p_pairs[i+1], '\', '\\'), 'g'); i := i + 2;
  end loop;
  execute s;
end $$;

-- ---------- Existing tables ----------
alter table public.items drop constraint items_item_type_check, add constraint items_item_type_check check (item_type in ('raw_material','packaging','finished_good','supply','processed'));
alter table public.item_categories drop constraint item_categories_item_type_check, add constraint item_categories_item_type_check check (item_type in ('raw_material','packaging','finished_good','supply','processed'));
alter table public.inventory_movements drop constraint inventory_movements_movement_type_check, drop constraint inventory_movements_quantity_check;
alter table public.inventory_movements add constraint inventory_movements_movement_type_check check (movement_type in (
    'opening','purchase_receipt','receipt_reversal','production_issue','production_return','production_output','production_reversal','sale_dispatch','sale_return','transfer_out','transfer_in',
    'adjustment_in','adjustment_out','damage','expiry','count_in','count_out','packing_issue','packing_output','packing_reversal','cost_adjustment','write_down')),
  add constraint inventory_movements_quantity_check check (quantity <> 0 or movement_type in ('cost_adjustment','write_down'));
alter table public.product_cost_records alter column batch_id drop not null;
alter table public.product_prices add column previous_price numeric(18,2), add column below_cost_confirmed boolean not null default false;

-- ---------- Process types and products ----------
-- fields: [{"key","label","type":"text|number|check","required"}] extra boxes shown on that stage's forms
create table public.process_types (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id),
  name text not null check (length(trim(name)) > 1), kind text not null default 'processing' check (kind in ('processing','packing')),
  one_at_a_time boolean not null default false,      -- a worker finishes one bag before taking another
  needs_worker boolean not null default false, needs_equipment boolean not null default false,
  multi_day boolean not null default false, records_loss boolean not null default true,
  uses_consumables boolean not null default false, may_gain boolean not null default false,   -- soaking or mixing can add weight
  fields jsonb not null default '[]', is_active boolean not null default true, sort int not null default 100,
  unique (business_id, name)
);
create table public.products (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id),
  name text not null check (length(trim(name)) > 1), category_id uuid references public.item_categories(id),
  raw_item_id uuid not null references public.items(id),
  base_item_id uuid not null references public.items(id),        -- what is packed: last stage's output, or the raw material itself
  expected_yield_pct numeric(9,4) check (expected_yield_pct > 0),
  packing_type_id uuid references public.process_types(id), packing_needs_approval boolean not null default false,
  notes text, is_active boolean not null default true,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create unique index products_name_uq on public.products(business_id, lower(trim(name)));
create index products_base_idx on public.products(base_item_id);
create table public.product_stages (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id),
  product_id uuid not null references public.products(id), seq int not null, process_type_id uuid not null references public.process_types(id),
  name text not null, output_item_id uuid not null references public.items(id),
  is_optional boolean not null default false, multi_day boolean not null default false, needs_worker boolean not null default false,
  needs_equipment boolean not null default false, records_loss boolean not null default true,
  stock_daily boolean not null default true,          -- each day's output enters processed stock at once; false = when the job is finished
  needs_approval boolean not null default false,
  expected_yield_pct numeric(9,4) check (expected_yield_pct > 0), max_days int not null default 4 check (max_days > 0),
  is_active boolean not null default true
);
create index product_stages_product_idx on public.product_stages(product_id, seq);

-- ---------- Jobs: one bag (or one load) given to one person at one stage ----------
create table public.production_jobs (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), job_no text not null,
  product_id uuid not null references public.products(id), stage_id uuid not null references public.product_stages(id), process_type_id uuid not null references public.process_types(id),
  bag_ref text not null, input_item_id uuid not null references public.items(id), output_item_id uuid not null references public.items(id),
  warehouse_id uuid not null references public.warehouses(id), worker_id uuid references public.staff(id), asset_id uuid references public.assets(id),
  original_qty numeric(18,4) not null check (original_qty > 0), leftover_qty numeric(18,4) not null default 0 check (leftover_qty >= 0),
  output_qty numeric(18,4) not null default 0 check (output_qty >= 0), loss_qty numeric(18,4),
  input_cost numeric(18,2) not null default 0, extra_cost numeric(18,2) not null default 0, stocked_cost numeric(18,2) not null default 0,
  output_lot_id uuid references public.inventory_lots(id),
  started_on date not null, completed_on date, one_at_a_time boolean not null default false,
  status text not null default 'active' check (status in ('active','submitted','completed','cancelled')),
  custom jsonb not null default '{}', notes text, loss_note text, review_note text,
  approved_by uuid references public.profiles(id), approved_at timestamptz,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (business_id, job_no), check (completed_on is null or completed_on >= started_on)
);
create unique index jobs_one_bag_per_worker on public.production_jobs(worker_id) where status = 'active' and one_at_a_time;
create unique index jobs_bag_ref_uq on public.production_jobs(stage_id, lower(bag_ref)) where status <> 'cancelled';
create index jobs_status_idx on public.production_jobs(business_id, status, started_on desc);
create index jobs_worker_idx on public.production_jobs(worker_id);

-- What went into a job: the main material (is_main) and any consumables
create table public.job_inputs (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), job_id uuid not null references public.production_jobs(id),
  item_id uuid not null references public.items(id), lot_id uuid references public.inventory_lots(id), is_main boolean not null default false,
  quantity numeric(18,4) not null check (quantity >= 0), cost numeric(18,2) not null, used_on date not null,
  created_by uuid references public.profiles(id), created_at timestamptz not null default clock_timestamp()
);
create index job_inputs_job_idx on public.job_inputs(job_id); create index job_inputs_lot_idx on public.job_inputs(lot_id);
create table public.job_entries (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), job_id uuid not null references public.production_jobs(id),
  entry_date date not null, staff_id uuid references public.staff(id), asset_id uuid references public.assets(id),
  input_qty numeric(18,4) check (input_qty >= 0), output_qty numeric(18,4) not null check (output_qty >= 0), loss_qty numeric(18,4) not null default 0 check (loss_qty >= 0),
  custom jsonb not null default '{}', note text, voided_at timestamptz, voided_by uuid references public.profiles(id), void_reason text,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(), check (output_qty > 0 or loss_qty > 0 or input_qty > 0)
);
create index job_entries_job_idx on public.job_entries(job_id); create index job_entries_date_idx on public.job_entries(business_id, entry_date);
-- Direct money costs of processing. Never salaries: those are operating expenses.
create table public.job_costs (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), job_id uuid not null references public.production_jobs(id),
  kind text not null check (kind in ('processing','transport','other')), description text not null, amount numeric(18,2) not null check (amount > 0), cost_date date not null,
  paid_from uuid references public.financial_accounts(id), created_by uuid references public.profiles(id), created_at timestamptz not null default now()
);
create index job_costs_job_idx on public.job_costs(job_id);

-- ---------- Packing ----------
create table public.pack_sizes (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), product_id uuid not null references public.products(id),
  item_id uuid not null unique references public.items(id), quantity numeric(18,4) not null check (quantity > 0),   -- base units in one pack
  packaging_cost numeric(18,2) check (packaging_cost >= 0),                                        -- null = worked out from the packaging materials
  other_costs jsonb not null default '[]', min_price numeric(18,2) check (min_price > 0),
  is_active boolean not null default true, created_at timestamptz not null default now(), updated_at timestamptz not null default now(), unique (product_id, quantity)
);
create table public.packing_sessions (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), session_no text not null,
  kind text not null default 'pack' check (kind in ('pack','repack')), product_id uuid not null references public.products(id),
  source_item_id uuid not null references public.items(id), source_lot_id uuid references public.inventory_lots(id),
  warehouse_id uuid not null references public.warehouses(id), to_warehouse_id uuid not null references public.warehouses(id), container_id uuid,
  pack_date date not null, staff_id uuid references public.staff(id),
  opened_qty numeric(18,4) not null default 0, recovered_qty numeric(18,4),                       -- repacking only
  material_qty numeric(18,4) not null default 0, material_cost numeric(18,2) not null default 0,   -- inside the new packs
  wastage_qty numeric(18,4) not null default 0 check (wastage_qty >= 0), wastage_cost numeric(18,2) not null default 0, wastage_reason text,
  leftover_qty numeric(18,4) not null default 0, leftover_cost numeric(18,2) not null default 0, leftover_lot_id uuid references public.inventory_lots(id),
  old_packaging_cost numeric(18,2) not null default 0, packaging_cost numeric(18,2) not null default 0, remaining_after numeric(18,4),
  status text not null default 'submitted' check (status in ('submitted','completed','rejected','reversed')),
  custom jsonb not null default '{}', notes text, review_note text, approved_by uuid references public.profiles(id), approved_at timestamptz,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(), unique (business_id, session_no)
);
create index packing_date_idx on public.packing_sessions(business_id, pack_date desc); create index packing_lot_idx on public.packing_sessions(source_lot_id);
create table public.packing_sources (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), session_id uuid not null references public.packing_sessions(id),
  item_id uuid not null references public.items(id), lot_id uuid references public.inventory_lots(id), quantity numeric(18,4) not null check (quantity > 0), cost numeric(18,2) not null default 0, planned boolean not null default false
);
create index packing_sources_session_idx on public.packing_sources(session_id); create index packing_sources_lot_idx on public.packing_sources(lot_id);
create table public.packing_lines (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), session_id uuid not null references public.packing_sessions(id),
  item_id uuid not null references public.items(id), pack_qty numeric(18,4) not null, packs numeric(18,4) not null check (packs > 0), material_qty numeric(18,4) not null,
  material_cost numeric(18,2) not null default 0, packaging_cost numeric(18,2) not null default 0, expiry_date date, lot_id uuid references public.inventory_lots(id), unique (session_id, item_id)
);
create table public.packing_materials (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), session_id uuid not null references public.packing_sessions(id),
  item_id uuid not null references public.items(id), planned_qty numeric(18,4) not null default 0, quantity numeric(18,4) not null check (quantity >= 0), cost numeric(18,2) not null default 0, unique (session_id, item_id)
);

-- ---------- Drums, sacks and where they stand ----------
create table public.storage_containers (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), warehouse_id uuid not null references public.warehouses(id),
  kind text not null, ref text not null, location text, is_active boolean not null default true, created_at timestamptz not null default now()
);
create unique index containers_ref_uq on public.storage_containers(business_id, lower(ref));
alter table public.packing_sessions add foreign key (container_id) references public.storage_containers(id);
create table public.stock_placements (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), lot_id uuid not null references public.inventory_lots(id),
  warehouse_id uuid not null references public.warehouses(id), container_id uuid not null references public.storage_containers(id),
  stored_qty numeric(18,4) not null check (stored_qty > 0), quantity numeric(18,4) not null check (quantity >= 0), stored_on date not null, note text,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now()
);
create index placements_lot_idx on public.stock_placements(lot_id) where quantity > 0;

-- ---------- Costs and write-downs ----------
-- Append-only: approving a new one closes the last. Batch costs are never touched.
create table public.standard_costs (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), product_id uuid not null references public.products(id), item_id uuid not null references public.items(id),
  method text not null check (method in ('last_month','last_30','last_60','period','manual')), from_date date, to_date date,
  records int not null default 0, input_cost numeric(18,2), output_qty numeric(18,4), unit_cost numeric(18,4) not null check (unit_cost >= 0), previous_cost numeric(18,4), included jsonb not null default '[]', note text,
  approved_by uuid references public.profiles(id), effective_from timestamptz not null default now(), effective_to timestamptz
);
create unique index standard_costs_current_uq on public.standard_costs(product_id) where effective_to is null;
create table public.inventory_writedowns (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), writedown_no text not null, item_id uuid not null references public.items(id),
  writedown_date date not null, unit_value numeric(18,4) not null check (unit_value >= 0), quantity numeric(18,4) not null, cost_before numeric(18,2) not null, amount numeric(18,2) not null check (amount > 0), reason text not null,
  status text not null default 'pending' check (status in ('pending','approved','rejected')), requested_by uuid not null references public.profiles(id), decided_by uuid references public.profiles(id), decided_at timestamptz, decision_note text,
  created_at timestamptz not null default now(), unique (business_id, writedown_no)
);

-- A lot remembers where it came from
alter table public.inventory_lots add column supplier_id uuid references public.suppliers(id), add column receipt_id uuid references public.goods_receipts(id),
  add column job_id uuid references public.production_jobs(id), add column packing_id uuid references public.packing_sessions(id), add column source_lot_id uuid references public.inventory_lots(id);
alter table public.product_cost_records add column packing_id uuid references public.packing_sessions(id);
create index lots_source_idx on public.inventory_lots(source_lot_id) where source_lot_id is not null;

-- ---------- Permissions, accounts and standard process types for every business ----------
insert into public.permissions(code, module, label, sort) values
 ('production.setup','Production','Set up products, stages and processes',43),
 ('production.record','Production','Record daily output on their own bags',44),
 ('costs.approve','Costing & pricing','Approve standard costs and stock write-downs',53);
create function app.seed_factory() returns trigger language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := new.id;
begin
  insert into document_sequences(business_id, doc_type, prefix, padding) values (b,'job','JOB-',5),(b,'bag','BAG-',4),(b,'packing','PACK-',5),(b,'repack','RPK-',5),(b,'writedown','WD-',4) on conflict do nothing;
  insert into financial_accounts(business_id, code, name, account_type, report_section, is_cash, is_system) values
    (b,'1225','Processed stock, not packed','asset','inventory',false,true),(b,'5300','Stock write-downs','expense','cogs',false,true) on conflict do nothing;
  insert into process_types(business_id, name, kind, one_at_a_time, needs_worker, needs_equipment, multi_day, records_loss, uses_consumables, may_gain, fields, sort) values
    (b,'Picking','processing',true,true,false,true,false,false,false,'[]',1),
    (b,'Sorting','processing',false,true,false,true,true,false,false,'[]',2),
    (b,'Grinding','processing',false,true,true,false,true,false,false,'[]',3),
    (b,'Frying','processing',false,true,true,false,true,true,true,'[]',4),
    (b,'Mixing','processing',false,true,false,false,true,true,true,'[]',5),
    (b,'Preparation','processing',false,true,false,false,true,false,true,'[]',6),
    (b,'Cooling','processing',false,false,false,false,true,false,false,'[]',7),
    (b,'Liquid transfer','processing',false,true,false,false,true,false,false,'[]',8),
    (b,'Packaging','packing',false,false,false,false,true,false,false,'[]',20),
    (b,'Bottling','packing',false,false,false,false,true,false,false,'[]',21) on conflict do nothing;
  return new;
end $$;
create trigger seed_factory after insert on public.businesses for each row execute function app.seed_factory();
create function app.seed_factory_role() returns trigger language plpgsql security definer set search_path = public, app, pg_temp as $$
begin
  insert into role_permissions(role_id, permission_code) select new.id, x from unnest(case new.key when 'general_manager' then array['production.setup','costs.approve'] when 'factory_manager' then array['production.setup'] when 'production_supervisor' then array['reports.operations'] when 'production_staff' then array['production.record'] else '{}'::text[] end) x on conflict do nothing;
  return new;
end $$;
create trigger seed_factory_role after insert on public.roles for each row execute function app.seed_factory_role();
-- businesses that already exist: same function, run through a harmless one-off trigger
create trigger seed_now after update on public.businesses for each row execute function app.seed_factory(); update public.businesses set name = name; drop trigger seed_now on public.businesses;
create trigger seed_now after update on public.roles for each row execute function app.seed_factory_role(); update public.roles set name = name; drop trigger seed_now on public.roles;

-- ---------- Existing functions learn about processed stock and material lots ----------
create or replace function app.inv_acc(p_type text) returns text language sql immutable set search_path = '' as $$
  select case p_type when 'raw_material' then '1200' when 'packaging' then '1210' when 'finished_good' then '1220' when 'processed' then '1225' else '1240' end $$;
-- Each delivery line of raw material becomes its own lot, so a bag can be traced to its supplier and price
select app.patch('public.purchase_receive(jsonb,uuid)',
  $q$if v_type = 'finished_good' then$q$, $q$if v_type in ('finished_good','raw_material','processed') then$q$,
  $q$values (b, i.item_id, v_no, v_date, v_base, round(v_val / v_base, 4))$q$,
  $q$values (b, i.item_id, v_no || (select case when count(*) > 0 then '-' || count(*) + 1 else '' end from inventory_lots x where x.business_id = b and x.item_id = i.item_id and (x.lot_number = v_no or x.lot_number like v_no || '-%')), v_date, v_base, round(v_val / v_base, 4))$q$,
  $q$returning id into v_aid;
      else v_aid := null;$q$, $q$returning id into v_aid;
        update inventory_lots set supplier_id = r.supplier_id, receipt_id = v_rec where id = v_aid;
      else v_aid := null;$q$);
-- Stock from before lots existed is the oldest, so it goes first
select app.patch('app.stock_issue(uuid,uuid,uuid,text,numeric,text,uuid,date,text,boolean)', 'l.expiry_date nulls last, l.production_date, l.created_at', 'l.expiry_date nulls last, l.production_date nulls first, l.created_at');
select app.patch('app.apply_adjustment(uuid)', $q$if v_type = 'finished_good' and v_lot is null then$q$, $q$if v_type in ('finished_good','raw_material','processed') and v_lot is null then$q$,
  $q$if v_type = 'finished_good' and a.lot_id is null then$q$, $q$if a.lot_id is null then$q$, 'l.expiry_date nulls last, l.production_date, ib.id', 'l.expiry_date nulls last, l.production_date nulls first, ib.id');
select app.patch('public.count_start(jsonb,uuid)', $q$i.item_type <> 'finished_good'$q$, $q$i.item_type not in ('finished_good','processed')$q$);
select app.patch('app.complete_batch(uuid)', $q$it.item_type in ('raw_material','finished_good')$q$, $q$it.item_type in ('raw_material','finished_good','processed')$q$);
select app.patch('app.rep_balance(uuid,date)', $q$code in ('1200','1210','1220','1240')$q$, $q$code in ('1200','1210','1220','1225','1240')$q$);
select app.patch('app.rep_inventory(uuid,date,date)', $q$('production_issue','production_return')$q$, $q$('production_issue','production_return','packing_issue') or (m.movement_date >= f and m.movement_type = 'packing_reversal' and i.item_type <> 'finished_good')$q$,
  $q$('production_output','production_reversal')$q$, $q$('production_output','production_reversal','packing_output') or (m.movement_date >= f and m.movement_type = 'packing_reversal' and i.item_type = 'finished_good')$q$);
-- Unused material can now come from several lots: give back the last one taken first
create or replace function public.batch_return(p jsonb, p_key uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage','inventory.adjust'); v_prev jsonb; r production_batches; i production_inputs; v_qty numeric; v_val numeric; v_type text; v_date date := app.today(b); x record; v_left numeric; v_vleft numeric; q numeric; v numeric;
begin
  v_prev := app.idem(b, p_key, 'batch_return'); if v_prev is not null then return v_prev; end if;
  r := app.batch_lock(b, app.uid(p,'batch_id'), 'in_progress'); v_qty := round(app.num(p,'quantity'),4);
  select * into i from production_inputs where id = app.uid(p,'input_id') and batch_id = r.id for update;
  if not found then raise exception 'Material was not found on this batch.'; end if;
  if coalesce(v_qty,0) <= 0 or v_qty > i.issued_qty then raise exception 'You can return up to %.', app.qty(i.issued_qty); end if;
  v_val := case when v_qty = i.issued_qty then i.total_cost else round(i.total_cost * v_qty / i.issued_qty, 2) end;
  select item_type into v_type from items where id = i.item_id; v_left := v_qty; v_vleft := v_val;
  for x in select lot_id, -sum(quantity) as n from inventory_movements where source_type='production_batch' and source_id = r.id and item_id = i.item_id and movement_type in ('production_issue','production_return') group by 1 having -sum(quantity) > 0 order by max(id) desc loop
    exit when v_left <= 0; q := least(v_left, x.n); v := case when q = v_left then v_vleft else round(v_val * q / v_qty, 2) end;
    perform app.stock_in(b, i.item_id, r.warehouse_id, x.lot_id, 'production_return', q, v, 'production_batch', r.id, v_date, r.batch_number); v_left := v_left - q; v_vleft := v_vleft - v;
  end loop;
  if v_left > 0 then raise exception 'That is more than was taken from the store.'; end if;
  update production_inputs set issued_qty = issued_qty - v_qty, planned_qty = issued_qty - v_qty, total_cost = total_cost - v_val where id = i.id;
  perform app.post(b, v_date, 'production_issue', 'Unused material returned from ' || r.batch_number, 'production_batch', r.id, jsonb_build_array(jsonb_build_object('a',app.inv_acc(v_type),'d',v_val), jsonb_build_object('a','1230','c',v_val)), 'return:' || p_key);
  perform app.audit(b,'return','production_batches',r.id,app.qty(v_qty) || ' returned to store from ' || r.batch_number);
  return app.done(p_key, jsonb_build_object('id', r.id));
end $$;

-- ---------- Shared helpers ----------
-- How many units of b equal one unit of a, or null when they cannot be compared (a bag and a litre)
create function app.unit_ratio(p_a uuid, p_b uuid) returns numeric language sql stable security definer set search_path = '' as $$
  select case when a.unit_id = c.unit_id then 1 when ua.dimension = uc.dimension and ua.factor is not null and uc.factor is not null then ua.factor / uc.factor
    when app.item_weight(a.id, 1) is not null and uc.dimension = 'mass' then app.item_weight(a.id, 1) / uc.factor end
  from public.items a join public.units ua on ua.id = a.unit_id, public.items c join public.units uc on uc.id = c.unit_id where a.id = p_a and c.id = p_b $$;
-- Keeps only the extra boxes set up for this process, and insists on the required ones
create function app.check_custom(p_type uuid, p_values jsonb) returns jsonb language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare f jsonb; v_out jsonb := '{}'; v text;
begin
  for f in select * from jsonb_array_elements((select fields from process_types where id = p_type)) loop
    v := nullif(trim(p_values->>(f->>'key')), '');
    if v is null and coalesce((f->>'required')::boolean, false) then raise exception '% is required.', f->>'label'; end if;
    if v is not null and f->>'type' = 'number' then perform app.num(p_values, f->>'key'); end if;
    if v is not null then v_out := v_out || jsonb_build_object(f->>'key', left(v, 500)); end if;
  end loop;
  return v_out;
end $$;
-- Materials a stage may start from. An optional stage before it may have been skipped. p_seq null = packing.
create function app.stage_inputs(p_product uuid, p_seq int) returns uuid[] language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare s record; v uuid[] := '{}';
begin
  for s in select * from product_stages where product_id = p_product and is_active and (p_seq is null or seq < p_seq) order by seq desc loop
    v := v || s.output_item_id; if not s.is_optional then return v; end if; end loop;
  return v || (select raw_item_id from products where id = p_product);
end $$;
create function app.job_lock(b uuid, p_id uuid, variadic p_status text[]) returns production_jobs language plpgsql security definer set search_path = public, app, pg_temp as $$
declare j production_jobs;
begin
  select * into j from production_jobs where id = p_id and business_id = b for update;
  if not found then raise exception 'That bag was not found.'; end if;
  if not j.status = any(p_status) then raise exception '% is %, so this cannot be done.', j.bag_ref, case j.status when 'submitted' then 'waiting for approval' else j.status end; end if;
  return j;
end $$;

-- ---------- Cost corrections ----------
-- Output enters stock before the final yield is known, at an estimated cost. When the real cost is known every
-- kilo is brought to it: what is left in the store, what was packed or processed further, and what was sold.
-- Quantities and the original movements stay as they were; each change is a movement of its own.
-- Returns ledger lines (debits) that add up to p_new - p_old.
create function app.reprice_lot(b uuid, p_lot uuid, p_qty numeric, p_old numeric, p_new numeric, p_date date, p_src text, p_src_id uuid) returns jsonb
language plpgsql security definer set search_path = public, app, pg_temp as $$
declare u numeric := p_new / p_qty; v_lines jsonb := '[]'; v_used numeric := 0; x record; d numeric; v_type text; v_item uuid; v_down boolean; s record; v_left numeric; v_n int; k int; dl numeric; v_all numeric;
begin
  if p_new = p_old then return v_lines; end if;
  select l.item_id, i.item_type into v_item, v_type from inventory_lots l join items i on i.id = l.item_id where l.id = p_lot; perform app.lock_item(v_item);
  select exists (select 1 from inventory_movements where lot_id = p_lot and movement_type = 'write_down') into v_down;
  for x in select * from inventory_balances where lot_id = p_lot and quantity > 0 order by id for update loop
    d := greatest(case when v_down then round((p_new - p_old) * x.quantity / p_qty, 2) else round(x.quantity * u, 2) - x.value end, -x.value); continue when d = 0;
    update inventory_balances set value = value + d, updated_at = now() where id = x.id;
    insert into inventory_movements(business_id, item_id, warehouse_id, lot_id, movement_type, quantity, value, balance_after, movement_date, source_type, source_id, reason, created_by)
      values (b, v_item, x.warehouse_id, p_lot, 'cost_adjustment', 0, d, x.quantity, p_date, p_src, p_src_id, 'Real cost known', auth.uid());
    v_lines := v_lines || jsonb_build_object('a', app.inv_acc(v_type), 'd', d); v_used := v_used + d;
  end loop;
  for x in select ps.* from packing_sources ps join packing_sessions s2 on s2.id = ps.session_id where ps.lot_id = p_lot and not ps.planned and s2.status = 'completed' order by ps.id for update of ps loop
    d := round(x.quantity * u, 2) - x.cost; continue when d = 0;
    update packing_sources set cost = cost + d where id = x.id; v_used := v_used + d;
    select * into s from packing_sessions where id = x.session_id for update; v_all := s.material_qty + s.wastage_qty + s.leftover_qty; v_left := d;
    dl := round(d * s.wastage_qty / v_all, 2); if dl <> 0 then v_lines := v_lines || jsonb_build_object('a','5200','d',dl); v_left := v_left - dl; update packing_sessions set wastage_cost = wastage_cost + dl where id = s.id; end if;
    if s.leftover_qty > 0 then dl := round(d * s.leftover_qty / v_all, 2); v_left := v_left - dl; update packing_sessions set leftover_cost = leftover_cost + dl where id = s.id;
      v_lines := v_lines || app.reprice_lot(b, s.leftover_lot_id, s.leftover_qty, s.leftover_cost, s.leftover_cost + dl, p_date, p_src, p_src_id); end if;
    update packing_sessions set material_cost = material_cost + v_left where id = s.id;
    select count(*) into v_n from packing_lines where session_id = s.id; k := 0; d := v_left;
    for x in select * from packing_lines where session_id = s.id order by id loop
      k := k + 1; dl := case when k = v_n then v_left else round(d * x.material_qty / s.material_qty, 2) end; v_left := v_left - dl; continue when dl = 0;
      update packing_lines set material_cost = material_cost + dl where id = x.id;
      update product_cost_records set raw_materials = raw_materials + dl, total = total + dl, unit_production_cost = round((raw_materials + dl) / quantity, 4), unit_cost = round((total + dl) / quantity, 4) where lot_id = x.lot_id;
      v_lines := v_lines || app.reprice_lot(b, x.lot_id, x.packs, x.material_cost + x.packaging_cost, x.material_cost + x.packaging_cost + dl, p_date, p_src, p_src_id);
    end loop;
  end loop;
  for x in select ji.*, j.status, j.output_lot_id, j.output_qty, j.stocked_cost from job_inputs ji join production_jobs j on j.id = ji.job_id where ji.lot_id = p_lot and ji.quantity > 0 and j.status <> 'cancelled' order by ji.id loop
    d := round(x.quantity * u, 2) - x.cost; continue when d = 0; v_used := v_used + d;
    update job_inputs set cost = cost + d where id = x.id; update production_jobs set input_cost = input_cost + d where id = x.job_id;
    if x.status <> 'completed' then v_lines := v_lines || jsonb_build_object('a','1230','d',d);
    elsif x.output_qty = 0 then v_lines := v_lines || jsonb_build_object('a','5200','d',d);
    else update production_jobs set stocked_cost = stocked_cost + d where id = x.job_id; v_lines := v_lines || app.reprice_lot(b, x.output_lot_id, x.output_qty, x.stocked_cost, x.stocked_cost + d, p_date, p_src, p_src_id); end if;
  end loop;
  update inventory_lots set unit_cost = round(u, 4) where id = p_lot;
  -- already sold, damaged or used elsewhere
  return v_lines || jsonb_build_object('a','5100','d', p_new - p_old - v_used);
end $$;

-- ---------- Set-up ----------
create function public.process_type_save(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.setup'); v_prev jsonb; v_id uuid := app.uid(p,'id'); f jsonb; v_fields jsonb := '[]'; v_name text := app.need(p,'name','The name'); k text;
begin
  v_prev := app.idem(b, p_key, 'process_type_save'); if v_prev is not null then return v_prev; end if;
  for f in select * from jsonb_array_elements(coalesce(p->'fields','[]')) loop
    k := coalesce(app.txt(f,'key'), 'f' || substr(md5(random()::text), 1, 8));
    v_fields := v_fields || jsonb_build_object('key', k, 'label', app.need(f,'label','The name of each box'), 'type', case when f->>'type' in ('number','check') then f->>'type' else 'text' end, 'required', coalesce((f->>'required')::boolean,false) and f->>'type' is distinct from 'check'); end loop;
  begin
    if v_id is null then insert into process_types(business_id, name, kind) values (b, v_name, case when p->>'kind' = 'packing' then 'packing' else 'processing' end) returning id into v_id;
    else perform app.own(b,'process_types',v_id,'Process'); end if;
    update process_types set name = v_name, fields = v_fields, one_at_a_time = coalesce((p->>'one_at_a_time')::boolean, one_at_a_time), needs_worker = coalesce((p->>'needs_worker')::boolean, needs_worker) or coalesce((p->>'one_at_a_time')::boolean, one_at_a_time), needs_equipment = coalesce((p->>'needs_equipment')::boolean, needs_equipment),
      multi_day = coalesce((p->>'multi_day')::boolean, multi_day), records_loss = coalesce((p->>'records_loss')::boolean, records_loss), uses_consumables = coalesce((p->>'uses_consumables')::boolean, uses_consumables), may_gain = coalesce((p->>'may_gain')::boolean, may_gain), is_active = coalesce((p->>'is_active')::boolean, is_active) where id = v_id;
  exception when unique_violation then raise exception 'A process called % already exists.', v_name; end;
  perform app.audit(b,'update','process_types',v_id,'Process saved: ' || v_name);
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create function app.new_item(b uuid, p_name text, p_type text, p_unit uuid, p_cat uuid default null) returns uuid language plpgsql security definer set search_path = public, app, pg_temp as $$
declare v uuid;
begin
  insert into items(business_id, item_type, sku, name, unit_id, category_id) values (b, p_type, upper(left(regexp_replace(p_name,'[^a-zA-Z0-9]','','g'),4)) || '-' || lpad((select count(*)+1 from items where business_id = b)::text,4,'0') || '-' || upper(substr(md5(random()::text),1,3)), p_name, p_unit, p_cat) returning id into v;
  return v;
exception when unique_violation then raise exception 'There is already stock called "%". Choose another name.', p_name;
end $$;

create function public.product_save(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.setup'); v_prev jsonb; v_id uuid := app.uid(p,'id'); v_name text := app.need(p,'name','The product name'); v_raw uuid; v_unit uuid; v_base uuid; l jsonb; t process_types; v_stage uuid; v_out uuid; n int := 0; v_keep uuid[] := '{}'; v_pack uuid; v_new boolean := v_id is null; v_sname text; v_was uuid;
begin
  v_prev := app.idem(b, p_key, 'product_save'); if v_prev is not null then return v_prev; end if;
  if not v_new then perform app.own(b,'products',v_id,'Product'); select i.unit_id into v_was from products p2 join items i on i.id = p2.base_item_id where p2.id = v_id; end if;
  if app.uid(p,'raw_item_id') is null and app.txt(p,'raw_name') is not null then v_raw := app.new_item(b, app.txt(p,'raw_name'), 'raw_material', app.own(b,'units',app.uid(p,'unit_id'),'The unit'));
  else v_raw := app.own(b,'items',app.uid(p,'raw_item_id'),'The raw material'); end if;
  if (select item_type from items where id = v_raw) not in ('raw_material','processed') then raise exception 'Choose a raw material.'; end if;
  v_unit := coalesce(app.uid(p,'unit_id'), (select unit_id from items where id = v_raw)); perform app.own(b,'units',v_unit,'The unit');
  v_pack := coalesce(app.uid(p,'packing_type_id'), (select id from process_types where business_id = b and kind = 'packing' order by sort limit 1)); perform app.own(b,'process_types',v_pack,'The packing process');
  if app.uid(p,'category_id') is not null then perform app.own(b,'item_categories',app.uid(p,'category_id'),'Category'); end if;
  begin
    if v_new then insert into products(business_id, name, raw_item_id, base_item_id, created_by) values (b, v_name, v_raw, v_raw, auth.uid()) returning id into v_id; end if;
    update products set name = v_name, raw_item_id = v_raw, category_id = app.uid(p,'category_id'), expected_yield_pct = app.num(p,'expected_yield_pct'), packing_type_id = v_pack, packing_needs_approval = coalesce((p->>'packing_needs_approval')::boolean,false),
      notes = app.txt(p,'notes'), is_active = coalesce((p->>'is_active')::boolean,true), updated_at = now() where id = v_id;
  exception when unique_violation then raise exception 'There is already a product called %.', v_name; end;
  v_base := v_raw;
  for l in select * from jsonb_array_elements(coalesce(p->'stages','[]')) loop
    n := n + 1; v_stage := app.uid(l,'id'); v_out := null;
    select * into t from process_types where id = app.uid(l,'process_type_id') and business_id = b and kind = 'processing'; if not found then raise exception 'Choose the kind of work for stage %.', n; end if;
    v_sname := coalesce(app.txt(l,'name'), t.name);
    if v_stage is not null then select output_item_id into v_out from product_stages where id = v_stage and product_id = v_id; if not found then raise exception 'That stage is not on this product.'; end if; end if;
    if app.uid(l,'output_item_id') is not null then
      v_out := app.own(b,'items',app.uid(l,'output_item_id'),'The material after this stage'); if (select item_type from items where id = v_out) <> 'processed' then raise exception 'A stage must produce processed stock.'; end if;
    elsif v_out is null then v_out := app.new_item(b, coalesce(app.txt(l,'output_name'), v_name || ' (after ' || lower(v_sname) || ')'), 'processed', v_unit); end if;
    if v_out = v_raw or exists (select 1 from product_stages where product_id = v_id and id = any(v_keep) and output_item_id = v_out) then raise exception 'Each stage must produce a different material.'; end if;
    if v_stage is null then insert into product_stages(business_id, product_id, seq, process_type_id, name, output_item_id) values (b, v_id, n, t.id, v_sname, v_out) returning id into v_stage; end if;
    update product_stages set seq = n, process_type_id = t.id, name = v_sname, output_item_id = v_out, is_active = true, is_optional = coalesce((l->>'is_optional')::boolean,false), multi_day = coalesce((l->>'multi_day')::boolean,t.multi_day), needs_worker = coalesce((l->>'needs_worker')::boolean,t.needs_worker) or t.one_at_a_time,
      needs_equipment = coalesce((l->>'needs_equipment')::boolean,t.needs_equipment), records_loss = coalesce((l->>'records_loss')::boolean,t.records_loss), stock_daily = coalesce((l->>'stock_daily')::boolean,true), needs_approval = coalesce((l->>'needs_approval')::boolean,false),
      expected_yield_pct = app.num(l,'expected_yield_pct'), max_days = coalesce(app.num(l,'max_days'), case when t.multi_day then 4 else 1 end) where id = v_stage;
    v_keep := v_keep || v_stage; v_base := v_out;
  end loop;
  update product_stages set is_active = false where product_id = v_id and not id = any(v_keep);
  update products set base_item_id = v_base where id = v_id;
  if not v_new and exists (select 1 from pack_sizes ps join packing_lines l on l.item_id = ps.item_id where ps.product_id = v_id) and (select unit_id from items where id = v_base) is distinct from v_was then raise exception 'Packs already exist, so the packed material must stay in the same unit.'; end if;
  perform app.attach(b,'product',v_id,p);
  perform app.audit(b, case when v_new then 'create' else 'update' end,'products',v_id,'Product ' || v_name || ' set up with ' || n || ' stage(s) before packing', p->'stages');
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

-- ---------- Bags and jobs ----------
create function app.add_job_material(j production_jobs, p_item uuid, p_lot uuid, p_qty numeric, p_main boolean, p_date date) returns numeric language plpgsql security definer set search_path = public, app, pg_temp as $$
declare x record; v numeric := 0; v_type text; v_val numeric;
begin
  select item_type into v_type from items where id = p_item;
  if p_lot is not null then
    if not exists (select 1 from inventory_lots where id = p_lot and item_id = p_item and business_id = j.business_id) then raise exception 'That stock lot does not belong to this material.'; end if;
    v_val := app.stock_out(j.business_id, p_item, j.warehouse_id, p_lot, 'production_issue', p_qty, 'production_job', j.id, p_date, j.bag_ref); v := v_val;
    insert into job_inputs(business_id, job_id, item_id, lot_id, is_main, quantity, cost, used_on, created_by) values (j.business_id, j.id, p_item, p_lot, p_main, p_qty, v_val, p_date, auth.uid());
  else
    for x in select * from app.stock_issue(j.business_id, p_item, j.warehouse_id, 'production_issue', p_qty, 'production_job', j.id, p_date, j.bag_ref) loop
      insert into job_inputs(business_id, job_id, item_id, lot_id, is_main, quantity, cost, used_on, created_by) values (j.business_id, j.id, p_item, x.lot_id, p_main, x.quantity, x.value, p_date, auth.uid()); v := v + x.value; end loop;
  end if;
  perform app.post(j.business_id, p_date, 'production_issue', case when p_main then 'Given out: ' else 'Used on ' end || j.bag_ref || ' (' || j.job_no || ')', 'production_job', j.id, jsonb_build_array(jsonb_build_object('a','1230','d',v), jsonb_build_object('a',app.inv_acc(v_type),'c',v)), 'job-in:' || gen_random_uuid());
  return v;
end $$;

create function public.job_start(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage','inventory.adjust'); v_prev jsonb; j production_jobs; pr products; s product_stages; t process_types; v_in uuid; v_allowed uuid[]; v_qty numeric; v_worker uuid := app.uid(p,'worker_id'); v_asset uuid := app.uid(p,'asset_id'); v_date date; v_busy text; v_ref text; l jsonb; v numeric; v_name text;
begin
  v_prev := app.idem(b, p_key, 'job_start'); if v_prev is not null then return v_prev; end if;
  select * into s from product_stages where id = app.uid(p,'stage_id') and business_id = b and is_active; if not found then raise exception 'Choose the stage of work.'; end if;
  select * into pr from products where id = s.product_id; select * into t from process_types where id = s.process_type_id;
  if not pr.is_active then raise exception '% is turned off.', pr.name; end if;
  v_allowed := app.stage_inputs(pr.id, s.seq); v_in := coalesce(app.uid(p,'input_item_id'), (select item_id from inventory_lots where id = app.uid(p,'lot_id') and business_id = b), v_allowed[1]);
  if not v_in = any(v_allowed) then raise exception 'That material is not used at the % stage.', lower(s.name); end if;
  v_qty := app.convert_qty(v_in, app.uid(p,'unit_id'), app.num(p,'quantity')); if coalesce(v_qty,0) <= 0 then raise exception 'Enter the original weight or quantity.'; end if;
  if s.needs_worker and v_worker is null then raise exception 'Choose the worker.'; end if;
  if s.needs_equipment and v_asset is null and exists (select 1 from assets where business_id = b and status = 'active') then raise exception 'Choose the machine.'; end if;
  if v_worker is not null then perform app.own(b,'staff',v_worker,'The worker'); select full_name into v_name from staff where id = v_worker and is_active; if not found then raise exception 'That worker is no longer active.'; end if; end if;
  if v_asset is not null then perform app.own(b,'assets',v_asset,'The machine'); end if;
  v_date := app.dt(b,p,'started_on'); v_ref := coalesce(app.txt(p,'bag_ref'), app.next_no(b,'bag'));
  if t.one_at_a_time then
    select bag_ref into v_busy from production_jobs where worker_id = v_worker and status = 'active' and one_at_a_time;
    if v_busy is not null then raise exception '% still has % open. Finish it before giving out another.', v_name, v_busy; end if; end if;
  begin
    insert into production_jobs(business_id, job_no, product_id, stage_id, process_type_id, bag_ref, input_item_id, output_item_id, warehouse_id, worker_id, asset_id, original_qty, started_on, one_at_a_time, custom, notes, created_by)
      values (b, app.next_no(b,'job'), pr.id, s.id, t.id, v_ref, v_in, s.output_item_id, app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store'), v_worker, v_asset, v_qty, v_date, t.one_at_a_time, '{}', app.txt(p,'notes'), auth.uid()) returning * into j;
  exception when unique_violation then
    if exists (select 1 from production_jobs where stage_id = s.id and lower(bag_ref) = lower(v_ref) and status <> 'cancelled') then raise exception 'The reference % has already been used. Give this bag its own reference.', v_ref; end if;
    raise exception '% still has a bag open. Finish it before giving out another.', v_name; end;
  v := app.add_job_material(j, v_in, app.uid(p,'lot_id'), v_qty, true, v_date); update production_jobs set input_cost = v where id = j.id;
  for l in select * from jsonb_array_elements(coalesce(p->'materials','[]')) loop
    v := app.add_job_material(j, app.own(b,'items',app.uid(l,'item_id'),'Material'), null, app.convert_qty(app.uid(l,'item_id'), app.uid(l,'unit_id'), app.num(l,'quantity')), false, v_date); update production_jobs set extra_cost = extra_cost + v where id = j.id; end loop;
  perform app.audit(b,'issue','production_jobs',j.id, v_ref || ' (' || app.qty(v_qty) || ' ' || (select u.code || ' ' || i.name from items i join units u on u.id = i.unit_id where i.id = v_in) || ') given ' || coalesce('to ' || v_name || ' ', '') || 'for ' || lower(s.name));
  return app.done(p_key, jsonb_build_object('id', j.id, 'number', j.job_no, 'bag_ref', v_ref));
end $$;

-- Puts output into processed stock. One lot per bag, so every kilo keeps its bag.
create function app.job_to_stock(p_job uuid, p_qty numeric, p_value numeric, p_date date) returns void language plpgsql security definer set search_path = public, app, pg_temp as $$
declare j production_jobs; v_lot uuid; i record; v_srcs uuid[];
begin
  select * into j from production_jobs where id = p_job; v_lot := j.output_lot_id; select * into i from items where id = j.output_item_id;
  if v_lot is null then
    select array_agg(distinct lot_id) into v_srcs from job_inputs where job_id = j.id and is_main;
    insert into inventory_lots(business_id, item_id, lot_number, production_date, expiry_date, quantity_produced, unit_cost, job_id, source_lot_id)
      values (j.business_id, j.output_item_id, j.bag_ref || case when exists (select 1 from inventory_lots where business_id = j.business_id and item_id = j.output_item_id and lot_number = j.bag_ref) then '/' || j.job_no else '' end, p_date, p_date + i.shelf_life_days, 0, 0, j.id, case when array_length(v_srcs,1) = 1 then v_srcs[1] end) returning id into v_lot;
    update production_jobs set output_lot_id = v_lot where id = j.id;
  end if;
  update inventory_lots set quantity_produced = quantity_produced + p_qty, unit_cost = round((j.stocked_cost + p_value) / (quantity_produced + p_qty), 4) where id = v_lot;
  perform app.stock_in(j.business_id, j.output_item_id, j.warehouse_id, v_lot, 'production_output', p_qty, p_value, 'production_job', j.id, p_date, j.bag_ref);
  perform app.post(j.business_id, p_date, 'production_output', 'Output from ' || j.bag_ref || ' (' || j.job_no || ')', 'production_job', j.id, jsonb_build_array(jsonb_build_object('a',app.inv_acc(i.item_type),'d',p_value), jsonb_build_object('a','1230','c',p_value)), 'job-out:' || gen_random_uuid());
  update production_jobs set stocked_cost = stocked_cost + p_value where id = j.id;
end $$;

-- The best estimate of a job's full output, used to cost daily output before the bag is finished
create function app.expected_output(j production_jobs) returns numeric language sql stable security definer set search_path = '' as $$
  select j.original_qty * coalesce(app.unit_ratio(j.input_item_id, j.output_item_id), 1) * coalesce(s.expected_yield_pct / 100,
    (select sum(x.output_qty) / nullif(sum((x.original_qty - x.leftover_qty) * coalesce(app.unit_ratio(x.input_item_id, x.output_item_id),1)),0) from (select * from public.production_jobs where stage_id = j.stage_id and status = 'completed' and output_qty > 0 order by completed_on desc limit 30) x),
    (select p.expected_yield_pct / 100 from public.products p where p.id = j.product_id and p.base_item_id = j.output_item_id), 1)
  from public.product_stages s where s.id = j.stage_id $$;

create function public.job_entry(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage','production.record'); v_prev jsonb; j production_jobs; s product_stages; t process_types; v_date date; v_out numeric := round(coalesce(app.num(p,'output_qty'),0),4); v_loss numeric := round(coalesce(app.num(p,'loss_qty'),0),4); v_used numeric := round(app.num(p,'input_qty'),4); v_ratio numeric; v_lost numeric; v_total numeric; v_val numeric; v_id uuid; v_staff uuid; v_mine uuid; v_boss boolean := app.has_perm('production.manage'); l jsonb; v numeric; v_unit text;
begin
  v_prev := app.idem(b, p_key, 'job_entry'); if v_prev is not null then return v_prev; end if;
  j := app.job_lock(b, app.uid(p,'job_id'), 'active'); select * into s from product_stages where id = j.stage_id; select * into t from process_types where id = j.process_type_id;
  select id into v_mine from staff where profile_id = auth.uid();
  if not v_boss and j.worker_id is distinct from v_mine then raise exception 'You can only record work on your own bag.' using errcode = '42501'; end if;
  v_date := app.dt(b,p,'entry_date'); if v_date < j.started_on then raise exception 'This bag was given out on %. Choose that day or later.', to_char(j.started_on,'DD Mon YYYY'); end if;
  if v_out < 0 or v_loss < 0 or v_used < 0 then raise exception 'Quantities cannot be negative.'; end if;
  if v_out = 0 and v_loss = 0 and coalesce(v_used,0) = 0 then raise exception 'Enter what was produced.'; end if;
  v_staff := case when v_boss then coalesce(app.uid(p,'staff_id'), j.worker_id) else v_mine end; if v_staff is not null then perform app.own(b,'staff',v_staff,'The worker'); end if;
  if app.uid(p,'asset_id') is not null then perform app.own(b,'assets',app.uid(p,'asset_id'),'The machine'); end if;
  for l in select * from jsonb_array_elements(coalesce(p->'materials','[]')) loop
    v := app.add_job_material(j, app.own(b,'items',app.uid(l,'item_id'),'Material'), null, app.convert_qty(app.uid(l,'item_id'), app.uid(l,'unit_id'), app.num(l,'quantity')), false, v_date); update production_jobs set extra_cost = extra_cost + v where id = j.id returning * into j; end loop;
  v_ratio := app.unit_ratio(j.input_item_id, j.output_item_id); select coalesce(sum(loss_qty),0) into v_lost from job_entries where job_id = j.id and voided_at is null;
  select u.code into v_unit from items i join units u on u.id = i.unit_id where i.id = j.output_item_id;
  if v_ratio is not null and not t.may_gain and j.output_qty + v_out + (v_lost + v_loss) * v_ratio > j.original_qty * v_ratio then
    raise exception 'That is more than the bag held. % % went in and % % is already recorded.', app.qty(j.original_qty * v_ratio), v_unit, app.qty(j.output_qty + v_lost * v_ratio), v_unit; end if;
  if coalesce((select sum(input_qty) from job_entries where job_id = j.id and voided_at is null),0) + coalesce(v_used,0) > j.original_qty then raise exception 'That is more material than was given out.'; end if;
  insert into job_entries(business_id, job_id, entry_date, staff_id, asset_id, input_qty, output_qty, loss_qty, custom, note, created_by)
    values (b, j.id, v_date, v_staff, coalesce(app.uid(p,'asset_id'), j.asset_id), v_used, v_out, v_loss, app.check_custom(t.id, coalesce(p->'custom','{}')), app.txt(p,'note'), auth.uid()) returning id into v_id;
  if v_out > 0 and s.stock_daily then
    v_total := j.input_cost + j.extra_cost;
    v_val := least(v_total - j.stocked_cost, round(v_total * v_out / greatest(app.expected_output(j), j.output_qty + v_out), 2));
    perform app.job_to_stock(j.id, v_out, v_val, v_date);
  end if;
  update production_jobs set output_qty = output_qty + v_out, updated_at = now() where id = j.id returning * into j;
  perform app.audit(b,'create','production_jobs',j.id, app.qty(v_out) || ' ' || v_unit || ' recorded on ' || j.bag_ref || ' for ' || to_char(v_date,'DD Mon YYYY'));
  return app.done(p_key, jsonb_build_object('id', v_id, 'total', j.output_qty));
end $$;

-- A wrong daily figure is crossed out, never erased
create function public.job_entry_void(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; e job_entries; j production_jobs; v_reason text := app.need(p,'reason','A reason'); v numeric; v_type text; v_today date := app.today(b); v_have numeric;
begin
  v_prev := app.idem(b, p_key, 'job_entry_void'); if v_prev is not null then return v_prev; end if;
  select * into e from job_entries where id = app.uid(p,'id') and business_id = b; if not found then raise exception 'That entry was not found.'; end if;
  j := app.job_lock(b, e.job_id, 'active'); select * into e from job_entries where id = e.id for update; if e.voided_at is not null then raise exception 'That entry was already crossed out.'; end if;
  if e.output_qty > 0 and j.output_lot_id is not null then
    select coalesce(quantity,0) into v_have from inventory_balances where lot_id = j.output_lot_id and warehouse_id = j.warehouse_id;
    if coalesce(v_have,0) < e.output_qty then raise exception 'Some of this output has already been packed or used, so the entry cannot be crossed out. Record a stock change instead.'; end if;
    v := app.stock_out(b, j.output_item_id, j.warehouse_id, j.output_lot_id, 'production_reversal', e.output_qty, 'production_job', j.id, v_today, v_reason); select item_type into v_type from items where id = j.output_item_id;
    perform app.post(b, v_today, 'production_output', 'Output corrected on ' || j.bag_ref || ': ' || v_reason, 'production_job', j.id, jsonb_build_array(jsonb_build_object('a','1230','d',v), jsonb_build_object('a',app.inv_acc(v_type),'c',v)), 'job-void:' || e.id);
    update inventory_lots set quantity_produced = quantity_produced - e.output_qty where id = j.output_lot_id;
  end if;
  update job_entries set voided_at = now(), voided_by = auth.uid(), void_reason = v_reason where id = e.id;
  update production_jobs set output_qty = output_qty - e.output_qty, stocked_cost = stocked_cost - coalesce(v,0), updated_at = now() where id = j.id;
  perform app.audit(b,'reverse','production_jobs',j.id,'Entry of ' || app.qty(e.output_qty) || ' on ' || j.bag_ref || ' crossed out: ' || v_reason);
  return app.done(p_key, jsonb_build_object('id', e.id));
end $$;

create function public.job_material_add(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; j production_jobs; v_item uuid; v numeric;
begin
  v_prev := app.idem(b, p_key, 'job_material_add'); if v_prev is not null then return v_prev; end if;
  j := app.job_lock(b, app.uid(p,'job_id'), 'active'); v_item := app.own(b,'items',app.uid(p,'item_id'),'Material');
  if v_item in (j.input_item_id, j.output_item_id) then raise exception 'Use this for things like oil and seasoning, not the material being processed.'; end if;
  v := app.add_job_material(j, v_item, null, app.convert_qty(v_item, app.uid(p,'unit_id'), app.num(p,'quantity')), false, app.dt(b,p,'used_on')); update production_jobs set extra_cost = extra_cost + v, updated_at = now() where id = j.id;
  perform app.audit(b,'issue','production_jobs',j.id,app.qty(app.num(p,'quantity')) || ' of ' || (select name from items where id = v_item) || ' used on ' || j.bag_ref);
  return app.done(p_key, jsonb_build_object('id', j.id));
end $$;

-- A direct processing cost, shared over one or more bags by weight. It joins the cost of the material.
create function public.job_cost_add(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; v_amt numeric := round(app.num(p,'amount'),2); v_ids uuid[]; v_acc uuid := app.uid(p,'account_id'); v_date date; v_desc text := app.need(p,'description','What the cost was for'); v_kind text := coalesce(app.txt(p,'kind'),'processing'); j production_jobs; v_w numeric; v_left numeric; v_share numeric; n int := 0; v_lines jsonb; k uuid;
begin
  v_prev := app.idem(b, p_key, 'job_cost_add'); if v_prev is not null then return v_prev; end if;
  if coalesce(v_amt,0) <= 0 then raise exception 'Enter the amount.'; end if;
  select array_agg(distinct x::uuid order by x::uuid) into v_ids from jsonb_array_elements_text(coalesce(p->'job_ids','[]')) x; if v_ids is null then raise exception 'Choose at least one bag.'; end if;
  if v_acc is not null then perform app.guard('finance.manage','expenses.pay'); v_acc := app.cash_acc(b, v_acc); end if; v_date := app.dt(b,p,'cost_date');
  foreach k in array v_ids loop j := app.job_lock(b, k, 'active','completed'); end loop;
  select sum(original_qty) into v_w from production_jobs where id = any(v_ids); v_left := v_amt;
  for j in select * from production_jobs where id = any(v_ids) order by id loop
    n := n + 1; v_share := case when n = array_length(v_ids,1) then v_left else round(v_amt * j.original_qty / v_w, 2) end; v_left := v_left - v_share; continue when v_share = 0;
    insert into job_costs(business_id, job_id, kind, description, amount, cost_date, paid_from, created_by) values (b, j.id, v_kind, v_desc, v_share, v_date, v_acc, auth.uid());
    update production_jobs set extra_cost = extra_cost + v_share, updated_at = now() where id = j.id;
    perform app.post(b, v_date, 'production_cost', v_desc || ' on ' || j.bag_ref, 'production_job', j.id, jsonb_build_array(jsonb_build_object('a','1230','d',v_share), case when v_acc is null then jsonb_build_object('a','2200','c',v_share) else jsonb_build_object('id',v_acc,'c',v_share) end), 'job-cost:' || p_key || ':' || j.id, case when v_acc is not null then 'operating_payments' end);
    if j.status = 'completed' then
      v_lines := case when j.output_qty > 0 then app.reprice_lot(b, j.output_lot_id, j.output_qty, j.stocked_cost, j.stocked_cost + v_share, v_date, 'production_job', j.id) else jsonb_build_array(jsonb_build_object('a','5200','d',v_share)) end;
      perform app.post(b, v_date, 'cost_adjustment', 'Cost added to ' || j.bag_ref, 'production_job', j.id, v_lines || jsonb_build_object('a','1230','c',v_share), 'job-fix:' || p_key || ':' || j.id);
      update production_jobs set stocked_cost = stocked_cost + v_share where id = j.id;
    end if;
    perform app.audit(b,'create','production_jobs',j.id,'Cost added to ' || j.bag_ref || ': ' || v_desc || ' ' || app.naira(v_share));
  end loop;
  return app.done(p_key, jsonb_build_object('id', v_ids[1]));
end $$;

create function app.complete_job(p_id uuid) returns void language plpgsql security definer set search_path = public, app, pg_temp as $$
declare j production_jobs; s product_stages; v_total numeric; v numeric; v_left numeric; q numeric; x record; v_type text; v_ratio numeric; v_lines jsonb; v_back numeric := 0;
begin
  select * into j from production_jobs where id = p_id for update; select * into s from product_stages where id = j.stage_id;
  -- unused material goes back to the lot it came from
  v_left := j.leftover_qty; select item_type into v_type from items where id = j.input_item_id;
  for x in select * from job_inputs where job_id = j.id and is_main and quantity > 0 order by created_at desc, id desc loop
    exit when v_left <= 0; q := least(v_left, x.quantity); v := case when q = x.quantity then x.cost else round(x.cost * q / x.quantity, 2) end;
    perform app.stock_in(j.business_id, j.input_item_id, j.warehouse_id, x.lot_id, 'production_return', q, v, 'production_job', j.id, j.completed_on, j.bag_ref);
    update job_inputs set quantity = quantity - q, cost = cost - v where id = x.id; v_back := v_back + v; v_left := v_left - q;
  end loop;
  perform app.post(j.business_id, j.completed_on, 'production_issue', 'Unused material returned from ' || j.bag_ref, 'production_job', j.id, jsonb_build_array(jsonb_build_object('a',app.inv_acc(v_type),'d',v_back), jsonb_build_object('a','1230','c',v_back)), 'job-back:' || j.id);
  update production_jobs set input_cost = input_cost - v_back where id = j.id returning * into j;
  v_total := j.input_cost + j.extra_cost; v_ratio := app.unit_ratio(j.input_item_id, j.output_item_id);
  if j.output_qty = 0 then
    perform app.post(j.business_id, j.completed_on, 'production_loss', j.bag_ref || ' produced nothing', 'production_job', j.id, jsonb_build_array(jsonb_build_object('a','5200','d',v_total - j.stocked_cost), jsonb_build_object('a','1230','c',v_total - j.stocked_cost)), 'job-end:' || j.id);
  elsif j.output_lot_id is null then perform app.job_to_stock(j.id, j.output_qty, v_total, j.completed_on);
  else
    v_lines := app.reprice_lot(j.business_id, j.output_lot_id, j.output_qty, j.stocked_cost, v_total, j.completed_on, 'production_job', j.id);
    if jsonb_array_length(v_lines) > 0 then perform app.post(j.business_id, j.completed_on, 'cost_adjustment', 'Real cost of ' || j.bag_ref || ' known', 'production_job', j.id, v_lines || jsonb_build_object('a','1230','c',v_total - j.stocked_cost), 'job-end:' || j.id); end if;
    update inventory_lots set unit_cost = round(v_total / j.output_qty, 4) where id = j.output_lot_id;
  end if;
  update production_jobs set status = 'completed', stocked_cost = v_total, loss_qty = case when v_ratio is not null then greatest(j.original_qty - j.leftover_qty - j.output_qty / v_ratio, 0) end, approved_by = auth.uid(), approved_at = now(), updated_at = now() where id = j.id;
  perform app.audit(j.business_id,'approve','production_jobs',j.id, j.bag_ref || ' finished: ' || app.qty(j.output_qty) || ' from ' || app.qty(j.original_qty - j.leftover_qty));
end $$;

create function public.job_finish(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; j production_jobs; s product_stages; v_date date; v_left numeric := round(coalesce(app.num(p,'leftover_qty'),0),4); v_ratio numeric; v_lost numeric; v_last date; v_wait boolean;
begin
  v_prev := app.idem(b, p_key, 'job_finish'); if v_prev is not null then return v_prev; end if;
  j := app.job_lock(b, app.uid(p,'id'), 'active'); select * into s from product_stages where id = j.stage_id; v_date := app.dt(b,p,'completed_on');
  select max(entry_date), coalesce(sum(loss_qty),0) into v_last, v_lost from job_entries where job_id = j.id and voided_at is null;
  if v_date < greatest(j.started_on, coalesce(v_last, j.started_on)) then raise exception 'The finish date is before the last day worked.'; end if;
  if j.output_qty = 0 and not coalesce((p->>'confirm_duplicate')::boolean,false) then raise exception 'No output is recorded on %. If you finish it now, all of its material counts as lost.', j.bag_ref using errcode = 'P0409'; end if;
  v_ratio := app.unit_ratio(j.input_item_id, j.output_item_id);
  if v_left < 0 or v_left > j.original_qty or (v_ratio is not null and not (select may_gain from process_types where id = j.process_type_id) and v_left + j.output_qty / v_ratio + v_lost > j.original_qty) then raise exception 'The unused quantity is more than what can be left in the bag.'; end if;
  v_wait := s.needs_approval and not app.has_perm('production.approve') or (s.needs_approval and auth.uid() = j.created_by and not app.is_owner());
  update production_jobs set status = 'submitted', completed_on = v_date, leftover_qty = v_left, loss_note = app.txt(p,'loss_note'), custom = app.check_custom(j.process_type_id, j.custom || coalesce(p->'custom','{}')) , review_note = null, updated_at = now() where id = j.id;
  if v_wait then perform app.notify(b,'production.approve','pending_approval', j.bag_ref || ' needs approval', s.name || ' is finished and ready to check.', '/production/jobs/' || j.id);
  else perform app.complete_job(j.id); end if;
  return app.done(p_key, jsonb_build_object('id', j.id, 'status', case when v_wait then 'submitted' else 'completed' end));
end $$;

create function public.job_decide(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.approve'); v_prev jsonb; j production_jobs;
begin
  v_prev := app.idem(b, p_key, 'job_decide'); if v_prev is not null then return v_prev; end if;
  j := app.job_lock(b, app.uid(p,'id'), 'submitted'); if j.created_by = auth.uid() and not app.is_owner() then raise exception 'You cannot approve your own work.'; end if;
  if (p->>'approve')::boolean then perform app.complete_job(j.id);
  else
    begin update production_jobs set status = 'active', completed_on = null, leftover_qty = 0, review_note = app.need(p,'note','A reason'), updated_at = now() where id = j.id;
    exception when unique_violation then raise exception 'The worker has started another bag. Ask them to finish it before sending this one back.'; end;
    perform app.audit(b,'reject','production_jobs',j.id, j.bag_ref || ' sent back: ' || (p->>'note'));
  end if;
  perform app.notify(b,null,'pending_approval', j.bag_ref || case when (p->>'approve')::boolean then ' was approved' else ' was sent back' end, app.txt(p,'note'), '/production/jobs/' || j.id, null, j.created_by);
  return app.done(p_key, jsonb_build_object('id', j.id));
end $$;

create function public.job_cancel(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; j production_jobs; x record; v_reason text := app.need(p,'reason','A reason'); v_today date := app.today(b); v_lines jsonb := '[]'; v_total numeric := 0;
begin
  v_prev := app.idem(b, p_key, 'job_cancel'); if v_prev is not null then return v_prev; end if;
  j := app.job_lock(b, app.uid(p,'id'), 'active');
  if exists (select 1 from job_entries where job_id = j.id and voided_at is null) then raise exception 'Work is already recorded on %. Finish it and enter the unused quantity instead.', j.bag_ref; end if;
  if exists (select 1 from job_costs where job_id = j.id) then raise exception 'Money has been spent on %. Finish it instead of cancelling.', j.bag_ref; end if;
  for x in select ji.*, i.item_type from job_inputs ji join items i on i.id = ji.item_id where ji.job_id = j.id and ji.quantity > 0 order by ji.item_id loop
    perform app.stock_in(b, x.item_id, j.warehouse_id, x.lot_id, 'production_return', x.quantity, x.cost, 'production_job', j.id, v_today, v_reason); v_total := v_total + x.cost;
    v_lines := v_lines || jsonb_build_object('a',app.inv_acc(x.item_type),'d',x.cost); update job_inputs set quantity = 0, cost = 0 where id = x.id; end loop;
  perform app.post(b, v_today, 'production_issue', j.bag_ref || ' cancelled: ' || v_reason, 'production_job', j.id, v_lines || jsonb_build_object('a','1230','c',v_total), 'job-cancel:' || j.id);
  update production_jobs set status = 'cancelled', input_cost = 0, extra_cost = 0, stocked_cost = 0, review_note = v_reason, updated_at = now() where id = j.id;
  perform app.audit(b,'cancel','production_jobs',j.id, j.bag_ref || ' cancelled: ' || v_reason);
  return app.done(p_key, jsonb_build_object('id', j.id));
end $$;

-- ---------- Drums and containers ----------
create function public.container_save(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.adjust','production.manage'); v_prev jsonb; v_id uuid := app.uid(p,'id'); v_ref text := app.need(p,'ref','The label or number');
begin
  v_prev := app.idem(b, p_key, 'container_save'); if v_prev is not null then return v_prev; end if;
  begin
    if v_id is null then insert into storage_containers(business_id, warehouse_id, kind, ref, location) values (b, app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store'), app.need(p,'kind','The type of container'), v_ref, app.txt(p,'location')) returning id into v_id;
    else perform app.own(b,'storage_containers',v_id,'Container');
      if coalesce((p->>'is_active')::boolean,true) = false and exists (select 1 from stock_placements where container_id = v_id and quantity > 0) then raise exception 'There is still stock in %.', v_ref; end if;
      update storage_containers set kind = app.need(p,'kind','The type of container'), ref = v_ref, location = app.txt(p,'location'), is_active = coalesce((p->>'is_active')::boolean, is_active) where id = v_id; end if;
  exception when unique_violation then raise exception 'There is already a container called %.', v_ref; end;
  perform app.audit(b,'update','storage_containers',v_id,'Container saved: ' || v_ref);
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;

create function public.storage_put(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.adjust','production.manage'); v_prev jsonb; v_lot uuid; c storage_containers; v_qty numeric := round(app.num(p,'quantity'),4); v_free numeric; v_id uuid; v_item uuid;
begin
  v_prev := app.idem(b, p_key, 'storage_put'); if v_prev is not null then return v_prev; end if;
  v_lot := app.own(b,'inventory_lots',app.uid(p,'lot_id'),'Batch'); select item_id into v_item from inventory_lots where id = v_lot; perform app.lock_item(v_item);
  select * into c from storage_containers where id = app.uid(p,'container_id') and business_id = b and is_active; if not found then raise exception 'Choose the drum or container.'; end if;
  if coalesce(v_qty,0) <= 0 then raise exception 'Enter the quantity stored.'; end if;
  select coalesce((select quantity from inventory_balances where lot_id = v_lot and warehouse_id = c.warehouse_id),0) - coalesce((select sum(quantity) from stock_placements where lot_id = v_lot and warehouse_id = c.warehouse_id),0) into v_free;
  if v_qty > v_free then raise exception 'Only % of this batch is waiting to be stored.', app.qty(greatest(v_free,0)); end if;
  insert into stock_placements(business_id, lot_id, warehouse_id, container_id, stored_qty, quantity, stored_on, note, created_by) values (b, v_lot, c.warehouse_id, c.id, v_qty, v_qty, app.dt(b,p,'stored_on'), app.txt(p,'note'), auth.uid()) returning id into v_id;
  perform app.audit(b,'create','inventory_lots',v_lot,app.qty(v_qty) || ' stored in ' || c.kind || ' ' || c.ref);
  return app.done(p_key, jsonb_build_object('id', v_id));
end $$;
create function public.storage_take(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.adjust','production.manage'); v_prev jsonb; s stock_placements;
begin
  v_prev := app.idem(b, p_key, 'storage_take'); if v_prev is not null then return v_prev; end if;
  select * into s from stock_placements where id = app.uid(p,'id') and business_id = b for update; if not found or s.quantity = 0 then raise exception 'That container is already empty.'; end if;
  update stock_placements set quantity = 0 where id = s.id; perform app.audit(b,'update','inventory_lots',s.lot_id,app.qty(s.quantity) || ' taken out of ' || (select ref from storage_containers where id = s.container_id));
  return app.done(p_key, jsonb_build_object('id', s.id));
end $$;
-- When stock leaves, containers can never claim to hold more than there is: loose stock goes first, then the oldest container
create function app.trim_placements() returns trigger language plpgsql security definer set search_path = public, app, pg_temp as $$
declare v_over numeric; s record;
begin
  select coalesce(sum(quantity),0) - new.quantity into v_over from stock_placements where lot_id = new.lot_id and warehouse_id = new.warehouse_id;
  for s in select * from stock_placements where lot_id = new.lot_id and warehouse_id = new.warehouse_id and quantity > 0 order by stored_on, created_at for update loop
    exit when v_over <= 0; update stock_placements set quantity = quantity - least(v_over, s.quantity) where id = s.id; v_over := v_over - least(v_over, s.quantity); end loop;
  return null;
end $$;
create trigger trim_placements after update of quantity on public.inventory_balances for each row when (new.lot_id is not null and new.quantity < old.quantity) execute function app.trim_placements();

-- ---------- Packing and repacking ----------
create function app.apply_packing(p_id uuid) returns void language plpgsql security definer set search_path = public, app, pg_temp as $$
declare s packing_sessions; x record; v_need numeric; v_total numeric := 0; v numeric; v_wcost numeric := 0; v_mat numeric; v_left numeric; n int; k int := 0; v_lot uuid; v_pk numeric; v_base numeric; v_lines jsonb := '[]'; v_have numeric; v_old numeric := 0; v_unit text; st businesses; v_prev numeric; v_qty numeric; v_type text; i record; v_one uuid;
begin
  select * into s from packing_sessions where id = p_id for update; select * into st from businesses where id = s.business_id; select item_type into v_type from items where id = s.source_item_id;
  select u.code into v_unit from items it join units u on u.id = it.unit_id where it.id = s.source_item_id;
  if s.kind = 'pack' then
    v_need := s.material_qty + s.wastage_qty; perform app.lock_item(s.source_item_id);
    select coalesce(sum(quantity),0) into v_have from inventory_balances where item_id = s.source_item_id and warehouse_id = s.warehouse_id and (s.source_lot_id is null or lot_id = s.source_lot_id);
    if v_need > v_have then raise exception 'These packs need % %, but only % % is available.', app.qty(v_need), v_unit, app.qty(v_have), v_unit; end if;
    if s.container_id is not null then update stock_placements pl set quantity = quantity - t.take from (select id, least(quantity, greatest(v_need - coalesce(sum(quantity) over (order by stored_on, created_at rows between unbounded preceding and 1 preceding),0),0)) take from stock_placements where container_id = s.container_id and lot_id = s.source_lot_id and quantity > 0) t where t.id = pl.id; end if;
    if s.source_lot_id is not null then
      v_total := app.stock_out(s.business_id, s.source_item_id, s.warehouse_id, s.source_lot_id, 'packing_issue', v_need, 'packing_session', s.id, s.pack_date, s.session_no);
      insert into packing_sources(business_id, session_id, item_id, lot_id, quantity, cost) values (s.business_id, s.id, s.source_item_id, s.source_lot_id, v_need, v_total);
    else
      for x in select * from app.stock_issue(s.business_id, s.source_item_id, s.warehouse_id, 'packing_issue', v_need, 'packing_session', s.id, s.pack_date, s.session_no) loop
        insert into packing_sources(business_id, session_id, item_id, lot_id, quantity, cost) values (s.business_id, s.id, s.source_item_id, x.lot_id, x.quantity, x.value); v_total := v_total + x.value; end loop;
    end if;
    v_lines := v_lines || jsonb_build_object('a',app.inv_acc(v_type),'c',v_total); v_base := v_need;
  else
    for x in select * from packing_sources where session_id = s.id and planned order by item_id, id loop
      for i in select * from (select x.lot_id as lot_id, x.quantity as quantity, app.stock_out(s.business_id, x.item_id, s.warehouse_id, x.lot_id, 'packing_issue', x.quantity, 'packing_session', s.id, s.pack_date, s.session_no) as value where x.lot_id is not null) a
          union all select * from app.stock_issue(s.business_id, x.item_id, s.warehouse_id, 'packing_issue', case when x.lot_id is null then x.quantity end, 'packing_session', s.id, s.pack_date, s.session_no) where x.lot_id is null loop
        insert into packing_sources(business_id, session_id, item_id, lot_id, quantity, cost) values (s.business_id, s.id, x.item_id, i.lot_id, i.quantity, i.value); v_total := v_total + i.value;
        -- the old bags are thrown away, so their cost does not follow the food into the new packs
        v_old := v_old + coalesce((select round(i.value * r.unit_packaging_cost / nullif(r.unit_cost,0), 2) from product_cost_records r where r.lot_id = i.lot_id and not r.is_void order by r.created_at desc limit 1), 0);
      end loop;
    end loop;
    delete from packing_sources where session_id = s.id and planned;
    v_lines := v_lines || jsonb_build_object('a','1220','c',v_total) || jsonb_build_object('a','5200','d',v_old); v_base := s.opened_qty;
  end if;
  v_mat := v_total - v_old; v_wcost := round(v_mat * s.wastage_qty / v_base, 2); v := round(v_mat * s.leftover_qty / v_base, 2); v_mat := v_mat - v_wcost - v;
  if s.leftover_qty > 0 then
    insert into inventory_lots(business_id, item_id, lot_number, production_date, quantity_produced, unit_cost, packing_id) values (s.business_id, s.source_item_id, s.session_no, s.pack_date, s.leftover_qty, round(v / s.leftover_qty, 4), s.id) returning id into v_lot;
    perform app.stock_in(s.business_id, s.source_item_id, s.warehouse_id, v_lot, 'packing_output', s.leftover_qty, v, 'packing_session', s.id, s.pack_date, s.session_no);
    update packing_sessions set leftover_lot_id = v_lot where id = s.id; v_lines := v_lines || jsonb_build_object('a',app.inv_acc(v_type),'d',v);
  end if;
  v_old := v_old; v_left := v;  -- leftover cost kept for the header below
  -- packaging really used, shared between the sizes that need it
  v_pk := 0;
  for x in select * from packing_materials where session_id = s.id and quantity > 0 order by item_id loop
    select sum(value) into v from app.stock_issue(s.business_id, x.item_id, s.warehouse_id, 'packing_issue', x.quantity, 'packing_session', s.id, s.pack_date, s.session_no);
    update packing_materials set cost = v where id = x.id; v_pk := v_pk + v; select item_type into v_type from items where id = x.item_id; v_lines := v_lines || jsonb_build_object('a',app.inv_acc(v_type),'c',v);
  end loop;
  update packing_lines l set packaging_cost = round(coalesce((select sum(m.cost * case when t.need > 0 then coalesce(ri.quantity,0) * l.packs / t.need else l.packs / t.packs end) from packing_materials m
      cross join lateral (select coalesce(sum(r2.quantity * l2.packs),0) need, sum(l2.packs) packs from packing_lines l2 left join recipes rr on rr.product_id = l2.item_id left join recipe_items r2 on r2.recipe_id = rr.id and r2.item_id = m.item_id where l2.session_id = s.id) t
      left join recipes r on r.product_id = l.item_id left join recipe_items ri on ri.recipe_id = r.id and ri.item_id = m.item_id where m.session_id = s.id),0),2) where session_id = s.id;
  update packing_lines set packaging_cost = packaging_cost + v_pk - (select sum(packaging_cost) from packing_lines where session_id = s.id) where id = (select id from packing_lines where session_id = s.id order by packaging_cost desc, id limit 1);
  select count(*) into n from packing_lines where session_id = s.id; v_total := v_mat;
  select case when count(distinct lot_id) = 1 and count(lot_id) = count(*) then (array_agg(lot_id))[1] end into v_one from packing_sources where session_id = s.id;
  for x in select l.*, it.name, it.shelf_life_days from packing_lines l join items it on it.id = l.item_id where l.session_id = s.id order by l.id loop
    k := k + 1; v := case when k = n then v_total else round(v_mat * x.material_qty / s.material_qty, 2) end; v_total := v_total - v; v_qty := v + x.packaging_cost;
    insert into inventory_lots(business_id, item_id, lot_number, production_date, expiry_date, quantity_produced, unit_cost, packing_id, source_lot_id)
      values (s.business_id, x.item_id, s.session_no, s.pack_date, coalesce(x.expiry_date, s.pack_date + x.shelf_life_days), x.packs, round(v_qty / x.packs, 4), s.id, v_one) returning id into v_lot;
    perform app.stock_in(s.business_id, x.item_id, s.to_warehouse_id, v_lot, 'packing_output', x.packs, v_qty, 'packing_session', s.id, s.pack_date, s.session_no);
    update packing_lines set material_cost = v, lot_id = v_lot, expiry_date = coalesce(x.expiry_date, s.pack_date + x.shelf_life_days) where id = x.id;
    select unit_cost into v_prev from product_cost_records where item_id = x.item_id and not is_void order by created_at desc limit 1;
    insert into product_cost_records(business_id, item_id, packing_id, lot_id, cost_date, quantity, raw_materials, labour, fuel_electricity, transportation, other, packaging, total, unit_production_cost, unit_packaging_cost, unit_cost)
      values (s.business_id, x.item_id, s.id, v_lot, s.pack_date, x.packs, v, 0, 0, 0, 0, x.packaging_cost, v_qty, round(v / x.packs,4), round(x.packaging_cost / x.packs,4), round(v_qty / x.packs,4));
    if v_prev > 0 and v_qty / x.packs > v_prev * (1 + st.cost_increase_threshold_pct / 100) then update items set price_review_needed = true where id = x.item_id;
      perform app.notify(s.business_id,'pricing.manage','cost_increase','Cost of ' || x.name || ' went up','From ' || app.naira(v_prev) || ' to ' || app.naira(v_qty / x.packs) || ' a pack. Review the selling price.','/pricing/' || s.product_id,'cost:' || x.item_id); end if;
  end loop;
  select coalesce(sum(quantity),0) into v_have from inventory_balances where item_id = s.source_item_id and (s.source_lot_id is null or lot_id = s.source_lot_id);
  update packing_sessions set status = 'completed', material_cost = v_mat, wastage_cost = v_wcost, leftover_cost = v_left, old_packaging_cost = v_old, packaging_cost = v_pk, remaining_after = v_have, approved_by = auth.uid(), approved_at = now() where id = s.id;
  perform app.post(s.business_id, s.pack_date, 'packing', case s.kind when 'pack' then 'Packed ' else 'Repacked ' end || s.session_no, 'packing_session', s.id, v_lines || jsonb_build_object('a','1220','d',v_mat + v_pk) || jsonb_build_object('a','5200','d',v_wcost), 'pack:' || s.id);
  perform app.audit(s.business_id, 'approve', 'packing_sessions', s.id, s.session_no || ': ' || (select string_agg(app.qty(l.packs) || ' x ' || it.name, ', ') from packing_lines l join items it on it.id = l.item_id where l.session_id = s.id) || '. ' || app.qty(v_have) || ' ' || v_unit || ' left unpacked');
end $$;

create function public.packing_record(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage','inventory.adjust'); v_prev jsonb; pr products; v_kind text := case when p->>'kind' = 'repack' then 'repack' else 'pack' end; v_item uuid; v_lot uuid := app.uid(p,'source_lot_id'); v_wh uuid; v_id uuid; v_no text; l jsonb; ps pack_sizes; v_packs numeric; v_mat numeric := 0; v_waste numeric := round(coalesce(app.num(p,'wastage_qty'),0),4); v_open numeric := 0; v_rec numeric; v_left numeric := 0; v_wait boolean; v_cont uuid := app.uid(p,'container_id'); v_staff uuid := app.uid(p,'staff_id');
begin
  v_prev := app.idem(b, p_key, 'packing_record'); if v_prev is not null then return v_prev; end if;
  select * into pr from products where id = app.uid(p,'product_id') and business_id = b; if not found then raise exception 'Choose the product.'; end if;
  v_wh := app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store'); if v_staff is not null then perform app.own(b,'staff',v_staff,'The packer'); end if;
  if v_lot is not null then select item_id into v_item from inventory_lots where id = v_lot and business_id = b; if not found then raise exception 'That batch was not found.'; end if; end if;
  v_item := coalesce(v_item, pr.base_item_id);
  if v_kind = 'pack' and not v_item = any(app.stage_inputs(pr.id, null)) then raise exception 'That batch is not ready to be packed as %.', pr.name; end if;
  if v_cont is not null and not exists (select 1 from storage_containers where id = v_cont and business_id = b) then raise exception 'That container was not found.'; end if;
  if v_waste < 0 then raise exception 'Wastage cannot be negative.'; end if; if v_waste > 0 and v_kind = 'pack' then perform app.need(p,'wastage_reason','The reason for the wastage'); end if;
  v_no := app.next_no(b, case v_kind when 'pack' then 'packing' else 'repack' end);
  insert into packing_sessions(business_id, session_no, kind, product_id, source_item_id, source_lot_id, warehouse_id, to_warehouse_id, container_id, pack_date, staff_id, wastage_qty, wastage_reason, custom, notes, created_by)
    values (b, v_no, v_kind, pr.id, case v_kind when 'pack' then v_item else pr.base_item_id end, case v_kind when 'pack' then v_lot end, v_wh, app.own(b,'warehouses',coalesce(app.uid(p,'to_warehouse_id'), v_wh),'Store for the packs'), v_cont, app.dt(b,p,'pack_date'), v_staff, v_waste, app.txt(p,'wastage_reason'), app.check_custom(pr.packing_type_id, coalesce(p->'custom','{}')), app.txt(p,'notes'), auth.uid()) returning id into v_id;
  for l in select * from jsonb_array_elements(coalesce(p->'lines','[]')) loop
    v_packs := app.num(l,'packs'); continue when coalesce(v_packs,0) = 0; if v_packs < 0 or v_packs <> trunc(v_packs) then raise exception 'Enter a whole number of packs.'; end if;
    select * into ps from pack_sizes where item_id = app.uid(l,'item_id') and product_id = pr.id and is_active; if not found then raise exception 'That pack size is not set up for %.', pr.name; end if;
    begin insert into packing_lines(business_id, session_id, item_id, pack_qty, packs, material_qty, expiry_date) values (b, v_id, ps.item_id, ps.quantity, v_packs, round(ps.quantity * v_packs, 4), nullif(l->>'expiry_date','')::date);
    exception when unique_violation then raise exception 'The same pack size is listed twice.'; end;
    v_mat := v_mat + round(ps.quantity * v_packs, 4);
  end loop;
  if v_mat = 0 then raise exception 'Enter the number of packs made.'; end if;
  if v_kind = 'repack' then
    for l in select * from jsonb_array_elements(coalesce(p->'opened','[]')) loop
      v_packs := app.num(l,'packs'); continue when coalesce(v_packs,0) = 0; if v_packs < 0 or v_packs <> trunc(v_packs) then raise exception 'Enter a whole number of packs.'; end if;
      select * into ps from pack_sizes where item_id = app.uid(l,'item_id') and product_id = pr.id; if not found then raise exception 'You can only open packs of %.', pr.name; end if;
      if exists (select 1 from packing_lines where session_id = v_id and item_id = ps.item_id) then raise exception 'You are opening and making the same pack size.'; end if;
      if app.uid(l,'lot_id') is not null and not exists (select 1 from inventory_lots where id = app.uid(l,'lot_id') and item_id = ps.item_id) then raise exception 'That batch does not belong to this pack size.'; end if;
      insert into packing_sources(business_id, session_id, item_id, lot_id, quantity, planned) values (b, v_id, ps.item_id, app.uid(l,'lot_id'), v_packs, true); v_open := v_open + round(ps.quantity * v_packs, 4);
    end loop;
    if v_open = 0 then raise exception 'Enter the number of packs opened.'; end if;
    v_rec := round(coalesce(app.num(p,'recovered_qty'), v_open),4); if v_rec > v_open then raise exception 'You cannot recover more than the % inside the packs you opened.', app.qty(v_open); end if;
    if v_mat > v_rec then raise exception 'The new packs need %, but only % was recovered.', app.qty(v_mat), app.qty(v_rec); end if;
    v_waste := v_open - v_rec; v_left := v_rec - v_mat; if v_waste > 0 then perform app.need(p,'wastage_reason','The reason for the loss'); end if;
  end if;
  update packing_sessions set material_qty = v_mat, opened_qty = v_open, recovered_qty = v_rec, leftover_qty = v_left, wastage_qty = v_waste where id = v_id;
  -- packaging: what was really used if given, otherwise what the pack sizes call for
  insert into packing_materials(business_id, session_id, item_id, planned_qty, quantity)
    select b, v_id, ri.item_id, sum(ri.quantity * pl.packs), sum(ri.quantity * pl.packs) from packing_lines pl join recipes r on r.product_id = pl.item_id join recipe_items ri on ri.recipe_id = r.id join items it on it.id = ri.item_id and it.item_type in ('packaging','supply') where pl.session_id = v_id group by ri.item_id;
  for l in select * from jsonb_array_elements(coalesce(p->'materials','[]')) loop
    if (select item_type from items where id = app.own(b,'items',app.uid(l,'item_id'),'Packaging')) not in ('packaging','supply') then raise exception 'Only packaging and supplies can be added here.'; end if;
    insert into packing_materials(business_id, session_id, item_id, quantity) values (b, v_id, app.uid(l,'item_id'), round(coalesce(app.num(l,'quantity'),0),4)) on conflict (session_id, item_id) do update set quantity = excluded.quantity; end loop;
  perform app.attach(b,'packing_session',v_id,p);
  v_wait := pr.packing_needs_approval and not app.is_owner();
  perform app.audit(b,'create','packing_sessions',v_id,case v_kind when 'pack' then 'Packing ' else 'Repacking ' end || v_no || ' recorded for ' || pr.name);
  if v_wait then perform app.notify(b,'production.approve','pending_approval', v_no || ' needs approval', 'Packing of ' || pr.name || ' is ready to check.', '/packing/' || v_id); else perform app.apply_packing(v_id); end if;
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no, 'status', case when v_wait then 'submitted' else 'completed' end));
end $$;

create function public.packing_decide(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.approve'); v_prev jsonb; s packing_sessions; v_ok boolean := (p->>'approve')::boolean;
begin
  v_prev := app.idem(b, p_key, 'packing_decide'); if v_prev is not null then return v_prev; end if;
  select * into s from packing_sessions where id = app.uid(p,'id') and business_id = b for update; if not found or s.status <> 'submitted' then raise exception 'This packing has already been decided.'; end if;
  if s.created_by = auth.uid() and not app.is_owner() then raise exception 'You cannot approve your own packing.'; end if;
  if v_ok then perform app.apply_packing(s.id); else update packing_sessions set status = 'rejected', review_note = app.need(p,'note','A reason') where id = s.id; perform app.audit(b,'reject','packing_sessions',s.id,s.session_no || ' rejected: ' || (p->>'note')); end if;
  perform app.notify(b,null,'pending_approval', s.session_no || case when v_ok then ' was approved' else ' was rejected' end, app.txt(p,'note'), '/packing/' || s.id, null, s.created_by);
  return app.done(p_key, jsonb_build_object('id', s.id));
end $$;

-- Undoes a packing recorded by mistake, as long as every pack is still in the store
create function public.packing_reverse(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.approve'); v_prev jsonb; s packing_sessions; x record; v_reason text := app.need(p,'reason','A reason'); v_today date := app.today(b); v_lines jsonb := '[]'; v_out numeric := 0; v_in numeric := 0; v numeric; m record; v_wh uuid;
begin
  v_prev := app.idem(b, p_key, 'packing_reverse'); if v_prev is not null then return v_prev; end if;
  select * into s from packing_sessions where id = app.uid(p,'id') and business_id = b for update; if not found or s.status <> 'completed' then raise exception 'Only a completed packing can be reversed.'; end if;
  for x in select item_id, lot_id, packs as q, s.to_warehouse_id as wh, '1220' as acc from packing_lines where session_id = s.id union all select s.source_item_id, s.leftover_lot_id, s.leftover_qty, s.warehouse_id, app.inv_acc((select item_type from items where id = s.source_item_id)) where s.leftover_qty > 0 order by 1 loop
    if coalesce((select quantity from inventory_balances where lot_id = x.lot_id and warehouse_id = x.wh),0) < x.q then raise exception 'Some of % has already been sold, moved or used, so it cannot be reversed.', s.session_no; end if;
    v := app.stock_out(b, x.item_id, x.wh, x.lot_id, 'packing_reversal', x.q, 'packing_session', s.id, v_today, v_reason); v_out := v_out + v; v_lines := v_lines || jsonb_build_object('a',x.acc,'c',v); end loop;
  for x in select ps.item_id, ps.lot_id, ps.quantity as q, ps.cost, i.item_type from packing_sources ps join items i on i.id = ps.item_id where ps.session_id = s.id order by 1 loop
    perform app.stock_in(b, x.item_id, s.warehouse_id, x.lot_id, 'packing_reversal', x.q, x.cost, 'packing_session', s.id, v_today, v_reason); v_in := v_in + x.cost; v_lines := v_lines || jsonb_build_object('a',app.inv_acc(x.item_type),'d',x.cost); end loop;
  for x in select pm.item_id, mv.lot_id, -sum(mv.quantity) as q, -sum(mv.value) as cost, i.item_type from packing_materials pm join items i on i.id = pm.item_id join inventory_movements mv on mv.source_type = 'packing_session' and mv.source_id = s.id and mv.item_id = pm.item_id and mv.movement_type = 'packing_issue' where pm.session_id = s.id group by 1,2,5 order by 1 loop
    perform app.stock_in(b, x.item_id, s.warehouse_id, x.lot_id, 'packing_reversal', x.q, x.cost, 'packing_session', s.id, v_today, v_reason); v_in := v_in + x.cost; v_lines := v_lines || jsonb_build_object('a',app.inv_acc(x.item_type),'d',x.cost); end loop;
  -- what is left is the loss booked at the time (waste and old bags)
  perform app.post(b, v_today, 'packing', s.session_no || ' reversed: ' || v_reason, 'packing_session', s.id, v_lines || jsonb_build_object('a','5200','c',v_in - v_out), 'pack-rev:' || s.id);
  update product_cost_records set is_void = true where packing_id = s.id; update packing_sessions set status = 'reversed', review_note = v_reason where id = s.id;
  perform app.audit(b,'reverse','packing_sessions',s.id,s.session_no || ' reversed: ' || v_reason);
  return app.done(p_key, jsonb_build_object('id', s.id));
end $$;

-- ===== 20270102000200_pricing.sql =====
-- =====================================================================
-- 8. Pack sizes, market prices, standard costs, write-downs, and everything
--    the screens and reports read. Run after 20270102000100_factory.sql.
-- =====================================================================
alter table public.product_prices add column stock_cost numeric(18,4);

-- ---------- What things cost now ----------
-- Average of what is in the store; otherwise the last lot or the last purchase
create function app.item_cost(p_item uuid) returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select round(sum(value) / nullif(sum(quantity),0), 4) from public.inventory_balances where item_id = p_item and quantity > 0),
    (select unit_cost from public.inventory_lots where item_id = p_item and quantity_produced > 0 order by created_at desc limit 1),
    (select round(pi.landed_total / pi.base_quantity, 4) from public.purchase_items pi join public.purchases pu on pu.id = pi.purchase_id where pi.item_id = p_item and pi.received_quantity > 0 order by pu.purchase_date desc, pu.created_at desc limit 1)) $$;
-- The approved standard cost; until one is approved, the actual average
create function app.base_cost(p_product uuid, out cost numeric, out source text) language sql stable security definer set search_path = '' as $$
  select coalesce(s.unit_cost, app.item_cost(p.base_item_id)), case when s.unit_cost is not null then 'standard' when app.item_cost(p.base_item_id) is not null then 'actual' end
  from public.products p left join public.standard_costs s on s.product_id = p.id and s.item_id = p.base_item_id and s.effective_to is null where p.id = p_product $$;
create function app.pack_cost(p_item uuid, out base numeric, out source text, out material numeric, out packaging numeric, out other numeric, out total numeric, out parts jsonb) language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare ps pack_sizes; v numeric;
begin
  select * into ps from pack_sizes where item_id = p_item; if not found then return; end if;
  select c.cost, c.source into base, source from app.base_cost(ps.product_id) c; material := round(base * ps.quantity, 2);
  select coalesce(jsonb_agg(jsonb_build_object('item_id',i.id,'name',i.name,'quantity',ri.quantity,'unit',u.code,'cost',round(ri.quantity * app.item_cost(i.id),2)) order by i.name),'[]'), round(sum(ri.quantity * app.item_cost(i.id)),2) into parts, v
    from recipes r join recipe_items ri on ri.recipe_id = r.id join items i on i.id = ri.item_id and i.item_type in ('packaging','supply') join units u on u.id = i.unit_id where r.product_id = p_item;
  packaging := coalesce(ps.packaging_cost, v, 0); select coalesce(sum((x->>'amount')::numeric),0) into other from jsonb_array_elements(ps.other_costs) x; total := material + packaging + other;
end $$;

-- ---------- Pack sizes ----------
create function public.pack_save(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('pricing.manage'); v_prev jsonb; v_id uuid := app.uid(p,'id'); pr products; ps pack_sizes; v_qty numeric; v_item uuid; l jsonb; v_other jsonb := '[]'; v_rec uuid; u units; v_name text; v_unit uuid;
begin
  v_prev := app.idem(b, p_key, 'pack_save'); if v_prev is not null then return v_prev; end if;
  if v_id is not null then select * into ps from pack_sizes where id = v_id and business_id = b for update; if not found then raise exception 'That pack size was not found.'; end if; end if;
  select * into pr from products where id = coalesce(ps.product_id, app.uid(p,'product_id')) and business_id = b; if not found then raise exception 'Choose the product.'; end if;
  select un.* into u from items i join units un on un.id = i.unit_id where i.id = pr.base_item_id;
  v_qty := app.convert_qty(pr.base_item_id, app.uid(p,'unit_id'), app.num(p,'quantity')); if coalesce(v_qty,0) <= 0 then raise exception 'Enter how much goes in one pack.'; end if;
  if v_id is not null and v_qty <> ps.quantity and exists (select 1 from packing_lines where item_id = ps.item_id) then raise exception 'Packs of this size have already been made. Add the other size as a new one.'; end if;
  for l in select * from jsonb_array_elements(coalesce(p->'other_costs','[]')) loop if coalesce(app.num(l,'amount'),0) < 0 then raise exception 'A cost cannot be negative.'; end if;
    if coalesce(app.num(l,'amount'),0) > 0 then v_other := v_other || jsonb_build_object('name', app.need(l,'name','The name of each cost'), 'amount', round(app.num(l,'amount'),2)); end if; end loop;
  v_name := coalesce(app.txt(p,'name'), pr.name || ' ' || app.qty(app.num(p,'quantity')) || coalesce((select code from units where id = app.uid(p,'unit_id') and business_id = b), u.code)); v_item := coalesce(ps.item_id, app.uid(p,'item_id'));
  begin
    if v_item is null then select id into v_unit from units where business_id = b and code = case when u.dimension = 'volume' then 'bottle' else 'pack' end; v_item := app.new_item(b, v_name, 'finished_good', coalesce(v_unit, (select id from units where business_id = b and code = 'pcs'), u.id));
    else perform app.own(b,'items',v_item,'Finished product'); if (select item_type from items where id = v_item) <> 'finished_good' then raise exception 'Choose a finished product.'; end if;
      if app.txt(p,'name') is not null then update items set name = v_name where id = v_item; end if; end if;
    update items set weight_kg = case when u.dimension = 'mass' then v_qty * u.factor else weight_kg end, is_active = coalesce((p->>'is_active')::boolean,true), reorder_level = coalesce(app.num(p,'reorder_level'), reorder_level), shelf_life_days = coalesce(app.num(p,'shelf_life_days'), shelf_life_days) where id = v_item;
    if v_id is null then insert into pack_sizes(business_id, product_id, item_id, quantity) values (b, pr.id, v_item, v_qty) returning id into v_id; end if;
  exception when unique_violation then raise exception 'This pack size already exists for %.', pr.name; end;
  update pack_sizes set quantity = v_qty, packaging_cost = app.num(p,'packaging_cost'), other_costs = v_other, min_price = app.num(p,'min_price'), is_active = coalesce((p->>'is_active')::boolean,true), updated_at = now() where id = v_id;
  if p ? 'materials' then   -- keeps any ingredients an older batch recipe may hold
    insert into recipes(business_id, product_id) values (b, v_item) on conflict (product_id) do update set updated_at = now() returning id into v_rec;
    delete from recipe_items ri using items i where ri.recipe_id = v_rec and i.id = ri.item_id and i.item_type in ('packaging','supply');
    for l in select * from jsonb_array_elements(p->'materials') loop
      if (select item_type from items where id = app.own(b,'items',app.uid(l,'item_id'),'Packaging')) not in ('packaging','supply') then raise exception 'Choose packaging materials only.'; end if; if coalesce(app.num(l,'quantity'),0) <= 0 then raise exception 'Enter how many of each packaging material one pack uses.'; end if;
      begin insert into recipe_items(recipe_id, item_id, quantity) values (v_rec, app.uid(l,'item_id'), app.num(l,'quantity')); exception when unique_violation then raise exception 'The same packaging material is listed twice.'; end;
    end loop;
  end if;
  perform app.audit(b, case when ps.id is null then 'create' else 'update' end,'pack_sizes',v_id,'Pack size saved: ' || (select name from items where id = v_item) || case when coalesce((p->>'is_active')::boolean,true) then '' else ' (not sold now)' end, jsonb_build_object('quantity',v_qty,'packaging_cost',p->'packaging_cost','other_costs',v_other));
  return app.done(p_key, jsonb_build_object('id', v_id, 'item_id', v_item));
end $$;

-- ---------- Prices: below cost is allowed, but never by accident ----------
select app.patch('public.price_save(jsonb,uuid)',
  $q$v_old numeric; v_name text;$q$, $q$v_old numeric; v_name text; v_stock numeric; v_ref numeric; v_min numeric; v_low boolean;$q$,
  $q$  if v_m in ('markup','margin') then v_sug$q$, $q$  if v_cost = 0 then select total into v_cost from app.pack_cost(v_item); v_cost := coalesce(v_cost, 0); end if;
  if v_m in ('markup','margin') then v_sug$q$,
  $q$  perform pg_advisory_xact_lock(hashtextextended('price:' || v_item || v_list, 0));$q$, $q$  select round(sum(value)/nullif(sum(quantity),0),4) into v_stock from inventory_balances where item_id = v_item and quantity > 0; select min_price into v_min from pack_sizes where item_id = v_item;
  v_ref := greatest(v_cost, coalesce(v_stock,0)); v_low := v_price < v_ref;
  if not coalesce((p->>'confirm_duplicate')::boolean,false) then
    if v_low then raise exception '% costs %, so selling at % loses % on each one (% of cost).', v_name, app.naira(round(v_ref,2)), app.naira(v_price), app.naira(round(v_ref - v_price,2)), round((v_ref - v_price) / v_ref * 100, 1) || '%' using errcode = 'P0409'; end if;
    if v_price < v_min then raise exception 'The price of % is below the lowest price you set (%).', v_name, app.naira(v_min) using errcode = 'P0409'; end if;
  elsif v_low then perform app.need(p,'note','The reason for selling below cost'); end if;
  perform pg_advisory_xact_lock(hashtextextended('price:' || v_item || v_list, 0));$q$,
  'unit_cost, components, note, created_by)', 'unit_cost, components, note, created_by, previous_price, below_cost_confirmed, stock_cost)',
  $q$app.txt(p,'note'), auth.uid()) returning$q$, $q$app.txt(p,'note'), auth.uid(), v_old, v_low, v_stock) returning$q$,
  $q$coalesce(' from ' || app.naira(v_old),''))$q$, $q$coalesce(' from ' || app.naira(v_old),'') || case when v_low then ', below cost of ' || app.naira(round(v_ref,2)) else '' end || coalesce('. ' || app.txt(p,'note'),''))$q$);
-- Several prices of one product in one go
create function public.prices_save(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('pricing.manage'); v_prev jsonb; l jsonb; n int := 0; v_msgs text[] := '{}'; v_done int := 0;
begin
  v_prev := app.idem(b, p_key, 'prices_save'); if v_prev is not null then return v_prev; end if;
  for l in select * from jsonb_array_elements(coalesce(p->'items','[]')) loop
    n := n + 1; continue when app.num(l,'price') is null or app.num(l,'price') is not distinct from (select price from product_prices where item_id = app.uid(l,'item_id') and price_list_id = app.uid(l,'price_list_id') and effective_to is null);
    begin perform public.price_save(l || jsonb_build_object('method',coalesce(app.txt(l,'method'),'manual'),'note',p->>'note','confirm_duplicate',coalesce((p->>'confirm_duplicate')::boolean,false)), md5(p_key::text || n)::uuid); v_done := v_done + 1;
    exception when sqlstate 'P0409' then v_msgs := v_msgs || sqlerrm; end;
  end loop;
  if array_length(v_msgs,1) > 0 then raise exception '%', array_to_string(v_msgs, ' ') using errcode = 'P0409'; end if;
  if v_done = 0 then raise exception 'No price was changed.'; end if;
  return app.done(p_key, jsonb_build_object('changed', v_done));
end $$;

-- ---------- Standard cost review ----------
create function app.cost_review(b uuid, p_product uuid, p_method text, p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare pr products; v_recs jsonb; v_n int; v_lim int; f date; t date; v_today date := app.today(b); v_c numeric; v_q numeric; v_old numeric; v_raw boolean;
begin
  select * into pr from products where id = p_product and business_id = b; if not found then raise exception 'Choose the product.'; end if;
  f := p_from; t := p_to;
  if p_method = 'last_month' then t := date_trunc('month', v_today)::date - 1; f := date_trunc('month', t)::date; elsif p_method = 'last_30' then v_lim := 30; f := null; t := null; elsif p_method = 'last_60' then v_lim := 60; f := null; t := null; elsif f is null or t is null or f > t then raise exception 'Choose the dates to include.'; end if;
  v_raw := not exists (select 1 from product_stages where product_id = pr.id and is_active);
  with r as (
    select * from (select j.id, j.bag_ref as ref, j.completed_on as day, j.input_cost + j.extra_cost as cost, j.output_qty as qty, j.original_qty - j.leftover_qty as used, '/production/jobs/' || j.id as link from production_jobs j where not v_raw and j.product_id = pr.id and j.output_item_id = pr.base_item_id and j.status = 'completed' and j.output_qty > 0
      union all select l.id, l.lot_number, l.production_date, round(l.unit_cost * l.quantity_produced, 2), l.quantity_produced, l.quantity_produced, null from inventory_lots l where v_raw and l.item_id = pr.base_item_id and l.receipt_id is not null and exists (select 1 from goods_receipts g where g.id = l.receipt_id and g.reversed_at is null)) x
    where (f is null or day >= f) and (t is null or day <= t) order by day desc, ref desc limit v_lim)
  select count(*), sum(cost), sum(qty), coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('unit_cost', round(cost/qty,2)) order by day desc, ref desc),'[]') into v_n, v_c, v_q, v_recs from r;
  select unit_cost into v_old from standard_costs where product_id = pr.id and item_id = pr.base_item_id and effective_to is null;
  return jsonb_build_object('product', pr.name, 'unit', (select u.code from items i join units u on u.id = i.unit_id where i.id = pr.base_item_id), 'from', f, 'to', t, 'records', v_n, 'input_cost', coalesce(v_c,0), 'output_qty', coalesce(v_q,0), 'unit_cost', round(v_c / nullif(v_q,0), 4), 'previous_cost', v_old, 'difference', round(v_c / nullif(v_q,0), 4) - v_old, 'calculated_on', v_today, 'included', v_recs);
end $$;
create function public.get_cost_review(p_product uuid, p_method text, p_from date default null, p_to date default null) returns jsonb language plpgsql stable security definer set search_path = public, app, pg_temp as $$
begin return app.cost_review(app.guard('costs.view'), p_product, p_method, p_from, p_to); end $$;
create function public.standard_cost_approve(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('costs.approve'); v_prev jsonb; r jsonb; v_prod uuid; v_m text := app.need(p,'method','The period'); v_cost numeric; v_id uuid; v_old numeric; pr products;
begin
  v_prev := app.idem(b, p_key, 'standard_cost_approve'); if v_prev is not null then return v_prev; end if;
  v_prod := app.own(b,'products',app.uid(p,'product_id'),'Product'); select * into pr from products where id = v_prod for update;
  if v_m = 'manual' then v_cost := round(app.num(p,'unit_cost'),4); if coalesce(v_cost,0) <= 0 then raise exception 'Enter the standard cost.'; end if; perform app.need(p,'note','The reason'); r := '{}';
  else r := app.cost_review(b, v_prod, v_m, nullif(p->>'from_date','')::date, nullif(p->>'to_date','')::date); v_cost := (r->>'unit_cost')::numeric; if v_cost is null then raise exception 'There is no finished production in that period.'; end if;
    if app.num(p,'seen_cost') is not null and abs(app.num(p,'seen_cost') - v_cost) > 0.005 then raise exception 'New production has changed this cost to %. Check it again before approving.', app.naira(round(v_cost,2)); end if; end if;
  update standard_costs set effective_to = now() where product_id = v_prod and effective_to is null returning unit_cost into v_old;
  insert into standard_costs(business_id, product_id, item_id, method, from_date, to_date, records, input_cost, output_qty, unit_cost, previous_cost, included, note, approved_by)
    values (b, v_prod, pr.base_item_id, v_m, (r->>'from')::date, (r->>'to')::date, coalesce((r->>'records')::int,0), (r->>'input_cost')::numeric, (r->>'output_qty')::numeric, v_cost, v_old, coalesce(r->'included','[]'), app.txt(p,'note'), auth.uid()) returning id into v_id;
  if v_old is null or v_cost > v_old * (1 + (select cost_increase_threshold_pct from businesses where id = b) / 100) then update items set price_review_needed = true where v_old is not null and id in (select item_id from pack_sizes where product_id = v_prod and is_active); end if;
  perform app.audit(b,'approve','standard_costs',v_id,'Standard cost of ' || pr.name || ' set to ' || app.naira(round(v_cost,2)) || coalesce(' from ' || app.naira(round(v_old,2)),''));
  return app.done(p_key, jsonb_build_object('id', v_id, 'unit_cost', v_cost));
end $$;

-- ---------- Write-down to what the stock can be sold for ----------
create function public.writedown_create(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('costs.approve','finance.manage'); v_prev jsonb; v_item uuid; v_nrv numeric := round(app.num(p,'unit_value'),4); v_id uuid; v_no text; v_q numeric; v_v numeric; v_amt numeric; v_reason text := app.need(p,'reason','A reason');
begin
  v_prev := app.idem(b, p_key, 'writedown_create'); if v_prev is not null then return v_prev; end if;
  v_item := app.own(b,'items',app.uid(p,'item_id'),'Stock'); if v_nrv is null or v_nrv < 0 then raise exception 'Enter what one unit can be sold for.'; end if;
  select sum(quantity), sum(value), sum(greatest(value - round(quantity * v_nrv,2),0)) into v_q, v_v, v_amt from inventory_balances where item_id = v_item and quantity > 0;
  if coalesce(v_amt,0) <= 0 then raise exception 'This stock is not valued above %, so there is nothing to write down.', app.naira(v_nrv); end if;
  if exists (select 1 from inventory_writedowns where item_id = v_item and status = 'pending') then raise exception 'A write-down of this stock is already waiting for approval.'; end if;
  v_no := app.next_no(b,'writedown'); insert into inventory_writedowns(business_id, writedown_no, item_id, writedown_date, unit_value, quantity, cost_before, amount, reason, requested_by) values (b, v_no, v_item, app.dt(b,p,'writedown_date'), v_nrv, v_q, v_v, v_amt, v_reason, auth.uid()) returning id into v_id;
  perform app.audit(b,'create','inventory_writedowns',v_id,'Write-down ' || v_no || ' of ' || app.naira(v_amt) || ' requested: ' || v_reason); perform app.notify(b,'costs.approve','pending_approval','Write-down ' || v_no || ' needs approval', v_reason, '/pricing/write-downs');
  return app.done(p_key, jsonb_build_object('id', v_id, 'number', v_no, 'amount', v_amt));
end $$;
create function public.writedown_decide(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('costs.approve'); v_prev jsonb; w inventory_writedowns; x record; d numeric; v_sum numeric := 0; v_q numeric := 0; v_v numeric := 0; v_type text;
begin
  v_prev := app.idem(b, p_key, 'writedown_decide'); if v_prev is not null then return v_prev; end if;
  select * into w from inventory_writedowns where id = app.uid(p,'id') and business_id = b for update; if not found or w.status <> 'pending' then raise exception 'This write-down has already been decided.'; end if;
  if w.requested_by = auth.uid() and not app.is_owner() then raise exception 'You cannot approve your own write-down.'; end if;
  if (p->>'approve')::boolean then
    perform app.lock_item(w.item_id); select item_type into v_type from items where id = w.item_id;
    for x in select * from inventory_balances where item_id = w.item_id and quantity > 0 order by id for update loop
      v_q := v_q + x.quantity; v_v := v_v + x.value; d := greatest(x.value - round(x.quantity * w.unit_value,2),0); continue when d = 0;
      update inventory_balances set value = value - d, updated_at = now() where id = x.id; v_sum := v_sum + d;
      insert into inventory_movements(business_id, item_id, warehouse_id, lot_id, movement_type, quantity, value, balance_after, movement_date, source_type, source_id, reason, created_by) values (b, w.item_id, x.warehouse_id, x.lot_id, 'write_down', 0, -d, x.quantity, w.writedown_date, 'inventory_writedown', w.id, w.reason, auth.uid());
    end loop;
    if v_sum = 0 then raise exception 'This stock is no longer valued above that amount. Reject the request instead.'; end if;
    perform app.post(b, w.writedown_date, 'write_down', 'Stock write-down ' || w.writedown_no || ': ' || w.reason, 'inventory_writedown', w.id, jsonb_build_array(jsonb_build_object('a','5300','d',v_sum), jsonb_build_object('a',app.inv_acc(v_type),'c',v_sum)), 'wd:' || w.id);
    update inventory_writedowns set quantity = v_q, cost_before = v_v, amount = v_sum where id = w.id;
  end if;
  update inventory_writedowns set status = case when (p->>'approve')::boolean then 'approved' else 'rejected' end, decided_by = auth.uid(), decided_at = now(), decision_note = app.txt(p,'note') where id = w.id;
  perform app.audit(b, case when (p->>'approve')::boolean then 'approve' else 'reject' end,'inventory_writedowns',w.id,'Write-down ' || w.writedown_no || case when (p->>'approve')::boolean then ' approved for ' || app.naira(v_sum) else ' rejected' end);
  return app.done(p_key, jsonb_build_object('id', w.id, 'amount', v_sum));
end $$;
create trigger clear_notice after update of status on public.production_jobs for each row execute function app.clear_request_notice('bag_ref');
create trigger clear_notice after update of status on public.packing_sessions for each row execute function app.clear_request_notice('session_no');
create trigger clear_notice after update of status on public.inventory_writedowns for each row execute function app.clear_request_notice('writedown_no');

-- ---------- Views (same rules as the others: own business, by permission, costs blanked) ----------
create function app.sees_factory() returns boolean language sql stable security definer set search_path = '' as $$
  select app.any_perm('production.manage','production.approve','production.setup','inventory.view','inventory.adjust','costs.view') or (app.has_perm('production.view') and not app.has_perm('production.record')) $$;
create function app.my_staff() returns uuid language sql stable security definer set search_path = '' as $$ select id from public.staff where profile_id = auth.uid() $$;

create view public.v_products with (security_barrier) as
  select p.id, p.name, p.category_id, c.name as category, p.raw_item_id, r.name as raw_item, ru.code as raw_unit, p.base_item_id, bi.name as base_item, u.code as unit, u.id as unit_id, p.expected_yield_pct, p.packing_type_id, pt.name as packing_type, pt.fields as packing_fields, p.packing_needs_approval, (select a.path from public.attachments a where a.entity_type = 'product' and a.entity_id = p.id and a.mime_type in ('image/jpeg','image/png') order by a.created_at desc limit 1) as image_path, p.notes, p.is_active, p.created_at,
    (select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'seq',s.seq,'name',s.name,'process_type_id',s.process_type_id,'process',t.name,'output_item_id',s.output_item_id,'output_item',oi.name,'is_optional',s.is_optional,'multi_day',s.multi_day,'needs_worker',s.needs_worker,'needs_equipment',s.needs_equipment,'records_loss',s.records_loss,'stock_daily',s.stock_daily,'needs_approval',s.needs_approval,'expected_yield_pct',s.expected_yield_pct,'max_days',s.max_days,'one_at_a_time',t.one_at_a_time,'uses_consumables',t.uses_consumables,'fields',t.fields,'inputs',to_jsonb(app.stage_inputs(p.id, s.seq))) order by s.seq),'[]') from public.product_stages s join public.process_types t on t.id = s.process_type_id join public.items oi on oi.id = s.output_item_id where s.product_id = p.id and s.is_active) as stages,
    (select coalesce(jsonb_agg(jsonb_build_object('id',k.id,'item_id',k.item_id,'name',i.name,'quantity',k.quantity,'is_active',k.is_active) order by k.quantity),'[]') from public.pack_sizes k join public.items i on i.id = k.item_id where k.product_id = p.id) as packs, to_jsonb(app.stage_inputs(p.id, null)) as packable
  from public.products p join public.items r on r.id = p.raw_item_id join public.units ru on ru.id = r.unit_id join public.items bi on bi.id = p.base_item_id join public.units u on u.id = bi.unit_id left join public.item_categories c on c.id = p.category_id left join public.process_types pt on pt.id = p.packing_type_id
  where p.business_id = (select app.biz());

create view public.v_jobs with (security_barrier) as
  select j.id, j.job_no, j.bag_ref, j.product_id, p.name as product, j.stage_id, s.name as stage, j.process_type_id, t.name as process, j.worker_id, w.full_name as worker, j.asset_id, a.name as machine, j.warehouse_id, h.name as warehouse, j.input_item_id, ii.name as input_item, iu.code as input_unit, j.output_item_id, oi.name as output_item, ou.code as unit,
    j.original_qty, j.leftover_qty, j.output_qty, e.loss as loss_recorded, j.loss_qty, j.status, j.started_on, j.completed_on, j.notes, j.loss_note, j.review_note, j.custom, j.output_lot_id, j.created_by, j.created_at, ap.full_name as approved_by_name,
    x.ratio, round(j.output_qty / nullif((j.original_qty - j.leftover_qty) * x.ratio,0) * 100, 1) as yield_pct, greatest((j.original_qty - j.leftover_qty) * x.ratio - j.output_qty - case when j.status = 'completed' then (j.original_qty - j.leftover_qty) * x.ratio - j.output_qty else coalesce(e.loss,0) * x.ratio end, 0) as remaining,
    coalesce(j.completed_on, (select app.today(app.biz()))) - j.started_on + 1 as days, coalesce(e.days,0) as days_worked, round(j.output_qty / nullif(e.days,0), 2) as per_day, e.last as last_entry, coalesce(e.today,0) as today_output, s.max_days, coalesce(s.expected_yield_pct, p.expected_yield_pct) as expected_yield_pct,
    j.status = 'active' and (select app.today(app.biz())) - j.started_on + 1 > s.max_days as overdue, t.uses_consumables, t.records_loss, t.needs_equipment, t.may_gain, t.fields, s.needs_approval, s.stock_daily, j.one_at_a_time as one_bag, j.worker_id = (select app.my_staff()) as mine,
    case when v.ok then j.input_cost end as input_cost, case when v.ok then j.extra_cost end as extra_cost, case when v.ok then j.input_cost + j.extra_cost end as total_cost, case when v.ok then j.stocked_cost end as stocked_cost, case when v.ok and j.status = 'completed' then round((j.input_cost + j.extra_cost) / nullif(j.output_qty,0), 4) end as unit_cost
  from public.production_jobs j join public.products p on p.id = j.product_id join public.product_stages s on s.id = j.stage_id join public.process_types t on t.id = j.process_type_id left join public.staff w on w.id = j.worker_id left join public.assets a on a.id = j.asset_id join public.warehouses h on h.id = j.warehouse_id
    join public.items ii on ii.id = j.input_item_id join public.units iu on iu.id = ii.unit_id join public.items oi on oi.id = j.output_item_id join public.units ou on ou.id = oi.unit_id left join public.profiles ap on ap.id = j.approved_by
    left join lateral (select sum(loss_qty) loss, count(distinct entry_date) filter (where output_qty > 0) days, max(entry_date) last, sum(output_qty) filter (where entry_date = app.today(j.business_id)) today from public.job_entries where job_id = j.id and voided_at is null) e on true
    cross join lateral (select app.unit_ratio(j.input_item_id, j.output_item_id) as ratio) x cross join (select app.has_perm('costs.view') as ok) v
  where j.business_id = (select app.biz()) and ((select app.sees_factory()) or j.worker_id = (select app.my_staff()));

create view public.v_job_entries with (security_barrier) as
  select e.id, e.job_id, j.bag_ref, j.product, j.product_id, j.stage, j.unit, j.input_unit, e.entry_date, e.staff_id, w.full_name as worker, a.name as machine, e.input_qty, e.output_qty, e.loss_qty, e.custom, e.note, e.voided_at, e.void_reason, p.full_name as recorded_by, e.created_at
  from public.job_entries e join public.v_jobs j on j.id = e.job_id left join public.staff w on w.id = e.staff_id left join public.assets a on a.id = e.asset_id left join public.profiles p on p.id = e.created_by;
create view public.v_job_inputs with (security_barrier) as
  select n.id, n.job_id, n.item_id, i.name as item, i.item_type, u.code as unit, n.lot_id, l.lot_number, sp.name as supplier, g.receipt_no, n.is_main, n.quantity, n.used_on, case when (select app.has_perm('costs.view')) then n.cost end as cost
  from public.job_inputs n join public.v_jobs j on j.id = n.job_id join public.items i on i.id = n.item_id join public.units u on u.id = i.unit_id left join public.inventory_lots l on l.id = n.lot_id left join public.suppliers sp on sp.id = l.supplier_id left join public.goods_receipts g on g.id = l.receipt_id;
create view public.v_job_costs with (security_barrier) as
  select c.id, c.job_id, c.kind, c.description, c.amount, c.cost_date, a.name as paid_from, p.full_name as recorded_by, c.created_at from public.job_costs c left join public.financial_accounts a on a.id = c.paid_from left join public.profiles p on p.id = c.created_by where c.business_id = (select app.biz()) and (select app.has_perm('costs.view'));

-- Raw material by lot, for giving out bags
create view public.v_raw_lots with (security_barrier) as
  select b.id, b.item_id, i.name as item, i.item_type, u.code as unit, b.warehouse_id, w.name as warehouse, b.lot_id, coalesce(l.lot_number,'Earlier stock') as lot_number, l.production_date as received_on, s.name as supplier, l.quantity_produced as received_qty, b.quantity as available, i.storage_location as location, case when (select app.has_perm('costs.view')) then round(b.value / nullif(b.quantity,0),4) end as unit_cost, case when (select app.has_perm('costs.view')) then b.value end as value
  from public.inventory_balances b join public.items i on i.id = b.item_id join public.units u on u.id = i.unit_id join public.warehouses w on w.id = b.warehouse_id left join public.inventory_lots l on l.id = b.lot_id left join public.suppliers s on s.id = l.supplier_id
  where b.quantity > 0 and i.item_type in ('raw_material','processed') and b.business_id = (select app.biz()) and (select app.any_perm('inventory.view','inventory.adjust','production.manage','costs.view'));

-- Bulk stock: processed material, and raw material that is packed as it is (palm oil)
create view public.v_processed with (security_barrier) as
  select b.id, b.item_id, i.name as item, i.item_type, u.code as unit, b.warehouse_id, w.name as warehouse, b.lot_id, coalesce(l.lot_number,'Earlier stock') as lot_number, pr.id as product_id, pr.name as product, coalesce(pr.ready,false) as ready, l.production_date, (select app.today(app.biz())) - l.production_date as age_days, l.expiry_date, l.quantity_produced, b.quantity,
    coalesce(k.packed,0) as packed, coalesce(k.wasted,0) as wasted, coalesce(n.used,0) as used_further, l.job_id, j.bag_ref, j.status as job_status, wk.full_name as worker, rl.lot_number as raw_lot, coalesce(sp.name, sp2.name) as supplier, pl.stored, pl.places, b.quantity - coalesce(pl.stored,0) as loose,
    case when b.quantity = 0 then 'finished' when coalesce(k.packed,0) > 0 then 'part_packed' else 'available' end as status, case when (select app.has_perm('costs.view')) then b.value end as value, case when (select app.has_perm('costs.view')) then round(b.value / nullif(b.quantity,0),4) end as unit_cost
  from public.inventory_balances b join public.items i on i.id = b.item_id join public.units u on u.id = i.unit_id join public.warehouses w on w.id = b.warehouse_id left join public.inventory_lots l on l.id = b.lot_id left join public.production_jobs j on j.id = l.job_id left join public.staff wk on wk.id = j.worker_id left join public.inventory_lots rl on rl.id = l.source_lot_id left join public.suppliers sp on sp.id = l.supplier_id left join public.suppliers sp2 on sp2.id = rl.supplier_id
    left join lateral (select p.id, p.name, i.id = any(app.stage_inputs(p.id, null)) as ready from public.products p where p.business_id = b.business_id and (p.base_item_id = i.id or exists (select 1 from public.product_stages s where s.product_id = p.id and s.output_item_id = i.id)) order by i.id = any(app.stage_inputs(p.id, null)) desc, p.is_active desc, p.created_at limit 1) pr on true
    left join lateral (select sum(x.quantity) packed, sum(ps.wastage_qty * x.quantity / nullif(ps.material_qty + ps.wastage_qty,0)) wasted from public.packing_sources x join public.packing_sessions ps on ps.id = x.session_id and ps.status = 'completed' and ps.warehouse_id = b.warehouse_id where x.lot_id = b.lot_id and not x.planned) k on true
    left join lateral (select sum(x.quantity) used from public.job_inputs x join public.production_jobs q on q.id = x.job_id and q.warehouse_id = b.warehouse_id where x.lot_id = b.lot_id) n on true
    left join lateral (select sum(x.quantity) stored, jsonb_agg(jsonb_build_object('id',x.id,'container_id',c.id,'kind',c.kind,'ref',c.ref,'location',c.location,'quantity',x.quantity,'stored_on',x.stored_on) order by x.stored_on) places from public.stock_placements x join public.storage_containers c on c.id = x.container_id where x.lot_id = b.lot_id and x.warehouse_id = b.warehouse_id and x.quantity > 0) pl on true
  where b.business_id = (select app.biz()) and (i.item_type = 'processed' or (i.item_type = 'raw_material' and pr.ready)) and (select app.sees_factory());

create view public.v_containers with (security_barrier) as
  select c.id, c.kind, c.ref, c.location, c.warehouse_id, w.name as warehouse, c.is_active, coalesce(x.q,0) as holds, x.contents from public.storage_containers c join public.warehouses w on w.id = c.warehouse_id
  left join lateral (select sum(s.quantity) q, string_agg(app.qty(s.quantity) || ' ' || u.code || ' ' || i.name || ' (' || l.lot_number || ')', ', ') contents from public.stock_placements s join public.inventory_lots l on l.id = s.lot_id join public.items i on i.id = l.item_id join public.units u on u.id = i.unit_id where s.container_id = c.id and s.quantity > 0) x on true
  where c.business_id = (select app.biz()) and (select app.sees_factory());

create view public.v_packing with (security_barrier) as
  select s.id, s.session_no, s.kind, s.product_id, p.name as product, s.source_item_id, i.name as source_item, u.code as unit, s.source_lot_id, coalesce(l.lot_number, (select string_agg(distinct coalesce(sl.lot_number,'Earlier stock'), ', ') from public.packing_sources x left join public.inventory_lots sl on sl.id = x.lot_id where x.session_id = s.id)) as source_lot, j.bag_ref, s.warehouse_id, w.name as warehouse, tw.name as to_warehouse, c.ref as container, s.pack_date, s.staff_id, f.full_name as worker,
    s.opened_qty, s.recovered_qty, s.material_qty, s.wastage_qty, s.wastage_reason, s.leftover_qty, s.remaining_after, s.status, s.custom, s.notes, s.review_note, s.created_by, cb.full_name as created_by_name, ab.full_name as approved_by_name, s.created_at, (select sum(packs) from public.packing_lines where session_id = s.id) as packs,
    (select string_agg(app.qty(x.packs) || ' × ' || app.qty(x.pack_qty) || ' ' || u.code, ', ' order by x.pack_qty) from public.packing_lines x where x.session_id = s.id) as summary, case when v.ok then s.material_cost end as material_cost, case when v.ok then s.wastage_cost end as wastage_cost, case when v.ok then s.packaging_cost end as packaging_cost, case when v.ok then s.old_packaging_cost end as old_packaging_cost
  from public.packing_sessions s join public.products p on p.id = s.product_id join public.items i on i.id = s.source_item_id join public.units u on u.id = i.unit_id left join public.inventory_lots l on l.id = s.source_lot_id left join public.production_jobs j on j.id = l.job_id join public.warehouses w on w.id = s.warehouse_id join public.warehouses tw on tw.id = s.to_warehouse_id left join public.storage_containers c on c.id = s.container_id left join public.staff f on f.id = s.staff_id left join public.profiles cb on cb.id = s.created_by left join public.profiles ab on ab.id = s.approved_by cross join (select app.has_perm('costs.view') as ok) v
  where s.business_id = (select app.biz()) and (select app.sees_factory());
create view public.v_packing_lines with (security_barrier) as
  select x.id, x.session_id, s.session_no, s.kind, s.pack_date, s.status, s.product_id, s.product, s.source_lot, s.unit, x.item_id, i.name as item, x.pack_qty, x.packs, x.material_qty, x.expiry_date, x.lot_id, case when v.ok then x.material_cost end as material_cost, case when v.ok then x.packaging_cost end as packaging_cost, case when v.ok then round((x.material_cost + x.packaging_cost) / x.packs, 4) end as unit_cost
  from public.packing_lines x join public.v_packing s on s.id = x.session_id join public.items i on i.id = x.item_id cross join (select app.has_perm('costs.view') as ok) v;
create view public.v_packing_materials with (security_barrier) as
  select x.id, x.session_id, s.pack_date, s.status, x.item_id, i.name as item, u.code as unit, x.planned_qty, x.quantity, case when (select app.has_perm('costs.view')) then x.cost end as cost from public.packing_materials x join public.v_packing s on s.id = x.session_id join public.items i on i.id = x.item_id join public.units u on u.id = i.unit_id;
create view public.v_packing_sources with (security_barrier) as
  select x.id, x.session_id, x.item_id, i.name as item, u.code as unit, x.lot_id, coalesce(l.lot_number, 'Earlier stock') as lot_number, x.quantity, x.planned, case when (select app.has_perm('costs.view')) then x.cost end as cost from public.packing_sources x join public.v_packing s on s.id = x.session_id join public.items i on i.id = x.item_id join public.units u on u.id = i.unit_id left join public.inventory_lots l on l.id = x.lot_id;

create view public.v_packs with (security_barrier) as
  select k.id, k.product_id, p.name as product, p.is_active as product_active, (select a.path from public.attachments a where a.entity_type = 'product' and a.entity_id = p.id and a.mime_type in ('image/jpeg','image/png') order by a.created_at desc limit 1) as image_path, c.name as category, k.item_id, i.name, i.sku, k.quantity, u.code as unit, pu.code as pack_unit, i.price_review_needed, i.reorder_level, i.shelf_life_days, k.is_active, k.created_at, s.on_hand, s.reserved, s.on_hand - s.reserved as available, case when s.on_hand - s.reserved <= 0 then 'out' when i.reorder_level > 0 and s.on_hand - s.reserved <= i.reorder_level then 'low' else 'ok' end as stock_status,
    case when v.price then k.min_price end as min_price, case when v.price then pr.prices end as prices, case when v.price then pr.since end as price_since, case when v.ok then z.source end as base_source, case when v.ok then z.base end as base_cost, case when v.ok then z.material end as material_cost, case when v.ok then z.parts end as materials, case when v.ok then k.packaging_cost end as packaging_override, case when v.ok then z.packaging end as packaging_cost, case when v.ok then k.other_costs end as other_costs, case when v.ok then z.other end as other_cost, case when v.ok then z.total end as total_cost, case when v.ok then s.avg end as stock_cost
  from public.pack_sizes k join public.products p on p.id = k.product_id join public.items i on i.id = k.item_id join public.units pu on pu.id = i.unit_id join public.items bi on bi.id = p.base_item_id join public.units u on u.id = bi.unit_id left join public.item_categories c on c.id = p.category_id cross join lateral app.pack_cost(k.item_id) z
    left join lateral (select coalesce((select sum(quantity) from public.inventory_balances where item_id = k.item_id),0) on_hand, coalesce((select sum(reserved_qty) from public.sales_order_items where item_id = k.item_id),0) reserved, (select round(sum(value)/nullif(sum(quantity),0),4) from public.inventory_balances where item_id = k.item_id and quantity > 0) avg) s on true
    left join lateral (select jsonb_object_agg(pl.key, pp.price) prices, max(pp.effective_from) since from public.product_prices pp join public.price_lists pl on pl.id = pp.price_list_id where pp.item_id = k.item_id and pp.effective_to is null) pr on true cross join (select app.has_perm('costs.view') as ok, app.any_perm('pricing.view','pricing.manage','sales.manage','costs.view') as price) v
  where k.business_id = (select app.biz()) and ((select app.sees_factory()) or v.price);

create view public.v_price_history with (security_barrier) as
  select pp.id, pp.item_id, i.name as item, k.product_id, pl.key as list_key, pl.name as price_list, coalesce(pp.previous_price, lag(pp.price) over (partition by pp.item_id, pp.price_list_id order by pp.effective_from, pp.id)) as previous_price, pp.price, pp.method, pp.method_pct, pp.note, pp.effective_from, pp.effective_to, p.full_name as staff, pp.below_cost_confirmed as below_cost,
    case when v.ok then pp.unit_cost end as unit_cost, case when v.ok then pp.stock_cost end as stock_cost, case when v.ok and pp.unit_cost > 0 then pp.price - greatest(pp.unit_cost, coalesce(pp.stock_cost,0)) end as profit
  from public.product_prices pp join public.items i on i.id = pp.item_id join public.price_lists pl on pl.id = pp.price_list_id left join public.pack_sizes k on k.item_id = pp.item_id left join public.profiles p on p.id = pp.created_by cross join (select app.has_perm('costs.view') as ok) v
  where pp.business_id = (select app.biz()) and (select app.any_perm('pricing.view','pricing.manage'));
create view public.v_standard_costs with (security_barrier) as
  select s.id, s.product_id, p.name as product, u.code as unit, s.method, s.from_date, s.to_date, s.records, s.input_cost, s.output_qty, s.unit_cost, s.previous_cost, s.included, s.note, s.effective_from, s.effective_to, f.full_name as approved_by_name
  from public.standard_costs s join public.products p on p.id = s.product_id join public.items i on i.id = s.item_id join public.units u on u.id = i.unit_id left join public.profiles f on f.id = s.approved_by where s.business_id = (select app.biz()) and (select app.has_perm('costs.view'));
create view public.v_writedowns with (security_barrier) as
  select w.id, w.writedown_no, w.item_id, i.name as item, u.code as unit, w.writedown_date, w.unit_value, w.quantity, w.cost_before, w.amount, w.reason, w.status, w.requested_by, r.full_name as requested_by_name, d.full_name as decided_by_name, w.decided_at, w.decision_note, w.created_at
  from public.inventory_writedowns w join public.items i on i.id = w.item_id join public.units u on u.id = i.unit_id left join public.profiles r on r.id = w.requested_by left join public.profiles d on d.id = w.decided_by where w.business_id = (select app.biz()) and (select app.any_perm('costs.view','costs.approve','finance.view'));

create or replace view public.v_people with (security_barrier) as
  select s.id, s.profile_id, s.full_name, s.job_title from public.staff s where s.is_active and s.business_id = (select app.biz()) and (select app.any_perm('staff.view','production.manage','assets.manage','inventory.adjust'));
do $$ declare v text := rtrim(trim(pg_get_viewdef('public.v_approvals'::regclass)), ';'); begin execute 'create or replace view public.v_approvals with (security_barrier) as ' || v || $q$
  union all select 'job', j.id, j.bag_ref, j.stage || ': ' || app.qty(j.output_qty) || ' ' || j.unit || ' ' || j.product, null::numeric, coalesce(j.worker, c.full_name), j.created_by, j.created_at, '/production/jobs/' || j.id from public.v_jobs j left join public.profiles c on c.id = j.created_by where j.status = 'submitted' and (select app.has_perm('production.approve'))
  union all select 'packing', s.id, s.session_no, s.product || ': ' || s.summary, null::numeric, s.created_by_name, s.created_by, s.created_at, '/packing/' || s.id from public.v_packing s where s.status = 'submitted' and (select app.has_perm('production.approve'))
  union all select 'write_down', w.id, w.writedown_no, 'Lower the value of ' || w.item || ' (' || w.reason || ')', w.amount, w.requested_by_name, w.requested_by, w.created_at, '/pricing/write-downs' from public.v_writedowns w where w.status = 'pending' and (select app.has_perm('costs.approve'))$q$; end $$;

-- ---------- Where a batch came from and where it went ----------
create function public.get_trace(p_lot uuid) returns jsonb language plpgsql stable security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.view','production.view','costs.view'); v_up jsonb; v_down jsonb; v_sales jsonb; v_all uuid[];
begin
  if not app.sees_factory() or not exists (select 1 from inventory_lots where id = p_lot and business_id = b) then raise exception 'That batch was not found.'; end if;
  with recursive edge as (select n.lot_id as par, j.output_lot_id as child, j.bag_ref as ref, '/production/jobs/' || j.id as link from job_inputs n join production_jobs j on j.id = n.job_id where n.business_id = b and n.lot_id is not null and j.output_lot_id is not null and n.quantity > 0
      union select x.lot_id, l.lot_id, s.session_no, '/packing/' || s.id from packing_sources x join packing_sessions s on s.id = x.session_id and s.status = 'completed' join packing_lines l on l.session_id = s.id where x.business_id = b and x.lot_id is not null
      union select x.lot_id, s.leftover_lot_id, s.session_no, '/packing/' || s.id from packing_sources x join packing_sessions s on s.id = x.session_id and s.status = 'completed' where x.business_id = b and x.lot_id is not null and s.leftover_lot_id is not null),
    up as (select par as id, ref, link, 1 as d from edge where child = p_lot union select e.par, e.ref, e.link, up.d + 1 from edge e join up on e.child = up.id where up.d < 12),
    down as (select child as id, ref, link, 1 as d from edge where par = p_lot union select e.child, e.ref, e.link, down.d + 1 from edge e join down on e.par = down.id where down.d < 12),
    info as (select l.id, l.lot_number, i.name as item, i.item_type, u.code as unit, l.quantity_produced as quantity, l.production_date as day, sp.name as supplier, g.receipt_no, pu.purchase_no, pu.id as purchase_id, (select coalesce(sum(quantity),0) from inventory_balances where lot_id = l.id) as left_now from inventory_lots l join items i on i.id = l.item_id join units u on u.id = i.unit_id left join suppliers sp on sp.id = l.supplier_id left join goods_receipts g on g.id = l.receipt_id left join purchases pu on pu.id = g.purchase_id where l.business_id = b)
  select (select coalesce(jsonb_agg(to_jsonb(info) || jsonb_build_object('ref',x.ref,'link',x.link) order by x.d desc, info.day),'[]') from (select id, min(d) d, min(ref) ref, min(link) link from up group by id) x join info on info.id = x.id),
    (select coalesce(jsonb_agg(to_jsonb(info) || jsonb_build_object('ref',x.ref,'link',x.link) order by x.d, info.day),'[]') from (select id, min(d) d, min(ref) ref, min(link) link from down group by id) x join info on info.id = x.id),
    (select coalesce(array_agg(distinct id),'{}') from down) || p_lot into v_up, v_down, v_all;
  select coalesce(jsonb_agg(jsonb_build_object('order_id',o.id,'order_no',o.order_no,'delivery_no',d.delivery_no,'day',d.dispatch_date,'item',i.name,'quantity',di.quantity - di.returned_qty,'unit',u.code,'customer',case when app.any_perm('sales.view','customers.view') then c.full_name end) order by d.dispatch_date),'[]') into v_sales
    from sales_delivery_items di join sales_deliveries d on d.id = di.delivery_id join sales_orders o on o.id = d.order_id join customers c on c.id = o.customer_id join items i on i.id = di.item_id join units u on u.id = i.unit_id where di.lot_id = any(v_all);
  return jsonb_build_object('lot', (select to_jsonb(l) from (select x.id, x.lot_number, i.name as item, u.code as unit, x.quantity_produced as quantity, x.production_date as day, sp.name as supplier, pu.purchase_no, pu.id as purchase_id from inventory_lots x join items i on i.id = x.item_id join units u on u.id = i.unit_id left join suppliers sp on sp.id = x.supplier_id left join goods_receipts g on g.id = x.receipt_id left join purchases pu on pu.id = g.purchase_id where x.id = p_lot) l), 'from', v_up, 'into', v_down, 'sales', v_sales);
end $$;

-- ---------- Reports ----------
create function app.rep_factory(b uuid, f date, t date) returns jsonb language sql stable security definer set search_path = '' as $$
  with j as (select * from public.v_jobs where status <> 'cancelled'), d as (select e.*, x.worker_id from public.v_job_entries e join public.v_jobs x on x.id = e.job_id where e.voided_at is null and e.entry_date between f and t),
  ent as (select entry_date, staff_id, worker, product, stage, unit, output_qty, loss_qty from d),
  done as (select *, (original_qty - leftover_qty) * ratio as basis from j where status = 'completed' and completed_on between f and t), iss as (select *, original_qty * ratio as basis from j where started_on between f and t),
  grp as (select g.k, g.name, g.unit, (select sum(output_qty) from ent where unit = g.unit and case g.k when 'worker' then worker when 'product' then product else stage end = g.name) as output, (select sum(loss_qty) from ent where unit = g.unit and case g.k when 'worker' then worker when 'product' then product else stage end = g.name) as loss,
      (select count(distinct entry_date) from ent where output_qty > 0 and unit = g.unit and case g.k when 'worker' then worker when 'product' then product else stage end = g.name) as days
    from (select distinct k, name, unit from (select 'worker' k, worker name, unit from j where started_on <= t and coalesce(completed_on, t) >= f union all select 'worker', worker, unit from ent union all select 'product', product, unit from j where started_on <= t and coalesce(completed_on, t) >= f union all select 'stage', stage, unit from j where started_on <= t and coalesce(completed_on, t) >= f) q where name is not null) g),
  full_ as (select grp.*, i.n as assigned, i.q as issued, c.n as completed, c.y as yield_pct, c.dd as avg_days, o.n as open_now, round(grp.output / nullif(grp.days,0), 2) as per_day from grp
    left join lateral (select count(*) n, sum(basis) q from iss where unit = grp.unit and case grp.k when 'worker' then worker when 'product' then product else stage end = grp.name) i on true
    left join lateral (select count(*) n, round(sum(output_qty) filter (where basis > 0) / nullif(sum(basis),0) * 100, 1) y, round(avg(days),1) dd from done where unit = grp.unit and case grp.k when 'worker' then worker when 'product' then product else stage end = grp.name) c on true
    left join lateral (select count(*) n from j where status in ('active','submitted') and unit = grp.unit and case grp.k when 'worker' then worker when 'product' then product else stage end = grp.name) o on true)
  select jsonb_build_object('assigned', (select count(*) from iss), 'completed', (select count(*) from done), 'open', (select count(*) from j where status in ('active','submitted')), 'overdue', (select count(*) from j where overdue), 'yield_pct', (select round(sum(output_qty) filter (where basis > 0) / nullif(sum(basis),0) * 100, 1) from done), 'avg_days', (select round(avg(days),1) from done),
    'by_worker', (select coalesce(jsonb_agg(to_jsonb(x) - 'k' order by output desc nulls last, name),'[]') from full_ x where k = 'worker'), 'by_product', (select coalesce(jsonb_agg(to_jsonb(x) - 'k' order by output desc nulls last, name),'[]') from full_ x where k = 'product'), 'by_stage', (select coalesce(jsonb_agg(to_jsonb(x) - 'k' order by output desc nulls last, name),'[]') from full_ x where k = 'stage'),
    'by_day', (select coalesce(jsonb_agg(x order by period, product),'[]') from (select entry_date as period, product, unit, sum(output_qty) as output, sum(loss_qty) as loss, count(distinct staff_id) as workers from ent group by 1,2,3) x), 'by_week', (select coalesce(jsonb_agg(x order by period, product),'[]') from (select date_trunc('week',entry_date)::date as period, product, unit, sum(output_qty) as output, sum(loss_qty) as loss, count(distinct staff_id) as workers from ent group by 1,2,3) x),
    'by_month', (select coalesce(jsonb_agg(x order by period, product),'[]') from (select date_trunc('month',entry_date)::date as period, product, unit, sum(output_qty) as output, sum(loss_qty) as loss, count(distinct staff_id) as workers from ent group by 1,2,3) x), 'by_year', (select coalesce(jsonb_agg(x order by period, product),'[]') from (select to_char(entry_date,'YYYY') as period, product, unit, sum(output_qty) as output, sum(loss_qty) as loss, count(distinct staff_id) as workers from ent group by 1,2,3) x),
    'issued', (select coalesce(jsonb_agg(x order by quantity desc),'[]') from (select input_item as material, input_unit as unit, count(*) as bags, sum(original_qty - leftover_qty) as quantity from iss group by 1,2) x),
    'entries', (select coalesce(jsonb_agg(jsonb_build_object('date',entry_date,'worker',worker,'bag',bag_ref,'product',product,'stage',stage,'output',output_qty,'loss',loss_qty,'unit',unit) order by entry_date, created_at),'[]') from d),
    'jobs', (select coalesce(jsonb_agg(jsonb_build_object('bag',bag_ref,'product',product,'stage',stage,'worker',worker,'started',started_on,'completed',completed_on,'input',original_qty - leftover_qty,'input_unit',input_unit,'output',output_qty,'loss',loss_qty,'unit',unit,'yield_pct',yield_pct,'expected_pct',expected_yield_pct,'days',days,'status',status) order by started_on, bag_ref),'[]') from j where started_on <= t and coalesce(completed_on, t) >= f)) $$;
create function app.rep_processed(b uuid, f date, t date) returns jsonb language sql stable security definer set search_path = '' as $$
  with s as (select * from public.v_processed where quantity > 0)
  select jsonb_build_object('batches', (select count(*) from s), 'oldest', (select max(age_days) from s), 'stored', (select count(*) from public.v_containers where holds > 0), 'value', (select sum(value) from s),
    'by_item', (select coalesce(jsonb_agg(x order by item),'[]') from (select item, unit, count(*) batches, sum(quantity) quantity, sum(quantity) filter (where ready) awaiting, sum(packed) packed, max(age_days) age_days, sum(value) as value from s group by 1,2) x),
    'list', (select coalesce(jsonb_agg(jsonb_build_object('batch',lot_number,'item',item,'bag',bag_ref,'raw_lot',raw_lot,'date',production_date,'age_days',age_days,'produced',quantity_produced,'packed',packed,'used_further',used_further,'remaining',quantity,'unit',unit,'store',warehouse,'containers',(select string_agg((c->>'kind') || ' ' || (c->>'ref') || coalesce(', ' || (c->>'location'),''), '; ') from jsonb_array_elements(places) c),'value',value) order by production_date nulls first),'[]') from s)) $$;
create function app.rep_packing(b uuid, f date, t date) returns jsonb language sql stable security definer set search_path = '' as $$
  with s as (select * from public.v_packing where status = 'completed' and pack_date between f and t)
  select jsonb_build_object('sessions', (select count(*) from s), 'packs', (select coalesce(sum(packs),0) from s), 'repacked', (select count(*) from s where kind = 'repack'), 'packaging_cost', (select sum(packaging_cost) from s),
    'by_size', (select coalesce(jsonb_agg(x order by item),'[]') from (select l.item, l.unit, sum(l.packs) packs, sum(l.material_qty) quantity, sum(l.material_cost + l.packaging_cost) as cost from public.v_packing_lines l join s on s.id = l.session_id group by 1,2) x),
    'materials', (select coalesce(jsonb_agg(x order by item),'[]') from (select m.item, m.unit, sum(m.planned_qty) planned, sum(m.quantity) used, sum(m.cost) as cost from public.v_packing_materials m join s on s.id = m.session_id group by 1,2) x),
    'list', (select coalesce(jsonb_agg(jsonb_build_object('session',session_no,'date',pack_date,'product',product,'kind',kind,'source',source_lot,'made',summary,'packs',packs,'used',material_qty,'wastage',wastage_qty,'remaining',remaining_after,'unit',unit,'worker',worker) order by pack_date, session_no),'[]') from s)) $$;
create function app.rep_finished(b uuid, f date, t date) returns jsonb language sql stable security definer set search_path = '' as $$
  with l as (select x.*, k.quantity as size, pu.code as size_unit, p.name as product from public.inventory_balances q join public.v_stock_lines x on x.id = q.id left join public.pack_sizes k on k.item_id = x.item_id left join public.products p on p.id = k.product_id left join public.items bi on bi.id = p.base_item_id left join public.units pu on pu.id = bi.unit_id where x.item_type = 'finished_good' and q.business_id = b and x.quantity > 0),
  sold as (select di.item_id, sum(di.quantity) q from public.sales_delivery_items di join public.sales_deliveries d on d.id = di.delivery_id where d.business_id = b and d.dispatch_date between f and t group by 1)
  select jsonb_build_object('products', (select count(distinct item_id) from l), 'units', (select coalesce(sum(quantity),0) from l), 'value', (select sum(value) from l), 'dispatched', (select coalesce(sum(q),0) from sold),
    'by_item', (select coalesce(jsonb_agg(jsonb_build_object('item',s.name,'product',p.name,'size',k.quantity,'size_unit',u.code,'units',s.on_hand,'unit',s.unit,'total',s.on_hand * k.quantity,'reserved',s.reserved,'available',s.available,'dispatched',coalesce(sold.q,0),'value',s.value) order by s.name),'[]') from public.v_stock s left join public.pack_sizes k on k.item_id = s.id left join public.products p on p.id = k.product_id left join public.items bi on bi.id = p.base_item_id left join public.units u on u.id = bi.unit_id left join sold on sold.item_id = s.id where s.item_type = 'finished_good' and (s.on_hand > 0 or sold.q > 0 or s.reserved > 0)),
    'list', (select coalesce(jsonb_agg(jsonb_build_object('item',item,'batch',lot_number,'store',warehouse,'made',production_date,'expiry',expiry_date,'units',quantity,'total',quantity * size,'size_unit',size_unit,'sold',sold,'value',value) order by item, production_date),'[]') from l)) $$;
create function app.rep_costing(b uuid, f date, t date) returns jsonb language sql stable security definer set search_path = '' as $$
  with j as (select * from public.v_jobs where status = 'completed' and output_qty > 0 and completed_on between f and t), s as (select product_id, unit_cost from public.standard_costs where business_id = b and effective_to is null)
  select jsonb_build_object('jobs', (select count(*) from j), 'material', (select coalesce(sum(input_cost),0) from j), 'other', (select coalesce(sum(extra_cost),0) from j),
    'by_product', (select coalesce(jsonb_agg(x order by product, stage),'[]') from (select j.product, j.stage, j.unit, count(*) bags, sum(j.input_cost) material, sum(j.extra_cost) other, sum(j.total_cost) total, sum(j.output_qty) output, round(sum(j.total_cost)/sum(j.output_qty),2) average, max(case when p.base_item_id = j.output_item_id then s.unit_cost end) standard, round(sum(j.total_cost)/sum(j.output_qty),2) - max(case when p.base_item_id = j.output_item_id then s.unit_cost end) variance,
        round(sum(j.output_qty)/nullif(sum((j.original_qty-j.leftover_qty)*j.ratio),0)*100,1) yield_pct, max(j.expected_yield_pct) expected_pct, round(sum(j.output_qty)/nullif(sum((j.original_qty-j.leftover_qty)*j.ratio),0)*100,1) - max(j.expected_yield_pct) yield_variance from j join public.products p on p.id = j.product_id left join s on s.product_id = j.product_id group by 1,2,3) x),
    'batches', (select coalesce(jsonb_agg(jsonb_build_object('bag',bag_ref,'product',product,'stage',stage,'date',completed_on,'material',input_cost,'other',extra_cost,'total',total_cost,'output',output_qty,'unit',unit,'unit_cost',round(unit_cost,2),'yield_pct',yield_pct) order by completed_on, bag_ref),'[]') from j),
    'packs', (select coalesce(jsonb_agg(jsonb_build_object('item',name,'base',round(base_cost,2),'material',material_cost,'packaging',packaging_cost,'other',other_cost,'total',total_cost,'in_store',round(stock_cost,2)) order by product, quantity),'[]') from public.v_packs where is_active),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('date',effective_from::date,'product',product,'previous',previous_cost,'cost',unit_cost,'records',records,'staff',approved_by_name,'change_pct',round((unit_cost-previous_cost)/nullif(previous_cost,0)*100,1)) order by effective_from desc),'[]') from public.v_standard_costs)) $$;
create function app.rep_pricing(b uuid, f date, t date) returns jsonb language sql stable security definer set search_path = '' as $$
  with k as (select v.*, greatest(v.total_cost, v.stock_cost) as ref from public.v_packs v where v.is_active), r as (select k.*, pl.name as price_list, pl.sort, (k.prices->>pl.key)::numeric as price from k cross join public.price_lists pl where pl.business_id = b and k.prices ? pl.key),
  h as (select * from public.v_price_history where effective_from::date between f and t)
  select jsonb_build_object('sizes', (select count(*) from k), 'unpriced', (select count(*) from k where prices is null), 'below', (select count(distinct item_id) from r where price < ref), 'changes', (select count(*) from h where previous_price is not null),
    'prices', (select coalesce(jsonb_agg(jsonb_build_object('item',name,'list',price_list,'price',price,'cost',ref,'profit',price-ref,'margin',round((price-ref)/nullif(price,0)*100,1),'markup',round((price-ref)/nullif(ref,0)*100,1)) order by product, quantity, sort),'[]') from r),
    'below_cost', (select coalesce(jsonb_agg(jsonb_build_object('item',name,'list',price_list,'price',price,'cost',ref,'loss',ref-price,'loss_pct',round((ref-price)/nullif(ref,0)*100,1),'available',available,'total_loss',round((ref-price)*greatest(available,0),2)) order by product, quantity),'[]') from r where price < ref),
    'cost_up', (select coalesce(jsonb_agg(x order by change_pct desc),'[]') from (select i.name as item, a.unit_cost as cost, z.unit_cost as previous, round((a.unit_cost - z.unit_cost) / z.unit_cost * 100, 1) as change_pct from public.items i cross join lateral (select unit_cost, created_at from public.product_cost_records where item_id = i.id and not is_void order by created_at desc limit 1) a cross join lateral (select unit_cost from public.product_cost_records where item_id = i.id and not is_void and created_at < a.created_at order by created_at desc limit 1) z where i.business_id = b and z.unit_cost > 0 and a.unit_cost > z.unit_cost * (1 + (select cost_increase_threshold_pct from public.businesses where id = b) / 100)) x),
    'cuts', (select coalesce(jsonb_agg(jsonb_build_object('date',effective_from::date,'item',item,'list',price_list,'previous',previous_price,'price',price,'change_pct',round((price-previous_price)/previous_price*100,1),'reason',note) order by effective_from desc),'[]') from h where price <= previous_price * 0.9),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('date',effective_from::date,'item',item,'list',price_list,'previous',previous_price,'price',price,'cost',greatest(unit_cost,stock_cost),'profit',profit,'staff',staff,'reason',note) order by effective_from desc),'[]') from h)) $$;
select app.patch('app.run_report(uuid,text,date,date)', $q$when 'months' then$q$, $q$when 'factory' then app.rep_factory(b,f,t) when 'processed' then app.rep_processed(b,f,t) when 'packing' then app.rep_packing(b,f,t) when 'finished' then app.rep_finished(b,f,t) when 'costing' then app.rep_costing(b,f,t) when 'pricing' then app.rep_pricing(b,f,t) when 'months' then$q$);
select app.patch('public.get_report(text,date,date)', $q$('procurement','inventory','production')$q$, $q$('procurement','inventory','production','costing','pricing')$q$);

-- ---------- Security: same rules as every other table ----------
do $$
declare t record; v text;
begin
  for t in select * from (values ('process_types','*'),('products','*'),('product_stages','*'),('storage_containers','*'),('production_jobs','costs.view'),('job_inputs','costs.view'),('job_entries','production.manage,production.approve,costs.view'),('job_costs','costs.view'),('pack_sizes','costs.view'),('packing_sessions','costs.view'),('packing_sources','costs.view'),('packing_lines','costs.view'),('packing_materials','costs.view'),
      ('stock_placements','inventory.view,production.manage'),('standard_costs','costs.view'),('inventory_writedowns','costs.view')) x(tbl, perms) loop
    v := case when t.perms = '*' then 'true' else '(select app.any_perm(''' || replace(t.perms, ',', ''',''') || '''))' end;
    execute format('alter table public.%I enable row level security', t.tbl); execute format('revoke all on public.%I from anon, authenticated', t.tbl); execute format('grant select on public.%I to authenticated', t.tbl);
    execute format('create policy read_by_permission on public.%I for select to authenticated using (business_id = (select app.biz()) and %s)', t.tbl, v);
  end loop;
  for t in select unnest(array['v_products','v_jobs','v_job_entries','v_job_inputs','v_job_costs','v_raw_lots','v_processed','v_containers','v_packing','v_packing_lines','v_packing_materials','v_packing_sources','v_packs','v_price_history','v_standard_costs','v_writedowns']) as n loop
    execute format('revoke all on public.%I from anon, authenticated', t.n); execute format('grant select on public.%I to authenticated', t.n); end loop;
  for t in select p.oid::regprocedure as sig, n.nspname, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public','app') and p.prokind = 'f' and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
      and p.proname <> 'setup_needed' and has_function_privilege('anon', p.oid, 'execute') loop   -- only the functions added here: older ones are already closed
    execute format('revoke all on function %s from public, anon, authenticated', t.sig);
    if t.nspname = 'public' and t.proname not in ('bootstrap_business','run_daily_jobs') then execute format('grant execute on function %s to authenticated', t.sig); end if;
    if t.nspname = 'public' then execute format('grant execute on function %s to service_role', t.sig); end if; end loop;
end $$;
select app.patch('app.can_read_file(text,uuid)', $q$when 'production_batch'$q$, $q$when 'product' then app.biz() is not null when 'packing_session' then app.any_perm('production.view','inventory.view') when 'production_batch'$q$);
-- helpers the views evaluate as the caller (the app schema is not reachable through the API)
grant execute on function app.stage_inputs(uuid, int), app.unit_ratio(uuid, uuid), app.sees_factory(), app.my_staff(), app.pack_cost(uuid) to authenticated;
grant select, insert, update, delete on all tables in schema public to service_role;
drop function app.patch(regprocedure, text[]);
notify pgrst, 'reload schema';

-- ===== 20270102000300_batches.sql =====
-- =====================================================================
-- 9. Production batches: one day's work on one product, shared between
--    workers. "20 bags of beans today: A takes 5, B takes 5, C takes 10."
--
-- A batch (production_runs) groups the jobs that already exist. Where a worker
-- does one bag at a time, every bag stays its own job with its own yield: the
-- first is open, the rest wait, and the next opens when one is finished.
-- Other work (grinding, frying) is one job for each worker.
--
-- Nothing already recorded is changed. A second run stops at the first line.
-- =====================================================================
do $$ begin if to_regclass('public.production_runs') is not null then raise exception 'The batch update is already installed. Nothing was changed.'; end if; end $$;

create function app.patch(p_fn regprocedure, variadic p_pairs text[]) returns void language plpgsql set search_path = '' as $$
declare s text := replace(pg_get_functiondef(p_fn), chr(13), ''); i int := 1; v_find text;
begin
  while i < array_length(p_pairs, 1) loop
    -- Spacing is ignored: text pasted into a browser can arrive with other line endings or indents
    v_find := regexp_replace(regexp_replace(p_pairs[i], '([^[:alnum:]_[:space:]])', '\\\1', 'g'), '[[:space:]]+', '\\s+', 'g');
    if s !~ v_find then raise exception 'Could not update %: "%" not found.', p_fn, left(p_pairs[i], 80); end if;
    s := regexp_replace(s, v_find, replace(p_pairs[i+1], '\', '\\'), 'g'); i := i + 2;
  end loop;
  execute s;
end $$;

create table public.production_runs (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id), run_no text not null,
  product_id uuid not null references public.products(id), stage_id uuid not null references public.product_stages(id),
  warehouse_id uuid not null references public.warehouses(id), started_on date not null,
  quantity numeric(18,4) not null check (quantity > 0), bags int check (bags > 0), bag_size numeric(18,4) check (bag_size > 0), notes text,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(), unique (business_id, run_no)
);
create index runs_recent_idx on public.production_runs(business_id, started_on desc);
alter table public.production_jobs add column run_id uuid references public.production_runs(id), add column bag_no int, add column bags int;
alter table public.production_jobs drop constraint production_jobs_status_check, add constraint production_jobs_status_check check (status in ('waiting','active','submitted','completed','cancelled'));
create index jobs_run_idx on public.production_jobs(run_id); create index jobs_waiting_idx on public.production_jobs(worker_id) where status = 'waiting';

insert into public.document_sequences(business_id, doc_type, prefix, padding) select id, 'run', 'B-', 4 from public.businesses on conflict do nothing;
create function app.seed_runs() returns trigger language plpgsql security definer set search_path = public, app, pg_temp as $$
begin insert into document_sequences(business_id, doc_type, prefix, padding) values (new.id, 'run', 'B-', 4) on conflict do nothing; return new; end $$;
create trigger seed_runs after insert on public.businesses for each row execute function app.seed_runs();

-- ---------- Starting work ----------
select app.patch('public.job_start(jsonb,uuid)',
  $q$if v_busy is not null then raise exception$q$, $q$if v_busy is not null and app.uid(p,'run_id') is null then raise exception$q$,
  $q$original_qty, started_on, one_at_a_time, custom, notes, created_by)$q$, $q$original_qty, started_on, one_at_a_time, custom, notes, created_by, run_id, bag_no, bags, status)$q$,
  $q$'{}', app.txt(p,'notes'), auth.uid()) returning * into j;$q$, $q$'{}', app.txt(p,'notes'), auth.uid(), case when p ? 'run_id' then app.own(b,'production_runs',app.uid(p,'run_id'),'The batch') end, app.num(p,'bag_no')::int, app.num(p,'bags')::int, case when v_busy is null then 'active' else 'waiting' end) returning * into j;$q$,
  $q$Give this bag its own reference.$q$, $q$Use another one.$q$,
  $q$% still has a bag open. Finish it before giving out another.$q$, $q$% still has work open. Finish it first.$q$);
select app.patch('public.job_entry(jsonb,uuid)', $q$You can only record work on your own bag.$q$, $q$You can only record your own work.$q$, $q$This bag was given out on %.$q$, $q$This work started on %.$q$, $q$That is more than the bag held.$q$, $q$That is more than was given out.$q$);
select app.patch('public.job_finish(jsonb,uuid)', $q$what can be left in the bag.$q$, $q$what can be left.$q$);
select app.patch('public.job_cancel(jsonb,uuid)', $q$j := app.job_lock(b, app.uid(p,'id'), 'active');$q$, $q$j := app.job_lock(b, app.uid(p,'id'), 'active', 'waiting');$q$);
select app.patch('app.job_lock(uuid,uuid,text[])', $q$when 'submitted' then 'waiting for approval'$q$, $q$when 'submitted' then 'waiting for approval' when 'waiting' then 'not started yet'$q$, $q$That bag was not found.$q$, $q$That work was not found.$q$);
-- Sending work back: the next bag may have opened by itself. If nobody has touched it, it waits again.
select app.patch('public.job_decide(jsonb,uuid)', $q$begin update production_jobs set status = 'active', completed_on = null$q$,
  $q$begin
      if j.one_at_a_time then update production_jobs x set status = 'waiting', updated_at = now() where x.worker_id = j.worker_id and x.one_at_a_time and x.status = 'active' and x.run_id is not null and not exists (select 1 from job_entries e where e.job_id = x.id and e.voided_at is null); end if;
      update production_jobs set status = 'active', completed_on = null$q$);
select app.patch('app.rep_factory(uuid,date,date)', $q$status in ('active','submitted')$q$, $q$status in ('waiting','active','submitted')$q$);

create function app.next_bag(p_worker uuid, p_date date) returns void language plpgsql security definer set search_path = public, app, pg_temp as $$
begin
  if p_worker is null or exists (select 1 from production_jobs where worker_id = p_worker and one_at_a_time and status = 'active') then return; end if;
  update production_jobs set status = 'active', started_on = greatest(started_on, p_date), updated_at = now()
    where id = (select j.id from production_jobs j join production_runs r on r.id = j.run_id where j.worker_id = p_worker and j.status = 'waiting' order by r.started_on, r.created_at, j.bag_no limit 1);
end $$;
create function app.open_next_bag() returns trigger language plpgsql security definer set search_path = public, app, pg_temp as $$
begin perform app.next_bag(new.worker_id, coalesce(new.completed_on, app.today(new.business_id))); return null; end $$;
create trigger open_next_bag after update of status on public.production_jobs for each row when (new.one_at_a_time and old.status = 'active' and new.status in ('submitted','completed','cancelled')) execute function app.open_next_bag();

-- shares: who does how much. With bag_size the amounts are bags, otherwise they are in the material's own unit.
create function public.run_start(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage','inventory.adjust'); v_prev jsonb; s product_stages; t process_types; pr products; r production_runs; v_in uuid; v_lot uuid := app.uid(p,'lot_id'); v_store uuid; v_size numeric := app.num(p,'bag_size'); x jsonb; v_shares jsonb := coalesce(p->'shares','[]'); v_amount numeric; v_total numeric := 0; v_have numeric; v_unit text; v_workers uuid[] := '{}'; w uuid; n int := 0; k int := 0; v_job jsonb; v_mats jsonb; m jsonb; v_done numeric := 0; v_part numeric; v_left jsonb := '{}'; i int;
begin
  v_prev := app.idem(b, p_key, 'run_start'); if v_prev is not null then return v_prev; end if;
  select * into s from product_stages where id = app.uid(p,'stage_id') and business_id = b and is_active; if not found then raise exception 'Choose the product and the work.'; end if;
  select * into t from process_types where id = s.process_type_id; select * into pr from products where id = s.product_id;
  v_store := app.own(b,'warehouses',app.uid(p,'warehouse_id'),'Store');
  if jsonb_array_length(v_shares) = 0 then raise exception 'Say who is working, and how much each person takes.'; end if;
  if v_size is not null and v_size <= 0 then raise exception 'Enter the weight of one bag.'; end if;
  for x in select * from jsonb_array_elements(v_shares) loop
    v_amount := app.num(x,'amount'); w := app.uid(x,'worker_id');
    if coalesce(v_amount,0) <= 0 then raise exception 'Enter how much each person takes.'; end if;
    if v_size is not null and v_amount <> trunc(v_amount) then raise exception 'Bags must be whole numbers.'; end if;
    if w is null and (s.needs_worker or jsonb_array_length(v_shares) > 1) then raise exception 'Choose the worker.'; end if;
    if w = any(v_workers) then raise exception '% is in the list twice. Put all their work on one line.', (select full_name from staff where id = w and business_id = b); end if;
    if w is not null then v_workers := v_workers || w; end if;
    v_total := v_total + v_amount; n := n + 1; end loop;
  if v_size is not null and v_total > 200 then raise exception 'Give out at most 200 bags in one batch.'; end if;
  perform 1 from staff where id = any(v_workers) and business_id = b order by id for update;
  v_in := coalesce((select item_id from inventory_lots where id = v_lot and business_id = b), app.uid(p,'input_item_id'), (app.stage_inputs(pr.id, s.seq))[1]);
  perform app.lock_item(app.own(b,'items',v_in,'Material')); select u.code into v_unit from items i2 join units u on u.id = i2.unit_id where i2.id = v_in;
  select coalesce(sum(quantity),0) into v_have from inventory_balances where item_id = v_in and warehouse_id = v_store and (v_lot is null or lot_id = v_lot);
  if v_total * coalesce(v_size,1) > v_have then raise exception 'This needs % %, but only % % is in this store.', app.qty(v_total * coalesce(v_size,1)), v_unit, app.qty(v_have), v_unit; end if;

  insert into production_runs(business_id, run_no, product_id, stage_id, warehouse_id, started_on, quantity, bags, bag_size, notes, created_by)
    values (b, app.next_no(b,'run'), pr.id, s.id, v_store, app.dt(b,p,'started_on'), v_total * coalesce(v_size,1), case when v_size is not null then v_total end, v_size, app.txt(p,'notes'), auth.uid()) returning * into r;
  n := 0;
  for x in select * from jsonb_array_elements(v_shares) loop
    v_amount := app.num(x,'amount'); n := n + 1;
    for i in 1..(case when v_size is not null and t.one_at_a_time then v_amount::int else 1 end) loop
      k := k + 1; v_part := case when v_size is not null and t.one_at_a_time then 1 else v_amount end; v_done := v_done + v_part; v_mats := '[]';
      -- oil and the like are shared out by the amount of work; the last share takes what rounding leaves
      for m in select * from jsonb_array_elements(coalesce(p->'materials','[]')) loop
        declare q numeric := round(app.num(m,'quantity') * v_done / v_total, 3) - coalesce((v_left->>(m->>'item_id'))::numeric, 0); begin
          if q > 0 then v_mats := v_mats || jsonb_build_array(m || jsonb_build_object('quantity', q)); v_left := v_left || jsonb_build_object(m->>'item_id', coalesce((v_left->>(m->>'item_id'))::numeric, 0) + q); end if; end; end loop;
      v_job := public.job_start(jsonb_build_object('stage_id', s.id, 'worker_id', x->>'worker_id', 'asset_id', p->>'asset_id', 'lot_id', v_lot, 'input_item_id', v_in, 'quantity', v_part * coalesce(v_size,1), 'bag_ref', r.run_no || '-' || k, 'warehouse_id', v_store, 'started_on', r.started_on, 'notes', p->>'notes', 'materials', v_mats,
        'run_id', r.id, 'bag_no', k, 'bags', case when v_size is not null then v_part end), gen_random_uuid());
    end loop; end loop;
  perform app.audit(b,'create','production_runs',r.id, r.run_no || ': ' || coalesce(r.bags || case when r.bags = 1 then ' bag, ' else ' bags, ' end, '') || app.qty(r.quantity) || ' ' || v_unit || ' for ' || pr.name || ', ' || lower(s.name) || case when cardinality(v_workers) > 0 then ', ' || cardinality(v_workers) || case when cardinality(v_workers) = 1 then ' worker' else ' workers' end else '' end);
  return app.done(p_key, jsonb_build_object('id', r.id, 'number', r.run_no, 'jobs', k));
end $$;

-- The day's output for several workers in one go. All of it is saved, or none.
create function public.run_entry(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; x jsonb; n int := 0;
begin
  v_prev := app.idem(b, p_key, 'run_entry'); if v_prev is not null then return v_prev; end if;
  for x in select * from jsonb_array_elements(coalesce(p->'entries','[]')) loop
    continue when coalesce(app.num(x,'output_qty'),0) = 0 and coalesce(app.num(x,'loss_qty'),0) = 0;
    begin perform public.job_entry(x || jsonb_build_object('entry_date', p->>'entry_date'), gen_random_uuid());
    exception when raise_exception then raise exception '%: %', (select coalesce(w.full_name, j.bag_ref) from production_jobs j left join staff w on w.id = j.worker_id where j.id = app.uid(x,'job_id') and j.business_id = b), sqlerrm; end;
    n := n + 1; end loop;
  if n = 0 then raise exception 'Enter what was produced.'; end if;
  return app.done(p_key, jsonb_build_object('saved', n));
end $$;

-- Gives untouched work to somebody else
create function public.job_assign(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; j production_jobs; v_to uuid := app.own(b,'staff',app.uid(p,'worker_id'),'The worker'); v_name text; v_today date := app.today(b);
begin
  v_prev := app.idem(b, p_key, 'job_assign'); if v_prev is not null then return v_prev; end if;
  j := app.job_lock(b, app.uid(p,'id'), 'active', 'waiting'); perform 1 from staff where id in (v_to, j.worker_id) order by id for update;
  select full_name into v_name from staff where id = v_to and is_active; if not found then raise exception 'That worker is no longer active.'; end if;
  if v_to = j.worker_id then raise exception '% already has it.', v_name; end if;
  if exists (select 1 from job_entries where job_id = j.id and voided_at is null) then raise exception 'Work is already recorded on %. Finish it and enter the unused quantity instead.', j.bag_ref; end if;
  if j.one_at_a_time then
    if j.run_id is null and exists (select 1 from production_jobs where worker_id = v_to and one_at_a_time and status = 'active') then raise exception '% still has work open. Finish it first.', v_name; end if;
    update production_jobs set status = 'waiting', worker_id = v_to, updated_at = now() where id = j.id;
    if j.run_id is null then update production_jobs set status = 'active' where id = j.id; end if;
    perform app.next_bag(v_to, v_today); if j.status = 'active' then perform app.next_bag(j.worker_id, v_today); end if;
  else update production_jobs set worker_id = v_to, updated_at = now() where id = j.id; end if;
  perform app.audit(b,'update','production_jobs',j.id, j.bag_ref || ' moved ' || coalesce('from ' || (select full_name from staff where id = j.worker_id) || ' ', '') || 'to ' || v_name);
  return app.done(p_key, jsonb_build_object('id', j.id));
end $$;

-- Puts back everything in a batch that nobody has worked on
create function public.run_cancel(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('production.manage'); v_prev jsonb; r production_runs; v_reason text := app.need(p,'reason','A reason'); x uuid; n int := 0;
begin
  v_prev := app.idem(b, p_key, 'run_cancel'); if v_prev is not null then return v_prev; end if;
  select * into r from production_runs where id = app.uid(p,'id') and business_id = b for update; if not found then raise exception 'That batch was not found.'; end if;
  for x in select j.id from production_jobs j where j.run_id = r.id and j.status in ('waiting','active') and not exists (select 1 from job_entries e where e.job_id = j.id and e.voided_at is null) and not exists (select 1 from job_costs c where c.job_id = j.id) order by j.status desc, j.bag_no desc loop
    perform public.job_cancel(jsonb_build_object('id', x, 'reason', v_reason), gen_random_uuid()); n := n + 1; end loop;
  if n = 0 then raise exception 'All the work left in % has already been started.', r.run_no; end if;
  perform app.audit(b,'cancel','production_runs',r.id, r.run_no || ': ' || n || ' put back. ' || v_reason);
  return app.done(p_key, jsonb_build_object('cancelled', n));
end $$;

-- ---------- Reading ----------
create or replace view public.v_jobs with (security_barrier) as
  select j.id, j.job_no, j.bag_ref, j.product_id, p.name as product, j.stage_id, s.name as stage, j.process_type_id, t.name as process, j.worker_id, w.full_name as worker, j.asset_id, a.name as machine, j.warehouse_id, h.name as warehouse, j.input_item_id, ii.name as input_item, iu.code as input_unit, j.output_item_id, oi.name as output_item, ou.code as unit,
    j.original_qty, j.leftover_qty, j.output_qty, e.loss as loss_recorded, j.loss_qty, j.status, j.started_on, j.completed_on, j.notes, j.loss_note, j.review_note, j.custom, j.output_lot_id, j.created_by, j.created_at, ap.full_name as approved_by_name,
    x.ratio, round(j.output_qty / nullif((j.original_qty - j.leftover_qty) * x.ratio,0) * 100, 1) as yield_pct, greatest((j.original_qty - j.leftover_qty) * x.ratio - j.output_qty - case when j.status = 'completed' then (j.original_qty - j.leftover_qty) * x.ratio - j.output_qty else coalesce(e.loss,0) * x.ratio end, 0) as remaining,
    case when j.status <> 'waiting' then coalesce(j.completed_on, (select app.today(app.biz()))) - j.started_on + 1 end as days, coalesce(e.days,0) as days_worked, round(j.output_qty / nullif(e.days,0), 2) as per_day, e.last as last_entry, coalesce(e.today,0) as today_output, s.max_days, coalesce(s.expected_yield_pct, p.expected_yield_pct) as expected_yield_pct,
    j.status = 'active' and (select app.today(app.biz())) - j.started_on + 1 > s.max_days as overdue, t.uses_consumables, t.records_loss, t.needs_equipment, t.may_gain, t.fields, s.needs_approval, s.stock_daily, j.one_at_a_time as one_bag, j.worker_id = (select app.my_staff()) as mine,
    case when v.ok then j.input_cost end as input_cost, case when v.ok then j.extra_cost end as extra_cost, case when v.ok then j.input_cost + j.extra_cost end as total_cost, case when v.ok then j.stocked_cost end as stocked_cost, case when v.ok and j.status = 'completed' then round((j.input_cost + j.extra_cost) / nullif(j.output_qty,0), 4) end as unit_cost,
    j.run_id, r.run_no, j.bag_no, j.bags
  from public.production_jobs j join public.products p on p.id = j.product_id join public.product_stages s on s.id = j.stage_id join public.process_types t on t.id = j.process_type_id left join public.staff w on w.id = j.worker_id left join public.assets a on a.id = j.asset_id left join public.production_runs r on r.id = j.run_id join public.warehouses h on h.id = j.warehouse_id
    join public.items ii on ii.id = j.input_item_id join public.units iu on iu.id = ii.unit_id join public.items oi on oi.id = j.output_item_id join public.units ou on ou.id = oi.unit_id left join public.profiles ap on ap.id = j.approved_by
    left join lateral (select sum(loss_qty) loss, count(distinct entry_date) filter (where output_qty > 0) days, max(entry_date) last, sum(output_qty) filter (where entry_date = app.today(j.business_id)) today from public.job_entries where job_id = j.id and voided_at is null) e on true
    cross join lateral (select app.unit_ratio(j.input_item_id, j.output_item_id) as ratio) x cross join (select app.has_perm('costs.view') as ok) v
  where j.business_id = (select app.biz()) and ((select app.sees_factory()) or j.worker_id = (select app.my_staff()));

-- Seen through v_jobs, so a worker only ever finds a batch they are part of, and only their share of it
create view public.v_runs with (security_barrier) as
  select r.id, r.run_no, r.product_id, p.name as product, r.stage_id, s.name as stage, h.name as warehouse, r.started_on, r.bags, r.bag_size, r.quantity, j.input_item, j.input_unit, j.unit, r.notes, r.created_at,
    j.one_bag, j.jobs, j.finished, j.open, j.waiting, j.cancelled, j.workers, j.output_qty, j.today_output, j.yield_pct, j.overdue, case when j.open + j.waiting > 0 then 'in_progress' when j.finished > 0 then 'completed' else 'cancelled' end as status
  from public.production_runs r join public.products p on p.id = r.product_id join public.product_stages s on s.id = r.stage_id join public.warehouses h on h.id = r.warehouse_id
    join lateral (select count(*) as jobs, max(x.input_item) as input_item, max(x.input_unit) as input_unit, max(x.unit) as unit, bool_or(x.one_bag) as one_bag, count(*) filter (where x.status = 'completed') as finished, count(*) filter (where x.status in ('active','submitted')) as open, count(*) filter (where x.status = 'waiting') as waiting, count(*) filter (where x.status = 'cancelled') as cancelled,
        count(distinct x.worker_id) filter (where x.status <> 'cancelled') as workers, sum(x.output_qty) as output_qty, sum(x.today_output) as today_output, coalesce(bool_or(x.overdue),false) as overdue,
        round(sum(x.output_qty) filter (where x.status = 'completed') / nullif(sum((x.original_qty - x.leftover_qty) * x.ratio) filter (where x.status = 'completed'),0) * 100, 1) as yield_pct
      from public.v_jobs x where x.run_id = r.id) j on j.jobs > 0
  where r.business_id = (select app.biz());

-- ---------- Security: same rules as every other table ----------
alter table public.production_runs enable row level security; revoke all on public.production_runs, public.v_runs from anon, authenticated;
grant select on public.production_runs, public.v_runs to authenticated; grant select, insert, update, delete on public.production_runs to service_role; grant select on public.v_runs to service_role;
create policy read_by_permission on public.production_runs for select to authenticated using (business_id = (select app.biz()) and (select app.sees_factory()));
revoke all on function app.seed_runs(), app.next_bag(uuid, date), app.open_next_bag(), public.run_start(jsonb, uuid), public.run_entry(jsonb, uuid), public.job_assign(jsonb, uuid), public.run_cancel(jsonb, uuid) from public, anon, authenticated;
grant execute on function public.run_start(jsonb, uuid), public.run_entry(jsonb, uuid), public.job_assign(jsonb, uuid), public.run_cancel(jsonb, uuid) to authenticated, service_role;
drop function app.patch(regprocedure, text[]);
notify pgrst, 'reload schema';

-- ===== 20270102000400_bags.sql =====
-- =====================================================================
-- 10. Raw materials by the bag, and putting right a wrong opening entry.
--
-- * A price may be given for the unit that was typed (one bag), and the total
--   is kept exactly as typed.
-- * opening_correct replaces a wrong opening entry. The old entry, the
--   correction and both movements stay in the history. Profit is not touched.
--
-- Nothing already recorded is changed. A second run stops at the first line.
-- =====================================================================
do $$ begin if to_regprocedure('public.opening_correct(jsonb,uuid)') is not null then raise exception 'The bags update is already installed. Nothing was changed.'; end if; end $$;

create function app.patch(p_fn regprocedure, variadic p_pairs text[]) returns void language plpgsql set search_path = '' as $$
declare s text := replace(pg_get_functiondef(p_fn), chr(13), ''); i int := 1; v_find text;
begin
  while i < array_length(p_pairs, 1) loop
    -- Spacing is ignored: text pasted into a browser can arrive with other line endings or indents
    v_find := regexp_replace(regexp_replace(p_pairs[i], '([^[:alnum:]_[:space:]])', '\\\1', 'g'), '[[:space:]]+', '\\s+', 'g');
    if s !~ v_find then raise exception 'Could not update %: "%" not found.', p_fn, left(p_pairs[i], 80); end if;
    s := regexp_replace(s, v_find, replace(p_pairs[i+1], '\', '\\'), 'g'); i := i + 2;
  end loop;
  execute s;
end $$;

alter table public.stock_adjustments add column total_value numeric(18,2) check (total_value >= 0), add column corrects_id uuid references public.stock_adjustments(id), add column corrected_at timestamptz;
create unique index adjustments_corrected_once on public.stock_adjustments(corrects_id) where corrects_id is not null;

select app.patch('public.adjustment_create(jsonb,uuid)',
  $q$kind, quantity, unit_cost, expiry_date, adjustment_date, reason, requested_by)$q$, $q$kind, quantity, unit_cost, total_value, expiry_date, adjustment_date, reason, requested_by)$q$,
  $q$v_kind, v_qty, app.num(p,'unit_cost'), nullif($q$, $q$v_kind, v_qty, round(app.num(p,'unit_cost') * app.num(p,'quantity') / v_qty, 4), round(app.num(p,'unit_cost') * app.num(p,'quantity'), 2), nullif($q$);
select app.patch('app.apply_adjustment(uuid)', $q$v_val := round(a.quantity * coalesce(a.unit_cost, v_avg, 0), 2);$q$, $q$v_val := coalesce(a.total_value, round(a.quantity * coalesce(a.unit_cost, v_avg, 0), 2));$q$);

create function public.opening_correct(p jsonb, p_key uuid) returns jsonb language plpgsql security definer set search_path = public, app, pg_temp as $$
declare b uuid := app.guard('inventory.approve'); v_prev jsonb; a stock_adjustments; n stock_adjustments; i record; bal inventory_balances; v_reason text := app.need(p,'reason','A reason'); v_qty numeric; v_total numeric; v_lot uuid; v_today date := app.today(b); v_in numeric; v_diff numeric;
begin
  v_prev := app.idem(b, p_key, 'opening_correct'); if v_prev is not null then return v_prev; end if;
  if not app.has_perm('costs.view') then raise exception 'You do not have permission to set stock costs.' using errcode = '42501'; end if;
  select * into a from stock_adjustments where id = app.uid(p,'id') and business_id = b for update;
  if not found or a.kind <> 'opening' or a.status <> 'approved' then raise exception 'That opening stock entry was not found.'; end if;
  if a.corrected_at is not null then raise exception 'This entry has already been corrected. Correct the newer one.'; end if;
  select it.name, it.item_type, u.code as unit into i from items it join units u on u.id = it.unit_id where it.id = a.item_id;
  v_qty := app.convert_qty(a.item_id, app.uid(p,'unit_id'), app.num(p,'quantity')); if coalesce(v_qty,0) <= 0 then raise exception 'Enter the quantity.'; end if;
  if coalesce(app.num(p,'unit_cost'),-1) < 0 then raise exception 'Enter the price you paid for one.'; end if;
  v_total := round(app.num(p,'unit_cost') * app.num(p,'quantity'), 2);
  if v_qty = a.quantity and v_total = a.value then raise exception 'These are the same figures as before.'; end if;
  perform app.check_date(b, v_today); perform app.lock_item(a.item_id);
  select lot_id into v_lot from inventory_movements where source_type = 'stock_adjustment' and source_id = a.id and quantity > 0 order by id desc limit 1;
  select * into bal from inventory_balances where item_id = a.item_id and warehouse_id = a.warehouse_id and lot_id is not distinct from v_lot for update;
  select sum(quantity) into v_in from inventory_movements where item_id = a.item_id and warehouse_id = a.warehouse_id and lot_id is not distinct from v_lot and movement_type in ('opening','purchase_receipt','receipt_reversal');
  -- once some has been used, its old cost is already in other records
  if bal.id is null or bal.quantity <> v_in or bal.value < a.value then raise exception 'Some of this stock has already been used, moved or sold, so its opening entry cannot be changed. If it was only given out to workers, open that batch and use Put back first. Otherwise count the stock.'; end if;
  if i.item_type = 'finished_good' and (select sum(quantity) from inventory_balances where item_id = a.item_id) - a.quantity + v_qty < app.reserved(a.item_id) then raise exception 'Customers have ordered more than that. Cancel the orders first.'; end if;

  insert into stock_adjustments(business_id, adjustment_no, item_id, warehouse_id, lot_id, kind, quantity, unit_cost, total_value, value, expiry_date, adjustment_date, reason, status, requested_by, decided_by, decided_at, corrects_id)
    values (b, app.next_no(b,'adjustment'), a.item_id, a.warehouse_id, a.lot_id, 'opening', v_qty, round(v_total / v_qty, 4), v_total, v_total, a.expiry_date, v_today, 'Correction: ' || v_reason, 'approved', auth.uid(), auth.uid(), now(), a.id) returning * into n;
  update stock_adjustments set corrected_at = now() where id = a.id;
  update inventory_balances set quantity = quantity - a.quantity + v_qty, value = value - a.value + v_total, updated_at = now() where id = bal.id;
  insert into inventory_movements(business_id, item_id, warehouse_id, lot_id, movement_type, quantity, value, balance_after, movement_date, source_type, source_id, reason, created_by) values
    (b, a.item_id, a.warehouse_id, v_lot, 'opening', -a.quantity, -a.value, bal.quantity - a.quantity, v_today, 'stock_adjustment', n.id, 'Wrong entry ' || a.adjustment_no || ' taken out', auth.uid()),
    (b, a.item_id, a.warehouse_id, v_lot, 'opening', v_qty, v_total, bal.quantity - a.quantity + v_qty, v_today, 'stock_adjustment', n.id, n.reason, auth.uid());
  if v_lot is not null then update inventory_lots set quantity_produced = quantity_produced - a.quantity + v_qty, unit_cost = round(v_total / v_qty, 4) where id = v_lot; end if;
  v_diff := v_total - a.value;
  if v_diff <> 0 then perform app.post(b, v_today, 'opening_stock', n.adjustment_no || ': opening stock of ' || i.name || ' corrected', 'stock_adjustment', n.id, jsonb_build_array(jsonb_build_object('a',app.inv_acc(i.item_type),'d',v_diff), jsonb_build_object('a','3000','c',v_diff)), 'adj:' || n.id); end if;
  perform app.low_stock_check(b, a.item_id);
  perform app.audit(b,'update','stock_adjustments',n.id,'Opening stock of ' || i.name || ' corrected from ' || app.qty(a.quantity) || ' to ' || app.qty(v_qty) || ' ' || i.unit || ': ' || v_reason);
  return app.done(p_key, jsonb_build_object('id', n.id, 'number', n.adjustment_no));
end $$;

create or replace view public.v_adjustments with (security_barrier) as
  select a.id, a.adjustment_no, a.item_id, i.name as item, i.item_type, u.code as unit, w.name as warehouse, l.lot_number, a.kind, a.quantity, a.adjustment_date, a.reason, a.status, a.decision_note, a.requested_by, rp.full_name as requested_by_name, dp.full_name as decided_by_name, a.created_at,
    case when (select app.has_perm('costs.view')) then a.value end as value, a.corrects_id, a.corrected_at
  from public.stock_adjustments a join public.items i on i.id = a.item_id join public.units u on u.id = i.unit_id join public.warehouses w on w.id = a.warehouse_id left join public.inventory_lots l on l.id = a.lot_id left join public.profiles rp on rp.id = a.requested_by left join public.profiles dp on dp.id = a.decided_by
  where a.business_id = (select app.biz()) and (select app.any_perm('inventory.view','inventory.adjust','inventory.approve'));

revoke all on function public.opening_correct(jsonb, uuid) from public, anon, authenticated;
grant execute on function public.opening_correct(jsonb, uuid) to authenticated, service_role;
drop function app.patch(regprocedure, text[]);
notify pgrst, 'reload schema';

-- Tells the Supabase command-line tool that these migrations are already in place
create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);
insert into supabase_migrations.schema_migrations(version, name) values
  ('20260101000100', 'schema'),
  ('20260101000200', 'engine'),
  ('20260101000300', 'operations'),
  ('20260101000400', 'commercial'),
  ('20260101000500', 'reports'),
  ('20260101000600', 'access'),
  ('20270102000100', 'factory'),
  ('20270102000200', 'pricing'),
  ('20270102000300', 'batches'),
  ('20270102000400', 'bags')
on conflict do nothing;
commit;

select 'Oloyin Foods database is ready' as result;
