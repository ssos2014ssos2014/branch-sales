-- =====================================================================
--  مصنع أفق النكهات: رابط مشرف المصنع + تصدير بضاعة للمخزن (شحنات) + بيع مباشر + تحويل مخزني من روابط الموظفين
--  - inv_links: روابط موظفي المصنع (role: supervisor مشرف المصنع / sales موظف مبيعات) + رابط قروب الواتساب لكل رابط
--    (رابط الفرع القديم branch.html?t= يبقى رابط موظف المبيعات)
--  - inv_ships: شحنات المصنع المصدرة للمخزن، وحركاتها في inv_stock.ship_id
--  - inv_export: مشرف المصنع يصدّر بضاعة → تُضاف لمخزن المصنع
--  - inv_transfer: الموظف يحوّل من مخزن المصنع لفرع التوزيع (المناديب)
--  - المخزون يشمل كل الأقسام (بوكس، بالكيلو، بلوك، سطول، بوكسات الوزن)، والفاتورة تُنقص أي صنف له مخزون
--  شغّل هذا الملف مرة واحدة بعد transfer.sql — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================

create table if not exists public.inv_links (
  id serial primary key,
  branch_id int not null references public.branches(id) on delete cascade,
  token uuid not null unique default gen_random_uuid(),
  label text not null,
  role text not null default 'supervisor' check (role in ('supervisor', 'sales')),
  wa_link text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.inv_ships (
  id bigserial primary key,
  branch_id int not null references public.branches(id) on delete cascade,
  ship_date date not null,
  note text,
  by_label text,
  link_id int references public.inv_links(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.inv_stock add column if not exists ship_id bigint references public.inv_ships(id) on delete cascade;
create index if not exists inv_stock_ship_idx on public.inv_stock (ship_id);
alter table public.invoices add column if not exists by_label text;
alter table public.invoices add column if not exists link_id int;
do $$ begin
  alter table public.invoices drop constraint if exists invoices_entered_by_check;
  alter table public.invoices add constraint invoices_entered_by_check check (entered_by in ('branch', 'admin', 'supervisor'));
end $$;
alter table public.inv_links enable row level security;
alter table public.inv_ships enable row level security;
drop policy if exists admin_all on public.inv_links; create policy admin_all on public.inv_links for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.inv_ships; create policy admin_all on public.inv_ships for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- التحقق من الرابط: رابط الفرع (موظف المبيعات) أو رابط من inv_links
create or replace function public.inv_auth(p_token uuid, out b public.branches, out role text, out label text, out link_id int, out wa text)
language plpgsql stable security definer set search_path = public as $$
declare l inv_links;
begin
  select * into b from branches x where x.token = p_token and x.active;
  if found then role := 'sales'; label := 'موظف المبيعات'; link_id := null; wa := b.sales_wa_link;
  else
    select * into l from inv_links x where x.token = p_token and x.active;
    if not found then raise exception 'رابط غير صالح أو تم إيقافه'; end if;
    select * into b from branches x where x.id = l.branch_id and x.active;
    if not found then raise exception 'رابط غير صالح'; end if;
    role := l.role; label := l.label; link_id := l.id; wa := coalesce(nullif(l.wa_link, ''), b.sales_wa_link);
  end if;
  if not b.invoice_mode then raise exception 'نقطة الفواتير غير مفعلة لهذا الفرع'; end if;
end $$;

-- تكلفة الوحدة (البوكس الموزون + الشوكولاتة بوزنه الافتراضي)
create or replace function public.inv_unit_cost(it public.inv_items, b public.branches) returns numeric
language sql immutable as $$
  select round(it.cost + case when it.cat = 'box' and it.weighted then coalesce(it.weight_g, 0) / 1000 * coalesce(b.choc_cost, 0) else 0 end, 2);
$$;
-- سعر المحلات (أول سعر آخر) أو الأساسي
create or replace function public.inv_shop_price(it public.inv_items, b public.branches) returns numeric
language sql immutable as $$
  select round(coalesce(nullif(it.prices ->> (b.inv_tiers -> 0 ->> 'id'), '')::numeric, it.price)
    + case when it.cat = 'box' and it.weighted then coalesce(it.weight_g, 0) / 1000 * coalesce(b.choc_price, 0) else 0 end, 2);
$$;

-- تصدير بضاعة من التصنيع إلى مخزن المصنع (مشرف المصنع)
create or replace function public.inv_export(p_token uuid, p_date date, p_lines jsonb, p_note text default null) returns json
language plpgsql security definer set search_path = public as $$
declare au record; b branches; it inv_items; e jsonb; v_q numeric; v_id bigint; v_today date := (now() at time zone 'Asia/Riyadh')::date; v_n int := 0; v_qt numeric := 0; v_c numeric := 0;
begin
  select * into au from inv_auth(p_token); b := au.b;
  if au.role <> 'supervisor' then raise exception 'التصدير متاح لرابط مشرف المصنع فقط'; end if;
  if p_date is null or p_date > v_today or p_date < v_today - 30 then raise exception 'التاريخ يجب أن يكون خلال آخر 30 يوماً'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'اكتب عدد صنف واحد على الأقل'; end if;
  insert into inv_ships (branch_id, ship_date, note, by_label, link_id) values (b.id, p_date, nullif(btrim(coalesce(p_note, '')), ''), au.label, au.link_id) returning id into v_id;
  for e in select value from jsonb_array_elements(p_lines) loop
    v_q := round(nullif(e ->> 'qty', '')::numeric, 3);
    if v_q is null or v_q = 0 then continue; end if;
    select * into it from inv_items where id = (e ->> 'item_id')::bigint and branch_id = b.id and active;
    if not found then raise exception 'صنف غير متاح'; end if;
    if v_q < 0 or v_q > 100000 then raise exception 'عدد غير صحيح للصنف "%"', it.name; end if;
    if it.cat in ('box', 'block', 'bucket') and v_q <> trunc(v_q) then raise exception 'عدد الصنف "%" يجب أن يكون رقماً صحيحاً', it.name; end if;
    insert into inv_stock (branch_id, item_id, m_date, qty, kind, unit_cost, note, ship_id)
    values (b.id, it.id, p_date, v_q, 'add', inv_unit_cost(it, b), 'شحنة رقم ' || v_id, v_id);
    v_n := v_n + 1; v_qt := v_qt + v_q; v_c := v_c + v_q * inv_unit_cost(it, b);
  end loop;
  if v_n = 0 then raise exception 'اكتب عدد صنف واحد على الأقل'; end if;
  return json_build_object('id', v_id, 'items', v_n, 'qty', v_qt, 'cost', round(v_c, 2));
end $$;

-- تحويل مخزني من مخزن المصنع إلى فرع التوزيع (أي رابط موظف للمصنع)
create or replace function public.inv_transfer(p_token uuid, p_to int, p_date date, p_lines jsonb, p_note text default null) returns json
language plpgsql security definer set search_path = public as $$
declare au record; b branches; d branches; it inv_items; e jsonb; v_q numeric; v_today date := (now() at time zone 'Asia/Riyadh')::date; v_n int := 0;
begin
  select * into au from inv_auth(p_token); b := au.b;
  select * into d from branches where id = p_to and active and not invoice_mode and (name like '%مندوب%' or name like '%التوزيع%' or name like '%طارق%');
  if not found then raise exception 'اختر فرع التوزيع'; end if;
  if p_date is null or p_date > v_today or p_date < v_today - 30 then raise exception 'التاريخ يجب أن يكون خلال آخر 30 يوماً'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' then raise exception 'اكتب عدد صنف واحد على الأقل'; end if;
  for e in select value from jsonb_array_elements(p_lines) loop
    v_q := round(nullif(e ->> 'qty', '')::numeric, 3);
    if v_q is null or v_q = 0 then continue; end if;
    select * into it from inv_items where id = (e ->> 'item_id')::bigint and branch_id = b.id and active;
    if not found then raise exception 'صنف غير متاح'; end if;
    if v_q < 0 then raise exception 'عدد غير صحيح للصنف "%"', it.name; end if;
    if it.cat in ('box', 'block', 'bucket') and v_q <> trunc(v_q) then raise exception 'عدد الصنف "%" يجب أن يكون رقماً صحيحاً', it.name; end if;
    insert into inv_stock (branch_id, item_id, m_date, qty, kind, to_branch_id, unit_cost, unit_price, note)
    values (b.id, it.id, p_date, -v_q, 'transfer', d.id, inv_unit_cost(it, b), inv_shop_price(it, b), concat_ws(' · ', nullif(btrim(coalesce(p_note, '')), ''), au.label));
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'اكتب عدد صنف واحد على الأقل'; end if;
  return json_build_object('items', v_n, 'to', d.name);
end $$;

create or replace function public.inv_data(p_token uuid) returns json
language plpgsql security definer set search_path = public as $$
declare au record; b branches; v_today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  select * into au from inv_auth(p_token); b := au.b;
  return json_build_object(
    'role', au.role, 'label', au.label, 'wa', au.wa,
    'dists', coalesce((select json_agg(json_build_object('id', x.id, 'name', x.name) order by x.sort_order, x.id) from branches x
        where x.active and not x.invoice_mode and (x.name like '%مندوب%' or x.name like '%التوزيع%' or x.name like '%طارق%')), '[]'::json),
    'ships', coalesce((select json_agg(json_build_object('id', s.id, 'date', s.ship_date, 'note', s.note, 'by', s.by_label, 'at', s.created_at,
        'lines', (select json_agg(json_build_object('name', i.name, 'qty', m.qty, 'unit', i.unit) order by m.id) from inv_stock m join inv_items i on i.id = m.item_id where m.ship_id = s.id))
      order by s.id desc) from inv_ships s where s.branch_id = b.id and s.ship_date >= v_today - 30), '[]'::json),
    'branch', json_build_object('id', b.id, 'name', b.name, 'logo', b.logo, 'choc_price', b.choc_price),
    'today', v_today,
    'customers', coalesce((select json_agg(json_build_object('id', a.id, 'name', a.name, 'by_weight', a.by_weight, 'tier', a.price_tier,
        'items', coalesce((select json_agg(ci.item_id) from inv_customer_items ci join inv_items it on it.id = ci.item_id and it.active where ci.account_id = a.id), '[]'::json),
        'prices', coalesce((select json_object_agg(ci.item_id::text, ci.price) from inv_customer_items ci where ci.account_id = a.id and ci.price is not null), '{}'::json),
        'balance', coalesce((select round(x.invoiced - x.paid, 2) from inv_balances(b.id) x where x.account_id = a.id), 0))
      order by a.sort_order, a.id) from branch_accounts a where a.branch_id = b.id and a.active), '[]'::json),
    'items', coalesce((select json_agg(json_build_object('id', i.id, 'name', i.name, 'unit', i.unit, 'price', i.price,
        'weighted', i.weighted, 'weight_g', i.weight_g, 'image', i.image, 'cat', i.cat, 'grp', i.grp, 'variant', i.variant, 'prices', i.prices, 'stock', i.stock, 'track', i.track_stock) order by i.sort_order, i.id)
      from inv_items i where i.branch_id = b.id and i.active), '[]'::json),
    'invoices', coalesce((select json_agg(json_build_object('id', v.id, 'no', v.inv_no, 'date', v.inv_date, 'account_id', v.account_id,
        'total', v.total, 'subtotal', coalesce(v.subtotal, v.total), 'discount', v.discount, 'note', v.note, 'by', v.entered_by, 'by_label', v.by_label, 'at', v.created_at, 'choc_price', v.choc_price,
        'lines', (select json_agg(json_build_object('name', l.name, 'unit', l.unit, 'qty', l.qty, 'weight_g', l.weight_g, 'unit_price', l.unit_price, 'total', l.total, 'cat', l.cat, 'boxes', l.boxes) order by l.id) from invoice_lines l where l.invoice_id = v.id))
      order by v.inv_no desc) from invoices v where v.branch_id = b.id and v.inv_date >= v_today - 45), '[]'::json),
    'collections', coalesce((select json_agg(json_build_object('id', m.id, 'date', m.move_date, 'amount', m.amount, 'split', m.split, 'note', m.note, 'by', m.entered_by,
        'cash', m.col_cash, 'bank', m.col_bank, 'card', m.col_card) order by m.move_date desc, m.id desc)
      from credit_moves m where m.branch_id = b.id and m.kind = 'collect' and m.move_date >= v_today - 45), '[]'::json)
  );
end $$;


create or replace function public.inv_create(p_token uuid, p_account bigint, p_date date, p_lines jsonb, p_note text default null, p_discount numeric default 0) returns json
language plpgsql security definer set search_path = public as $$
declare b branches; acc branch_accounts; v_today date := (now() at time zone 'Asia/Riyadh')::date; e jsonb; it inv_items;
  v_qty numeric; v_w numeric; v_up numeric; v_uc numeric; v_tot numeric := 0; v_cost numeric := 0; v_no int; v_id bigint;
  v_boxrestrict boolean; v_ov numeric; v_name text; v_unit text; v_boxes int; v_cat text; v_disc numeric := round(coalesce(p_discount, 0), 2); v_net numeric; au record;
begin
  select * into au from inv_auth(p_token); b := au.b;
  perform 1 from branches where id = b.id for update;
  select * into acc from branch_accounts a where a.id = p_account and a.branch_id = b.id and a.active;
  if not found then raise exception 'اختر العميل'; end if;
  if p_date is null or p_date > v_today or p_date < v_today - 30 then raise exception 'تاريخ الفاتورة يجب أن يكون خلال آخر 30 يوماً'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'أضف صنفاً واحداً على الأقل'; end if;
  if jsonb_array_length(p_lines) > 200 then raise exception 'الحد الأعلى 200 صنف في الفاتورة'; end if;
  if v_disc < 0 then raise exception 'الخصم المدرج غير مقبول'; end if;
  -- العميل العادي: إذا خُصصت له بوكسات معينة تظهر له هي فقط
  v_boxrestrict := exists (select 1 from inv_customer_items ci join inv_items i on i.id = ci.item_id where ci.account_id = p_account and i.cat = 'box');
  select coalesce(max(inv_no), 0) + 1 into v_no from invoices where branch_id = b.id;
  insert into invoices (branch_id, account_id, inv_no, inv_date, note, entered_by, choc_price, choc_cost)
  values (b.id, p_account, v_no, p_date, nullif(btrim(coalesce(p_note, '')), ''), case when au.role = 'supervisor' then 'supervisor' else 'branch' end, b.choc_price, b.choc_cost) returning id into v_id;
  update invoices set by_label = au.label, link_id = au.link_id where id = v_id;
  for e in select value from jsonb_array_elements(p_lines) loop
    v_qty := round(nullif(e ->> 'qty', '')::numeric, 3); v_w := null; v_boxes := null;
    if nullif(e ->> 'item_id', '') is null then
      -- صنف أخرى يكتبه الموظف
      v_name := left(btrim(coalesce(e ->> 'name', '')), 80); v_unit := left(coalesce(nullif(btrim(e ->> 'unit'), ''), 'حبة'), 20);
      if v_name = '' then raise exception 'اكتب اسم الصنف في "أخرى"'; end if;
      if v_qty is null or v_qty <= 0 or v_qty > 100000 then raise exception 'كمية غير صحيحة للصنف "%"', v_name; end if;
      v_up := round(nullif(e ->> 'price', '')::numeric, 2);
      if v_up is null or v_up < 0 or v_up > 1000000 then raise exception 'اكتب سعر الصنف "%"', v_name; end if;
      v_uc := 0; v_cat := 'other';
      insert into invoice_lines (invoice_id, item_id, name, unit, qty, weight_g, unit_price, unit_cost, total, cost, cat)
      values (v_id, null, 'أخرى: ' || v_name, v_unit, v_qty, null, v_up, 0, round(v_up * v_qty, 2), 0, v_cat);
      v_tot := v_tot + round(v_up * v_qty, 2);
      continue;
    end if;
    select * into it from inv_items where id = (e ->> 'item_id')::bigint and branch_id = b.id and active for update;
    if not found then raise exception 'صنف غير متاح'; end if;
    if it.cat = 'wbox' then
      if not acc.by_weight then raise exception 'البوكسات بالوزن غير مفعلة لهذا العميل'; end if;
    elsif acc.by_weight then
      if not exists (select 1 from inv_customer_items where account_id = p_account and item_id = it.id) then raise exception 'الصنف "%" غير مخصص لهذا العميل', it.name; end if;
    elsif it.cat = 'box' and v_boxrestrict then
      if not exists (select 1 from inv_customer_items where account_id = p_account and item_id = it.id) then raise exception 'الصنف "%" غير مخصص لهذا العميل', it.name; end if;
    end if;
    if v_qty is null or v_qty <= 0 or v_qty > 100000 then raise exception 'كمية غير صحيحة للصنف "%"', it.name; end if;
    select price into v_ov from inv_customer_items where account_id = p_account and item_id = it.id;
    v_up := coalesce(v_ov, case when acc.price_tier is not null then nullif(it.prices ->> acc.price_tier, '')::numeric end, it.price); v_uc := it.cost;
    if it.cat = 'box' and it.weighted then
      v_w := round(coalesce(nullif(e ->> 'weight_g', '')::numeric, it.weight_g), 2);
      if v_w is null or v_w < 0 or v_w > 100000 then raise exception 'وزن غير صحيح للصنف "%"', it.name; end if;
      v_up := v_up + v_w / 1000 * b.choc_price; v_uc := it.cost + v_w / 1000 * b.choc_cost;
    end if;
    -- البوكسات من المخزن: لا تتجاوز المتوفر، وتُخصم عند الإصدار
    if it.track_stock then
      if it.cat in ('box', 'block', 'bucket') and v_qty <> trunc(v_qty) then raise exception 'عدد الصنف "%" يجب أن يكون رقماً صحيحاً', it.name; end if;
      if v_qty > it.stock then raise exception 'الكمية المطلوبة من "%" (%) أكبر من المتوفر في المخزن (%)', it.name, trim_scale(v_qty), greatest(trim_scale(it.stock), 0); end if;
    end if;
    if it.cat = 'wbox' then
      v_boxes := nullif(e ->> 'boxes', '')::numeric::int;
      if v_boxes is not null and (v_boxes < 0 or v_boxes > 100000) then raise exception 'عدد البوكسات غير صحيح للصنف "%"', it.name; end if;
    end if;
    v_up := round(v_up, 2); v_uc := round(v_uc, 2);
    insert into invoice_lines (invoice_id, item_id, name, unit, qty, weight_g, unit_price, unit_cost, total, cost, cat, boxes)
    values (v_id, it.id, it.name, it.unit, v_qty, v_w, v_up, v_uc, round(v_up * v_qty, 2), round(v_uc * v_qty, 2), it.cat, v_boxes);
    if it.track_stock then
      insert into inv_stock (branch_id, item_id, m_date, qty, kind, invoice_id, unit_cost, note)
      values (b.id, it.id, p_date, -v_qty, 'invoice', v_id, v_uc, 'فاتورة رقم ' || v_no);
    end if;
    v_tot := v_tot + round(v_up * v_qty, 2); v_cost := v_cost + round(v_uc * v_qty, 2);
  end loop;
  -- الخصم: لا يقل هامش الربح بعده عن 10%
  v_net := v_tot - v_disc;
  if v_disc > 0 and (v_net <= 0 or (v_net - v_cost) < 0.10 * v_net) then raise exception 'الخصم المدرج غير مقبول'; end if;
  update invoices set subtotal = v_tot, discount = v_disc, total = v_net, cost_total = v_cost where id = v_id;
  return json_build_object('id', v_id, 'no', v_no, 'total', v_net);
end $$;


revoke execute on function public.inv_auth(uuid) from public, anon, authenticated;
grant execute on function public.inv_data(uuid) to anon, authenticated;
grant execute on function public.inv_create(uuid, bigint, date, jsonb, text, numeric) to anon, authenticated;
grant execute on function public.inv_export(uuid, date, jsonb, text) to anon, authenticated;
grant execute on function public.inv_transfer(uuid, int, date, jsonb, text) to anon, authenticated;

notify pgrst, 'reload schema';
