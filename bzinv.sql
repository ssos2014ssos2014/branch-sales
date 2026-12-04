-- =====================================================================
--  فواتير مبيعات البازل للمناديب + أصناف البازل + مطابقة مخزون فرع التوزيع
--  1) أصناف البازل bz_items (الاسم، سعر البيع للمندوب، سعر البيع عند التوزيع، صورة)
--  2) فواتير المناديب bz_invoices: من رابط موظف البازل في أي وقت وأكثر من مرة في اليوم
--     تُضاف لمبيعات البازل وعلى حساب المندوب، وفاتورة فرع التوزيع (صادق) تدخل مخزونه dist_stock
--  3) branch_accounts.is_rep: المناديب (صادق، بلال، طارق) — يُخفون من توزيع المبيعات اليومي
--  4) dist_recon: تقرير مطابقة مخزون فرع التوزيع لفترة (للإدارة ومدير المصنع)
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================

alter table public.branch_accounts add column if not exists is_rep boolean not null default false;

create table if not exists public.bz_items (
  id bigserial primary key,
  branch_id int not null references public.branches(id) on delete cascade,
  name text not null,
  price numeric(12,2) not null default 0 check (price >= 0),        -- سعر البيع للمندوب (سعر الفاتورة)
  dist_price numeric(12,2) not null default 0 check (dist_price >= 0), -- سعر البيع المتوقع عند فرع التوزيع
  image text,
  active boolean not null default true,
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);
create table if not exists public.bz_invoices (
  id bigserial primary key,
  branch_id int not null references public.branches(id) on delete cascade,
  inv_no int not null default 0,
  account_id bigint references public.branch_accounts(id) on delete set null,
  acc_name text,
  inv_date date not null,
  total numeric(12,2) not null default 0,
  lines jsonb not null default '[]'::jsonb,          -- [{item_id, name, qty, price, total}]
  note text,
  by_label text,
  entered_by text not null default 'branch',
  created_at timestamptz not null default now(),
  updated_at timestamptz
);
create index if not exists bz_invoices_branch_idx on public.bz_invoices (branch_id, inv_date);
alter table public.dist_stock add column if not exists bz_inv_id bigint references public.bz_invoices(id) on delete cascade;
alter table public.dist_stock add column if not exists bz_item_id bigint references public.bz_items(id) on delete set null;

alter table public.bz_items enable row level security;
alter table public.bz_invoices enable row level security;
drop policy if exists admin_all on public.bz_items;    create policy admin_all on public.bz_items for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.bz_invoices; create policy admin_all on public.bz_invoices for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.bz_items, public.bz_invoices to authenticated;
grant usage, select on sequence public.bz_items_id_seq, public.bz_invoices_id_seq to authenticated;

-- ---------- المناديب في البازل: صادق (فرع التوزيع) ثم بلال ثم طارق ----------
do $$
declare bz record; d int; t int; a bigint;
begin
  for bz in select id from public.branches where name like '%البازل%' loop
    d := null; t := null;
    select id into d from public.branches where active and not coalesce(invoice_mode, false) and id <> bz.id and name like '%صادق%' order by id limit 1;
    if d is null then select id into d from public.branches where active and not coalesce(invoice_mode, false) and id <> bz.id and name like '%التوزيع%' order by id limit 1; end if;
    select id into t from public.branches where active and not coalesce(invoice_mode, false) and id <> bz.id and name like '%طارق%' order by id limit 1;
    -- فرع التوزيع صادق النهاري
    a := null;
    select id into a from public.branch_accounts where branch_id = bz.id
      and ((d is not null and linked_branch_id = d) or name like '%صادق%' or name like '%التوزيع%') order by active desc, id limit 1;
    if a is null then
      insert into public.branch_accounts (branch_id, name, sort_order, active, linked_branch_id) values (bz.id, 'فرع التوزيع صادق النهاري', 901, true, d) returning id into a;
    end if;
    update public.branch_accounts set is_rep = true, active = true, linked_branch_id = coalesce(linked_branch_id, d) where id = a;
    -- المندوب بلال
    a := null;
    select id into a from public.branch_accounts where branch_id = bz.id and name like '%بلال%' order by active desc, id limit 1;
    if a is null then insert into public.branch_accounts (branch_id, name, sort_order, active) values (bz.id, 'المندوب بلال', 902, true) returning id into a; end if;
    update public.branch_accounts set is_rep = true, active = true where id = a;
    -- المندوب طارق
    a := null;
    select id into a from public.branch_accounts where branch_id = bz.id and name like '%طارق%' order by active desc, id limit 1;
    if a is null then insert into public.branch_accounts (branch_id, name, sort_order, active, linked_branch_id) values (bz.id, 'المندوب طارق', 903, true, t) returning id into a; end if;
    update public.branch_accounts set is_rep = true, active = true, linked_branch_id = coalesce(linked_branch_id, t) where id = a;
    -- أول مرة: أصناف البازل من أصناف فرع التوزيع (سعر الشراء = سعر البازل، سعر البيع = سعر التوزيع)
    if d is not null and not exists (select 1 from public.bz_items where branch_id = bz.id) then
      insert into public.bz_items (branch_id, name, price, dist_price, sort_order)
      select bz.id, name, cost, price, sort_order from public.dist_items where branch_id = d and active order by sort_order, id;
    end if;
  end loop;
