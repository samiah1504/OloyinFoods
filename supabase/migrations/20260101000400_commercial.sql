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
