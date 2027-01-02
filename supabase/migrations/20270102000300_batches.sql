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
