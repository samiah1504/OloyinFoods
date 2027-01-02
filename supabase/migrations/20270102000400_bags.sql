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
