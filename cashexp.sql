-- =====================================================================
--  المصروفات النقدية بالأنواع (مورا البلد، مورا سحر آل عاصم، بلانيت بيكري)
--  sales.expenses = [{a, t, k}]  k: p مشتريات (t = الوصف) | w سحبية موظف (t = اسم الموظف)
--                                    r حساب مندوب (t = اسم الشركة) | b دفعة للبازل | j جمعية
--  - branches.exp_cfg: إعداد كل فرع {staff:[أسماء الموظفين], rep, bazel, jam: المبلغ الافتراضي أو null}
--  - دفعة للبازل ← تحصيل نقدي في البازل الذهبي على حساب الفرع (credit_moves.src_sale_id) تلقائياً
--  - سحبية الموظف ← تظهر في مسير رواتب نفس الشهر كسحب من الفرع (pay_data ترجع shop_w)
--  شغّل هذا الملف مرة واحدة — يمكن إعادة تشغيله بأمان
-- =====================================================================
alter table public.branches add column if not exists exp_cfg jsonb;
alter table public.credit_moves add column if not exists src_sale_id bigint references public.sales(id) on delete cascade;
create index if not exists credit_moves_src_sale_idx on public.credit_moves (src_sale_id);

-- الإعداد الأول بالأسماء (فقط إذا لم يُضبط من قبل)
update public.branches set exp_cfg = '{"staff":["رواد","وجدي"],"rep":true,"bazel":true,"jam":200}'::jsonb
  where exp_cfg is null and name like '%بلانيت%';
update public.branches set exp_cfg = '{"staff":["معاذ","أحمد"],"rep":true,"bazel":true,"jam":200}'::jsonb
  where exp_cfg is null and name like '%مورا%' and name like '%البلد%';
update public.branches set exp_cfg = '{"staff":["مروان"],"rep":true,"bazel":true,"jam":null}'::jsonb
  where exp_cfg is null and name like '%مورا%' and name like '%سحر%';

-- تنظيف المصروفات مع الاحتفاظ بالنوع
create or replace function public.exp_clean(p jsonb) returns jsonb
language plpgsql immutable as $$
declare e jsonb; r jsonb := '[]'::jsonb; v numeric; t text; k text; n int := 0;
begin
  if p is null or jsonb_typeof(p) <> 'array' then return null; end if;
  for e in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(e) <> 'object' then continue; end if;
    begin v := round(nullif(btrim(coalesce(e ->> 'a', '')), '')::numeric, 2); exception when others then raise exception 'مبلغ مصروف غير صحيح'; end;
    t := btrim(coalesce(e ->> 't', '')); k := coalesce(nullif(btrim(coalesce(e ->> 'k', '')), ''), 'p');
    if k not in ('p', 'w', 'r', 'b', 'j') then k := 'p'; end if;
    if v is null or v = 0 then continue; end if;
    if v < 0 then raise exception 'مبلغ المصروف لا يكون بالسالب'; end if;
    if k = 'b' then t := 'دفعة للبازل'; elsif k = 'j' then t := 'جمعية'; end if;
    if t = '' then
      if k = 'w' then raise exception 'اختر الموظف لسحبية (%)', v;
      elsif k = 'r' then raise exception 'اكتب اسم الشركة لحساب المندوب (%)', v;
      else raise exception 'اكتب وصف المصروف (%)', v; end if;
    end if;
    n := n + 1; if n > 40 then raise exception 'الحد الأقصى 40 مصروفاً في اليوم'; end if;
    r := r || jsonb_build_array(case when k = 'p' then jsonb_build_object('a', v, 't', left(t, 120)) else jsonb_build_object('a', v, 't', left(t, 120), 'k', k) end);
  end loop;
  return case when jsonb_array_length(r) = 0 then null else r end;
end $$;

-- دفعة للبازل ← تحصيل نقدي في البازل الذهبي من الفرع (يتحدث مع أي تعديل أو حذف لليوم)
create or replace function public.sales_bz_pay_sync() returns trigger
language plpgsql security definer set search_path = public as $$
declare v numeric; a branch_accounts; bz int; nm text;
begin
  if tg_op in ('UPDATE', 'DELETE') then delete from credit_moves where src_sale_id = old.id; end if;
  if tg_op = 'DELETE' then return old; end if;
  select coalesce(sum(nullif(e ->> 'a', '')::numeric), 0) into v
    from jsonb_array_elements(case when jsonb_typeof(new.expenses) = 'array' then new.expenses else '[]'::jsonb end) e where e ->> 'k' = 'b';
  if v > 0 then
    select ba.* into a from branch_accounts ba join branches x on x.id = ba.branch_id
     where ba.linked_branch_id = new.branch_id and x.name like '%البازل%' and x.active order by ba.active desc, ba.id limit 1;
    if a.id is not null then
      select name into nm from branches where id = new.branch_id;
      insert into credit_moves (branch_id, move_date, kind, amount, col_cash, col_bank, col_card, split, note, entered_by, src_sale_id)
      values (a.branch_id, new.sale_date, 'collect', round(v, 2), round(v, 2), 0, 0, jsonb_build_object(a.id::text, round(v, 2)),
              'دفعة نقدية من ' || nm || ' (من مصروفاته)', 'branch', new.id);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists sales_bz_pay_sync on public.sales;
create trigger sales_bz_pay_sync after insert or update of expenses, sale_date or delete on public.sales for each row execute function public.sales_bz_pay_sync();

-- إعداد المصروفات لصفحة الفرع
create or replace function public.branch_exp_cfg(p_token uuid) returns json
language sql stable security definer set search_path = public as $$
  select exp_cfg::json from branches where token = p_token and active
$$;
grant execute on function public.branch_exp_cfg(uuid) to anon, authenticated;

-- مسير الرواتب: سحبيات الموظفين من مصروفات الفروع لنفس الشهر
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
         group by s.branch_id, btrim(e ->> 't')) z), '[]'::json));
end $$;
grant execute on function public.pay_data(uuid, text) to anon, authenticated;

notify pgrst, 'reload schema';
