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
