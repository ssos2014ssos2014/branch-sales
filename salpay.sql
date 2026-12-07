-- =====================================================================
--  سداد الرواتب من "سداد الالتزامات الشهرية" في صفحة الفرع
--  - payroll_pays: سدادات رواتب موظفي المسير (نقدي/بنكي، كلي/جزئي) تنعكس في المسير كعمود "مسدد"
--  - pay_data ترجع السدادات أيضاً (للإدارة ورابط المحاسب)
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================
create table if not exists public.payroll_pays (
  id bigserial primary key,
  line_id bigint references public.payroll_lines(id) on delete set null,
  month text not null check (month ~ '^\d{4}-\d{2}$'),
  branch_id int references public.branches(id) on delete set null,
  name text not null default '',
  p_date date not null default ((now() at time zone 'Asia/Riyadh')::date),
  method text not null default 'cash' check (method in ('cash', 'bank')),
  amount numeric(12,2) not null check (amount > 0),
  note text,
  created_at timestamptz not null default now()
);
create index if not exists payroll_pays_idx on public.payroll_pays (month, branch_id);
create index if not exists payroll_pays_line_idx on public.payroll_pays (line_id);
alter table public.payroll_pays enable row level security;
drop policy if exists admin_all on public.payroll_pays; create policy admin_all on public.payroll_pays for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.payroll_pays to authenticated;
grant usage, select on sequence public.payroll_pays_id_seq to authenticated;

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
        'advance', l.advance, 'deduction', l.deduction, 'note', l.note, 'sort_order', l.sort_order) order by l.sort_order, l.id) from payroll_lines l where l.month = p_month), '[]'::json),
    'shop_w', coalesce((select json_agg(json_build_object('branch_id', z.branch_id, 'name', z.t, 'amount', z.a, 'days', z.days) order by z.branch_id, z.t) from (
        select s.branch_id, btrim(e ->> 't') t, round(sum((e ->> 'a')::numeric), 2) a,
               json_agg(json_build_object('d', s.sale_date, 'a', (e ->> 'a')::numeric) order by s.sale_date) days
          from sales s cross join lateral jsonb_array_elements(case when jsonb_typeof(s.expenses) = 'array' then s.expenses else '[]'::jsonb end) e
         where to_char(s.sale_date, 'YYYY-MM') = p_month and e ->> 'k' = 'w'
         group by s.branch_id, btrim(e ->> 't')) z), '[]'::json),
    'pays', coalesce((select json_agg(json_build_object('id', x.id, 'line_id', x.line_id, 'p_date', x.p_date, 'method', x.method, 'amount', x.amount) order by x.p_date, x.id)
        from payroll_pays x where x.month = p_month), '[]'::json));
end $$;
grant execute on function public.pay_data(uuid, text) to anon, authenticated;

notify pgrst, 'reload schema';
