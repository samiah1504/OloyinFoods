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
