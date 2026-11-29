-- =====================================================================
--  مسير الرواتب الإلكتروني (شهري) + رابط خاص للمحاسب (index.html?pay=TOKEN)
--  - كل شهر نسخة: الموظف، الفرع، الراتب الإجمالي، حوالة بنكية ثابتة، سحب، خصم، ملاحظة
--    المتبقي = الراتب − الحوالة − السحب − الخصم (يُحسب في الواجهة)
--  - أول شهر يُنشأ من رواتب الموظفين في الالتزامات، وكل شهر جديد يُنسخ من الشهر السابق (الراتب والحوالة الثابتة)
--  - المحاسب: يعبّئ ويدقق ويضيف موظفين ويعتمد. أي تعديل بعد الاعتماد يرجع المسير "بانتظار إعادة الاعتماد"
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================

create table if not exists public.payroll (
  month text primary key check (month ~ '^\d{4}-\d{2}$'),
  status text not null default 'draft' check (status in ('draft', 'approved')),
  approved_by text,
  approved_at timestamptz,
  updated_at timestamptz not null default now(),
  note text
);
create table if not exists public.payroll_lines (
  id bigserial primary key,
  month text not null references public.payroll(month) on delete cascade,
  branch_id int references public.branches(id) on delete set null,
  name text not null,
  salary numeric(12,2) not null default 0 check (salary >= 0),
  transfer numeric(12,2) not null default 0 check (transfer >= 0),
  advance numeric(12,2) not null default 0 check (advance >= 0),
  deduction numeric(12,2) not null default 0 check (deduction >= 0),
  note text,
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists payroll_lines_month_idx on public.payroll_lines (month, branch_id, sort_order);
create table if not exists public.payroll_links (
  id serial primary key,
  token uuid not null unique default gen_random_uuid(),
  label text not null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.payroll enable row level security;
alter table public.payroll_lines enable row level security;
alter table public.payroll_links enable row level security;
drop policy if exists admin_all on public.payroll;        create policy admin_all on public.payroll for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.payroll_lines;  create policy admin_all on public.payroll_lines for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.payroll_links;  create policy admin_all on public.payroll_links for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- من يحق له: الإدارة (p_token فارغ) أو صاحب رابط مفعّل. يُرجع اسم صاحب الرابط
create or replace function public.pay_who(p_token uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare v text;
begin
  if p_token is null then
    if public.is_admin() then return 'الإدارة'; end if;
    raise exception 'غير مصرح';
  end if;
  select label into v from payroll_links where token = p_token and active;
  if v is null then raise exception 'الرابط غير صحيح أو تم إيقافه'; end if;
  return v;
end $$;

-- إنشاء مسير الشهر إن لم يكن موجوداً
create or replace function public.pay_ensure(p_month text) returns void
language plpgsql security definer set search_path = public as $$
declare v_prev text; v_cur text := to_char((now() at time zone 'Asia/Riyadh')::date, 'YYYY-MM');
begin
  if p_month is null or p_month !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'شهر غير صحيح'; end if;
  if exists (select 1 from payroll where month = p_month) then return; end if;
  if p_month > to_char(((now() at time zone 'Asia/Riyadh')::date + interval '1 month'), 'YYYY-MM') then raise exception 'لا يمكن فتح مسير لشهر بعيد في المستقبل'; end if;
  insert into payroll (month) values (p_month) on conflict do nothing;
  select max(month) into v_prev from payroll where month < p_month and exists (select 1 from payroll_lines l where l.month = payroll.month);
  if v_prev is not null then
    insert into payroll_lines (month, branch_id, name, salary, transfer, sort_order)
    select p_month, branch_id, name, salary, transfer, sort_order from payroll_lines where month = v_prev order by id;
  else
    insert into payroll_lines (month, branch_id, name, salary, transfer, sort_order)
    select p_month, c.branch_id, btrim(c.name), c.amount, 0, row_number() over (partition by c.branch_id order by c.id)
    from commitments c join commit_cats k on k.id = c.cat_id join branches b on b.id = c.branch_id
    where b.active and (k.name like '%رواتب%' or k.name like '%راتب%') and coalesce(btrim(c.name), '') <> '' and c.amount > 0
    order by c.branch_id, c.id;
  end if;
end $$;

create or replace function public.pay_data(p_token uuid, p_month text) returns json
language plpgsql security definer set search_path = public as $$
declare v_who text := pay_who(p_token); p payroll;
begin
  perform pay_ensure(p_month);
  select * into p from payroll where month = p_month;
  return json_build_object('who', v_who, 'month', p.month, 'status', p.status, 'approved_by', p.approved_by, 'approved_at', p.approved_at, 'updated_at', p.updated_at,
    'today', (now() at time zone 'Asia/Riyadh')::date,
    'months', (select json_agg(month order by month desc) from payroll),
    'branches', coalesce((select json_agg(json_build_object('id', b.id, 'name', b.name, 'logo', b.logo) order by b.sort_order, b.id) from branches b where b.active), '[]'::json),
    'lines', coalesce((select json_agg(json_build_object('id', l.id, 'branch_id', l.branch_id, 'name', l.name, 'salary', l.salary, 'transfer', l.transfer,
        'advance', l.advance, 'deduction', l.deduction, 'note', l.note, 'sort_order', l.sort_order) order by l.sort_order, l.id) from payroll_lines l where l.month = p_month), '[]'::json));
end $$;

-- أي تعديل بعد الاعتماد يرجع المسير بانتظار إعادة الاعتماد
create or replace function public.pay_touch(p_month text) returns void
language sql security definer set search_path = public as $$
  update payroll set updated_at = now(), status = 'draft', approved_by = null, approved_at = null where month = p_month;
$$;

create or replace function public.pay_line_set(p_token uuid, p_id bigint, p_field text, p_value text) returns void
language plpgsql security definer set search_path = public as $$
declare v_who text := pay_who(p_token); l payroll_lines; v numeric;
begin
  select * into l from payroll_lines where id = p_id; if not found then raise exception 'السطر غير موجود'; end if;
  if p_field in ('salary', 'transfer', 'advance', 'deduction') then
    v := round(coalesce(nullif(btrim(p_value), '')::numeric, 0), 2);
    if v < 0 or v > 10000000 then raise exception 'مبلغ غير صحيح'; end if;
    execute format('update payroll_lines set %I = $1 where id = $2', p_field) using v, p_id;
  elsif p_field = 'name' then
    if coalesce(btrim(p_value), '') = '' then raise exception 'اسم الموظف مطلوب'; end if;
    update payroll_lines set name = left(btrim(p_value), 80) where id = p_id;
  elsif p_field = 'note' then
    update payroll_lines set note = nullif(left(btrim(coalesce(p_value, '')), 200), '') where id = p_id;
  elsif p_field = 'branch_id' then
    update payroll_lines set branch_id = nullif(p_value, '')::int where id = p_id;
  else raise exception 'حقل غير معروف'; end if;
  perform pay_touch(l.month);
end $$;

create or replace function public.pay_line_add(p_token uuid, p_month text, p_branch int, p_name text, p_salary numeric, p_transfer numeric) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_who text := pay_who(p_token); v_id bigint;
begin
  perform pay_ensure(p_month);
  if coalesce(btrim(p_name), '') = '' then raise exception 'اكتب اسم الموظف'; end if;
  if coalesce(p_salary, 0) < 0 or coalesce(p_transfer, 0) < 0 then raise exception 'مبلغ غير صحيح'; end if;
  insert into payroll_lines (month, branch_id, name, salary, transfer, sort_order)
  values (p_month, p_branch, left(btrim(p_name), 80), round(coalesce(p_salary, 0), 2), round(coalesce(p_transfer, 0), 2),
    coalesce((select max(sort_order) from payroll_lines where month = p_month and branch_id is not distinct from p_branch), 0) + 1)
  returning id into v_id;
  perform pay_touch(p_month);
  return v_id;
end $$;

create or replace function public.pay_line_del(p_token uuid, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v_who text := pay_who(p_token); v_m text;
begin
  delete from payroll_lines where id = p_id returning month into v_m;
  if v_m is not null then perform pay_touch(v_m); end if;
end $$;

create or replace function public.pay_approve(p_token uuid, p_month text, p_by text) returns void
language plpgsql security definer set search_path = public as $$
declare v_who text := pay_who(p_token);
begin
  update payroll set status = 'approved', approved_by = left(coalesce(nullif(btrim(p_by), ''), v_who), 80), approved_at = now() where month = p_month;
  if not found then raise exception 'المسير غير موجود'; end if;
end $$;

revoke execute on function public.pay_ensure(text) from public, anon, authenticated;
revoke execute on function public.pay_touch(text) from public, anon, authenticated;
revoke execute on function public.pay_who(uuid) from public, anon, authenticated;
grant execute on function public.pay_data(uuid, text) to anon, authenticated;
grant execute on function public.pay_line_set(uuid, bigint, text, text) to anon, authenticated;
grant execute on function public.pay_line_add(uuid, text, int, text, numeric, numeric) to anon, authenticated;
grant execute on function public.pay_line_del(uuid, bigint) to anon, authenticated;
grant execute on function public.pay_approve(uuid, text, text) to anon, authenticated;

notify pgrst, 'reload schema';
