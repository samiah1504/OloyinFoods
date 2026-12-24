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
