-- =====================================================================
--  العقار: حسابات العقار الشهرية (مستقلة تماماً عن الفروع) — للإدارة + رابط إدخال للموظف (?re=TOKEN)
--  - re_items: الإيرادات (ايداعات فيصل البنكية / حوالات أخرى / استلام نقدي) والمصروفات
--              (ايجار عقار الشقق / ايجار عقار المحلات / فواتير الكهرباء بالعدادات / المياه / مصاريف أخرى)
--  - re_accounts + re_moves: الديون على العقار والمطالبات لصالحه (رصيد مستمر للشهور القادمة: زيادة / سداد جزئي أو كلي)
--  - re_links: روابط الموظف
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================
create table if not exists public.re_links (
  id serial primary key, token uuid not null unique default gen_random_uuid(), label text not null,
  active boolean not null default true, created_at timestamptz not null default now());
create table if not exists public.re_months (month text primary key check (month ~ '^\d{4}-\d{2}$'), created_at timestamptz not null default now());
create table if not exists public.re_items (
  id bigserial primary key,
  month text not null check (month ~ '^\d{4}-\d{2}$'),
  kind text not null check (kind in ('inc', 'exp')),
  cat text not null check (cat in ('faisal', 'transfer', 'cash', 'rent_apt', 'rent_shop', 'elec', 'water', 'other')),
  label text not null default '',
  amount numeric(12,2) not null default 0 check (amount >= 0),
  note text, sort_order int not null default 0,
  by_label text, created_at timestamptz not null default now(), updated_at timestamptz not null default now());
create index if not exists re_items_month_idx on public.re_items (month, kind, cat, sort_order, id);
create table if not exists public.re_accounts (
  id bigserial primary key,
  kind text not null check (kind in ('debt', 'claim')),
  name text not null, descr text,
  start_month text not null check (start_month ~ '^\d{4}-\d{2}$'),
  created_at timestamptz not null default now());
create table if not exists public.re_moves (
  id bigserial primary key,
  account_id bigint not null references public.re_accounts(id) on delete cascade,
  month text not null check (month ~ '^\d{4}-\d{2}$'),
  m_date date not null default ((now() at time zone 'Asia/Riyadh')::date),
  kind text not null check (kind in ('add', 'pay')),
  amount numeric(12,2) not null check (amount > 0),
  note text, by_label text, created_at timestamptz not null default now());
create index if not exists re_moves_acc_idx on public.re_moves (account_id, month);
alter table public.re_links enable row level security;
alter table public.re_months enable row level security;
alter table public.re_items enable row level security;
alter table public.re_accounts enable row level security;
alter table public.re_moves enable row level security;
drop policy if exists admin_all on public.re_links;    create policy admin_all on public.re_links for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.re_months;   create policy admin_all on public.re_months for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.re_items;    create policy admin_all on public.re_items for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.re_accounts; create policy admin_all on public.re_accounts for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.re_moves;    create policy admin_all on public.re_moves for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.re_links to authenticated;
grant usage, select on sequence public.re_links_id_seq to authenticated;