end $$;

-- ---------- مزامنة مخزون فرع التوزيع مع الفاتورة (نفس الأسماء والكميات والأسعار) ----------
create or replace function public.bz_inv_sync(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v bz_invoices; a branch_accounts; d branches; x jsonb; di dist_items; bi bz_items; pr numeric;
begin
  delete from dist_stock where bz_inv_id = p_id;
  select * into v from bz_invoices where id = p_id; if not found then return; end if;
  select * into a from branch_accounts where id = v.account_id;
  if not found or a.linked_branch_id is null then return; end if;
  select * into d from branches where id = a.linked_branch_id;
  if not found or coalesce(d.invoice_mode, false) then return; end if;
  for x in select * from jsonb_array_elements(v.lines) loop
    pr := coalesce(nullif(x ->> 'price', '')::numeric, 0);
    bi := null; select * into bi from bz_items where id = nullif(x ->> 'item_id', '')::bigint;
    di := null; select * into di from dist_items where branch_id = d.id and btrim(name) = btrim(x ->> 'name') order by active desc, id limit 1;
    if di.id is null then
      insert into dist_items (branch_id, name, cost, price, sort_order)
      values (d.id, btrim(x ->> 'name'), pr, coalesce(nullif(bi.dist_price, 0), pr), coalesce(bi.sort_order, 0)) returning * into di;
    end if;
    insert into dist_stock (branch_id, item_id, item_name, m_date, qty, unit_cost, unit_price, src_branch_id, note, bz_inv_id, bz_item_id)
    values (d.id, di.id, btrim(x ->> 'name'), v.inv_date, (x ->> 'qty')::numeric, pr,
            coalesce(nullif(bi.dist_price, 0), nullif(di.price, 0), pr), v.branch_id, 'فاتورة البازل رقم ' || v.inv_no, p_id, bi.id);
  end loop;
end $$;

-- ---------- رابط موظف البازل ----------
create or replace function public.bz_data(p_token uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare b branches; v_today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  select * into b from branches where token = p_token and active;
  if not found then raise exception 'رابط غير صالح'; end if;
  return json_build_object(
    'today', v_today, 'wa', b.sales_wa_link,
    'reps', coalesce((select json_agg(json_build_object('id', a.id, 'name', a.name, 'logo', lb.logo, 'dist', lb.id is not null and not coalesce(lb.invoice_mode, false))
        order by (a.name like '%صادق%' or a.name like '%التوزيع%') desc, (a.name like '%بلال%') desc, a.sort_order, a.id)
      from branch_accounts a left join branches lb on lb.id = a.linked_branch_id where a.branch_id = b.id and a.is_rep and a.active), '[]'::json),
    'items', coalesce((select json_agg(json_build_object('id', i.id, 'name', i.name, 'price', i.price, 'image', i.image) order by i.sort_order, i.id)
      from bz_items i where i.branch_id = b.id and i.active), '[]'::json),
    'invoices', coalesce((select json_agg(json_build_object('id', v.id, 'no', v.inv_no, 'date', v.inv_date, 'account_id', v.account_id, 'acc_name', v.acc_name,
        'total', v.total, 'lines', v.lines, 'note', v.note, 'by', v.entered_by, 'at', v.created_at) order by v.inv_date desc, v.id desc)
      from bz_invoices v where v.branch_id = b.id and v.inv_date >= v_today - 45), '[]'::json));
end $$;

-- إصدار فاتورة من موظف البازل: الأسعار من أصناف البازل في القاعدة
create or replace function public.bz_inv_create(p_token uuid, p_account bigint, p_date date, p_lines jsonb, p_note text default null) returns json
language plpgsql security definer set search_path = public as $$
declare b branches; a branch_accounts; it bz_items; x jsonb; q numeric; v_lines jsonb := '[]'::jsonb; v_total numeric := 0;
        v_id bigint; v_no int; v_today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  select * into b from branches where token = p_token and active;
  if not found then raise exception 'رابط غير صالح'; end if;
  if p_date is null or p_date > v_today or p_date < v_today - 30 then raise exception 'التاريخ يجب أن يكون خلال آخر 30 يوماً ولا يتجاوز اليوم'; end if;
  select * into a from branch_accounts where id = p_account and branch_id = b.id and is_rep and active;
  if not found then raise exception 'اختر المندوب'; end if;
  for x in select * from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) loop
    q := nullif(x ->> 'qty', '')::numeric;
    if q is null or q <= 0 then continue; end if;
    if q > 100000 then raise exception 'كمية غير صحيحة'; end if;
    select * into it from bz_items where id = nullif(x ->> 'item_id', '')::bigint and branch_id = b.id and active;
    if not found then raise exception 'صنف غير متاح، حدّث الصفحة'; end if;
    v_lines := v_lines || jsonb_build_object('item_id', it.id, 'name', it.name, 'qty', q, 'price', it.price, 'total', round(q * it.price, 2));
    v_total := v_total + round(q * it.price, 2);
  end loop;
  if jsonb_array_length(v_lines) = 0 then raise exception 'أضف صنفاً واحداً على الأقل'; end if;
  perform pg_advisory_xact_lock(770000 + b.id);
  select coalesce(max(inv_no), 0) + 1 into v_no from bz_invoices where branch_id = b.id;
  insert into bz_invoices (branch_id, inv_no, account_id, acc_name, inv_date, total, lines, note, by_label, entered_by)
  values (b.id, v_no, a.id, a.name, p_date, v_total, v_lines, nullif(btrim(coalesce(p_note, '')), ''), 'موظف البازل', 'branch') returning id into v_id;
  perform bz_inv_sync(v_id);
  return json_build_object('id', v_id, 'no', v_no, 'total', v_total, 'lines', v_lines);
end $$;

-- إضافة/تعديل فاتورة من الإدارة (الأسعار والأسماء قابلة للتعديل)
create or replace function public.bz_inv_save(p_id bigint, p_branch int, p_account bigint, p_date date, p_lines jsonb, p_note text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare a branch_accounts; x jsonb; q numeric; pr numeric; nm text; v_lines jsonb := '[]'::jsonb; v_total numeric := 0; v_id bigint := p_id; v_no int;
begin
  if not public.is_admin() then raise exception 'غير مصرح'; end if;
  if p_date is null then raise exception 'اختر التاريخ'; end if;
  select * into a from branch_accounts where id = p_account and branch_id = p_branch;
  if not found then raise exception 'اختر المندوب'; end if;
  for x in select * from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) loop
    q := nullif(x ->> 'qty', '')::numeric; pr := coalesce(nullif(x ->> 'price', '')::numeric, 0); nm := btrim(coalesce(x ->> 'name', ''));
    if q is null or q <= 0 then continue; end if;
    if nm = '' or pr < 0 then raise exception 'تحقق من أسماء الأصناف وأسعارها'; end if;
    v_lines := v_lines || jsonb_build_object('item_id', nullif(x ->> 'item_id', '')::bigint, 'name', nm, 'qty', q, 'price', pr, 'total', round(q * pr, 2));
    v_total := v_total + round(q * pr, 2);
  end loop;
  if jsonb_array_length(v_lines) = 0 then raise exception 'أضف صنفاً واحداً على الأقل'; end if;
  if v_id is null then
    perform pg_advisory_xact_lock(770000 + p_branch);
    select coalesce(max(inv_no), 0) + 1 into v_no from bz_invoices where branch_id = p_branch;
    insert into bz_invoices (branch_id, inv_no, account_id, acc_name, inv_date, total, lines, note, by_label, entered_by)
    values (p_branch, v_no, a.id, a.name, p_date, v_total, v_lines, nullif(btrim(coalesce(p_note, '')), ''), 'الإدارة', 'admin') returning id into v_id;
  else
    update bz_invoices set account_id = a.id, acc_name = a.name, inv_date = p_date, total = v_total, lines = v_lines,
      note = nullif(btrim(coalesce(p_note, '')), ''), updated_at = now() where id = v_id and branch_id = p_branch;
    if not found then raise exception 'الفاتورة غير موجودة'; end if;
  end if;
  perform bz_inv_sync(v_id);
  return v_id;
end $$;

-- ---------- مطابقة مخزون فرع التوزيع: كل ما أُضيف خلال الفترة (تحويل من المصنع + مشتريات البازل) ----------
create or replace function public.dist_recon(p_token uuid, p_from date, p_to date, p_branch int default null) returns json
language plpgsql security definer set search_path = public as $$
declare au record; d branches; v_by text := 'الإدارة'; v_title text := '';
begin
  if p_token is null then
    if not public.is_admin() then raise exception 'غير مصرح'; end if;
  else
    select * into au from inv_auth(p_token);
    if au.role <> 'manager' then raise exception 'مطابقة المخزون لمدير المصنع فقط'; end if;
    v_by := au.label; v_title := au.title;
  end if;
  if p_from is null or p_to is null or p_from > p_to then raise exception 'حدد الفترة من تاريخ إلى تاريخ'; end if;
  if p_to - p_from > 400 then raise exception 'الفترة طويلة، اختر فترة أقل من 400 يوم'; end if;
  if p_branch is not null then select * into d from branches where id = p_branch; end if;
  if d.id is null then select * into d from branches where active and not coalesce(invoice_mode, false) and name like '%صادق%' order by id limit 1; end if;
  if d.id is null then select * into d from branches where active and not coalesce(invoice_mode, false) and name like '%التوزيع%' order by id limit 1; end if;
  if d.id is null then raise exception 'لا يوجد فرع توزيع'; end if;
  return json_build_object(
    'branch', json_build_object('id', d.id, 'name', d.name, 'logo', d.logo),
    'by', v_by, 'title', v_title, 'from', p_from, 'to', p_to,
    'dists', coalesce((select json_agg(json_build_object('id', x.id, 'name', x.name) order by (x.name like '%صادق%') desc, x.sort_order, x.id) from branches x
        where x.active and not coalesce(x.invoice_mode, false) and (x.name like '%مندوب%' or x.name like '%التوزيع%' or x.name like '%طارق%')), '[]'::json),
    'lines', coalesce((select json_agg(z order by z.src desc, z.cat, z.sort, z.name) from (
        select 'factory'::text src, i.name::text, i.image::text, coalesce(i.cat, 'box')::text cat, coalesce(i.unit, 'حبة')::text unit, i.sort_order sort,
               sum(-m.qty) qty, round(sum(-m.qty * coalesce(m.unit_cost, 0)), 2) cost, round(sum(-m.qty * coalesce(m.unit_price, 0)), 2) price
          from inv_stock m join inv_items i on i.id = m.item_id
         where m.kind = 'transfer' and m.to_branch_id = d.id and m.m_date between p_from and p_to
         group by i.id
        union all
        select 'bazel', s.item_name, max((select x.image from bz_items x where x.id = s.bz_item_id or btrim(x.name) = btrim(s.item_name) order by (x.id = s.bz_item_id) desc nulls last, x.id limit 1)),
               'bazel', 'حبة', min(coalesce((select x.sort_order from bz_items x where x.id = s.bz_item_id), 0)),
               sum(s.qty), round(sum(s.qty * s.unit_cost), 2), round(sum(s.qty * s.unit_price), 2)
          from dist_stock s
         where s.branch_id = d.id and s.m_date between p_from and p_to
         group by s.item_name) z), '[]'::json),
    'moves', coalesce((select json_agg(z order by z.d, z.src desc) from (
        select 'factory'::text src, m.m_date d, count(*) n, sum(-m.qty) qty, round(sum(-m.qty * coalesce(m.unit_cost, 0)), 2) cost, null::text ref
          from inv_stock m where m.kind = 'transfer' and m.to_branch_id = d.id and m.m_date between p_from and p_to group by m.m_date
        union all
        select 'bazel', s.m_date, count(*), sum(s.qty), round(sum(s.qty * s.unit_cost), 2), max(s.note)
          from dist_stock s where s.branch_id = d.id and s.m_date between p_from and p_to group by s.m_date, coalesce(s.bz_inv_id::text, s.note, '')) z), '[]'::json));
end $$;

revoke execute on function public.bz_inv_sync(bigint) from public, anon, authenticated;
grant execute on function public.bz_data(uuid) to anon, authenticated;
grant execute on function public.bz_inv_create(uuid, bigint, date, jsonb, text) to anon, authenticated;
grant execute on function public.bz_inv_save(bigint, int, bigint, date, jsonb, text) to authenticated;
grant execute on function public.dist_recon(uuid, date, date, int) to anon, authenticated;

notify pgrst, 'reload schema';
