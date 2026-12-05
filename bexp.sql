-- =====================================================================
--  1) مصروفات وحوالات الإدارة لكل فرع (نقدي أو بنكي): branch_expenses
--  2) أسماء "سحبية موظف" في صفحة الفرع = موظفو الفرع في مسير الرواتب (نفس الأسماء والعدد)
--  شغّل هذا الملف مرة واحدة بعد cashexp.sql — يمكن إعادة تشغيله بأمان
-- =====================================================================
create table if not exists public.branch_expenses (
  id bigserial primary key,
  branch_id int not null references public.branches(id) on delete cascade,
  e_date date not null,
  kind text not null default 'expense' check (kind in ('expense', 'transfer')),   -- مصروف | حوالة
  method text not null default 'cash' check (method in ('cash', 'bank')),         -- نقدي | بنكي
  amount numeric(12,2) not null check (amount > 0),
  descr text not null,                                                            -- أين صُرفت
  note text,
  created_at timestamptz not null default now()
);
create index if not exists branch_expenses_idx on public.branch_expenses (branch_id, e_date);
alter table public.branch_expenses enable row level security;
drop policy if exists admin_all on public.branch_expenses;
create policy admin_all on public.branch_expenses for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.branch_expenses to authenticated;
grant usage, select on sequence public.branch_expenses_id_seq to authenticated;

-- موظفو الفرع من مسير الرواتب (الشهر الحالي، أو آخر شهر قبله) بدل الأسماء الثابتة
create or replace function public.pay_staff(p_branch int) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_agg(l.name order by l.sort_order, l.id) from payroll_lines l
   where l.branch_id = p_branch and btrim(coalesce(l.name, '')) <> ''
     and l.month = (select max(month) from payroll_lines where branch_id = p_branch and month <= to_char((now() at time zone 'Asia/Riyadh')::date, 'YYYY-MM'))
$$;
revoke execute on function public.pay_staff(int) from public, anon, authenticated;

create or replace function public.branch_exp_cfg(p_token uuid) returns json
language sql stable security definer set search_path = public as $$
  select case when b.exp_cfg is null then null
              else (b.exp_cfg || jsonb_build_object('staff', coalesce(pay_staff(b.id), b.exp_cfg -> 'staff', '[]'::jsonb)))::json end
    from branches b where b.token = p_token and b.active
$$;
grant execute on function public.branch_exp_cfg(uuid) to anon, authenticated;

notify pgrst, 'reload schema';
