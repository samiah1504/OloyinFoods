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
