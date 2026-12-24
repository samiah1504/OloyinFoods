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