-- من يحق له: الإدارة (p_token فارغ) أو صاحب رابط مفعّل
create or replace function public.re_who(p_token uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare v text;
begin
  if p_token is null then if public.is_admin() then return 'الإدارة'; end if; raise exception 'غير مصرح'; end if;
  select label into v from re_links where token = p_token and active;
  if v is null then raise exception 'الرابط غير صحيح أو تم إيقافه'; end if;
  return v;
end $$;

-- تجهيز الشهر: الإيجارات الثابتة + 10 عدادات كهرباء (أرقامها من الشهر السابق) + المياه
create or replace function public.re_ensure(p_month text) returns void
language plpgsql security definer set search_path = public as $$
declare v_prev text; v_cur text := to_char((now() at time zone 'Asia/Riyadh')::date, 'YYYY-MM'); i int;
begin
  if p_month !~ '^\d{4}-\d{2}$' then raise exception 'شهر غير صحيح'; end if;
  if p_month > to_char((to_date(v_cur || '-01', 'YYYY-MM-DD') + interval '1 month'), 'YYYY-MM') then raise exception 'لا يمكن فتح شهر بعد الشهر القادم'; end if;
  if exists (select 1 from re_months where month = p_month) then return; end if;
  insert into re_months (month) values (p_month) on conflict do nothing;
  select max(month) into v_prev from re_months where month < p_month;
  -- الإيجارات (نفس مبلغ الشهر السابق إن وجد، وإلا الافتراضي)
  insert into re_items (month, kind, cat, label, amount, sort_order)
  values (p_month, 'exp', 'rent_apt', 'ايجار عقار الشقق', coalesce((select amount from re_items where month = v_prev and cat = 'rent_apt' order by id limit 1), 6667), 1),
         (p_month, 'exp', 'rent_shop', 'ايجار عقار المحلات', coalesce((select amount from re_items where month = v_prev and cat = 'rent_shop' order by id limit 1), 9167), 2),
         (p_month, 'exp', 'water', 'مصاريف المياه', 0, 30);
  -- عدادات الكهرباء: أرقامها من الشهر السابق، أو 10 خانات فارغة
  if v_prev is not null and exists (select 1 from re_items where month = v_prev and cat = 'elec') then
    insert into re_items (month, kind, cat, label, amount, sort_order)
    select p_month, 'exp', 'elec', label, 0, sort_order from re_items where month = v_prev and cat = 'elec' order by sort_order, id;
  else
    for i in 1..10 loop insert into re_items (month, kind, cat, label, amount, sort_order) values (p_month, 'exp', 'elec', '', 0, 10 + i); end loop;
  end if;
end $$;

create or replace function public.re_data(p_token uuid, p_month text) returns json
language plpgsql security definer set search_path = public as $$
declare v_who text := re_who(p_token);
begin
  perform re_ensure(p_month);
  return json_build_object('who', v_who, 'month', p_month, 'today', (now() at time zone 'Asia/Riyadh')::date,
    'months', (select json_agg(month order by month desc) from re_months),
    'items', coalesce((select json_agg(json_build_object('id', i.id, 'kind', i.kind, 'cat', i.cat, 'label', i.label, 'amount', i.amount, 'note', i.note, 'sort_order', i.sort_order)
        order by i.sort_order, i.id) from re_items i where i.month = p_month), '[]'::json),
    'accounts', coalesce((select json_agg(json_build_object('id', a.id, 'kind', a.kind, 'name', a.name, 'descr', a.descr, 'start_month', a.start_month,
        'prev', coalesce((select sum(case when m.kind = 'add' then m.amount else -m.amount end) from re_moves m where m.account_id = a.id and m.month < p_month), 0),
        'add_m', coalesce((select sum(m.amount) from re_moves m where m.account_id = a.id and m.month = p_month and m.kind = 'add'), 0),
        'pay_m', coalesce((select sum(m.amount) from re_moves m where m.account_id = a.id and m.month = p_month and m.kind = 'pay'), 0),
        'moves', coalesce((select json_agg(json_build_object('id', m.id, 'kind', m.kind, 'amount', m.amount, 'm_date', m.m_date, 'note', m.note, 'by', m.by_label) order by m.m_date, m.id)
            from re_moves m where m.account_id = a.id and m.month = p_month), '[]'::json))
        order by a.kind, a.id)
      from re_accounts a where a.start_month <= p_month), '[]'::json));
end $$;

-- إضافة/تعديل بند (p_id فارغ = جديد). مبلغ صفر مع وصف فارغ لبنود الإيرادات/الأخرى = حذف
create or replace function public.re_item_save(p_token uuid, p_id bigint, p_month text, p_kind text, p_cat text, p_label text, p_amount numeric, p_note text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_who text := re_who(p_token); v_id bigint;
begin
  perform re_ensure(p_month);
  if p_amount is null or p_amount < 0 or p_amount > 100000000 then raise exception 'المبلغ غير صحيح'; end if;
  if p_id is null then
    if p_kind not in ('inc', 'exp') or p_cat not in ('faisal', 'transfer', 'cash', 'elec', 'other') then raise exception 'بند غير صحيح'; end if;
    insert into re_items (month, kind, cat, label, amount, note, sort_order, by_label)
    values (p_month, p_kind, p_cat, left(btrim(coalesce(p_label, '')), 160), round(p_amount, 2), nullif(btrim(coalesce(p_note, '')), ''),
            coalesce((select max(sort_order) from re_items where month = p_month and cat = p_cat), case p_cat when 'elec' then 10 when 'other' then 40 else 0 end) + 1, v_who)
    returning id into v_id;
  else
    update re_items set label = left(btrim(coalesce(p_label, label)), 160), amount = round(p_amount, 2), note = nullif(btrim(coalesce(p_note, '')), ''),
      by_label = v_who, updated_at = now() where id = p_id and month = p_month returning id into v_id;
    if v_id is null then raise exception 'البند غير موجود'; end if;
  end if;
  return v_id;
end $$;

create or replace function public.re_item_del(p_token uuid, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform re_who(p_token);
  if exists (select 1 from re_items where id = p_id and cat in ('rent_apt', 'rent_shop', 'water')) then raise exception 'هذا بند ثابت: اجعل قيمته صفراً بدلاً من حذفه'; end if;
  delete from re_items where id = p_id;
end $$;

-- دين على العقار / مطالبة لصالحه: إنشاء بقيمة افتتاحية أو تعديل الاسم والوصف
create or replace function public.re_acc_save(p_token uuid, p_id bigint, p_kind text, p_name text, p_descr text, p_amount numeric, p_month text) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_who text := re_who(p_token); v_id bigint;
begin
  if length(btrim(coalesce(p_name, ''))) < 2 then raise exception 'اكتب الاسم'; end if;
  if p_id is null then
    if p_kind not in ('debt', 'claim') then raise exception 'نوع غير صحيح'; end if;
    if p_amount is null or p_amount <= 0 then raise exception 'اكتب القيمة'; end if;
    perform re_ensure(p_month);
    insert into re_accounts (kind, name, descr, start_month) values (p_kind, left(btrim(p_name), 100), nullif(left(btrim(coalesce(p_descr, '')), 300), ''), p_month) returning id into v_id;
    insert into re_moves (account_id, month, m_date, kind, amount, note, by_label) values (v_id, p_month, least((now() at time zone 'Asia/Riyadh')::date, (to_date(p_month || '-01', 'YYYY-MM-DD') + interval '1 month - 1 day')::date), 'add', round(p_amount, 2), 'القيمة الأساسية', v_who);
  else
    update re_accounts set name = left(btrim(p_name), 100), descr = nullif(left(btrim(coalesce(p_descr, '')), 300), '') where id = p_id returning id into v_id;
    if v_id is null then raise exception 'غير موجود'; end if;
  end if;
  return v_id;
end $$;

-- حركة: add زيادة، pay سداد/تحصيل (لا يتجاوز الرصيد)
create or replace function public.re_move_add(p_token uuid, p_acc bigint, p_month text, p_kind text, p_amount numeric, p_date date, p_note text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_who text := re_who(p_token); v_bal numeric; v_id bigint;
begin
  if p_kind not in ('add', 'pay') then raise exception 'نوع غير صحيح'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'اكتب المبلغ'; end if;
  if not exists (select 1 from re_accounts where id = p_acc) then raise exception 'غير موجود'; end if;
  perform re_ensure(p_month);
  if p_kind = 'pay' then
    select coalesce(sum(case when kind = 'add' then amount else -amount end), 0) into v_bal from re_moves where account_id = p_acc and month <= p_month;
    if round(p_amount, 2) > round(v_bal, 2) then raise exception 'المبلغ أكبر من الرصيد المتبقي (%)', v_bal; end if;
  end if;
  insert into re_moves (account_id, month, m_date, kind, amount, note, by_label)
  values (p_acc, p_month, coalesce(p_date, (now() at time zone 'Asia/Riyadh')::date), p_kind, round(p_amount, 2), nullif(btrim(coalesce(p_note, '')), ''), v_who) returning id into v_id;
  return v_id;
end $$;

create or replace function public.re_move_del(p_token uuid, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin perform re_who(p_token); delete from re_moves where id = p_id; end $$;

create or replace function public.re_acc_del(p_token uuid, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin perform re_who(p_token); delete from re_accounts where id = p_id; end $$;

revoke execute on function public.re_who(uuid) from public, anon, authenticated;
revoke execute on function public.re_ensure(text) from public, anon, authenticated;
grant execute on function public.re_data(uuid, text) to anon, authenticated;
grant execute on function public.re_item_save(uuid, bigint, text, text, text, text, numeric, text) to anon, authenticated;
grant execute on function public.re_item_del(uuid, bigint) to anon, authenticated;
grant execute on function public.re_acc_save(uuid, bigint, text, text, text, numeric, text) to anon, authenticated;
grant execute on function public.re_move_add(uuid, bigint, text, text, numeric, date, text) to anon, authenticated;
grant execute on function public.re_move_del(uuid, bigint) to anon, authenticated;
grant execute on function public.re_acc_del(uuid, bigint) to anon, authenticated;

notify pgrst, 'reload schema';
