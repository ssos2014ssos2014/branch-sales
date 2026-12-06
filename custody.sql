-- =====================================================================
--  عهدة الفرع (branches.custody، افتراضي 1500 لفروع النقدي + البنكي)
--  - يُسمح أن تزيد المصروفات النقدية عن المبيعات النقدية لليوم بحد أقصى قيمة العهدة (الصافي بالسالب)
--  - السالب يُخصم من العهدة ويُعوَّض من النقد المسلم في الأيام التالية (الحساب في الواجهة)
--  - دفعة للبازل: وصف اختياري يُحفظ مع المصروف ويظهر في تحصيل البازل
--  شغّل هذا الملف مرة واحدة بعد bexp.sql — يمكن إعادة تشغيله بأمان
-- =====================================================================
alter table public.branches add column if not exists custody numeric(12,2);
update public.branches set custody = 1500 where custody is null and coalesce(sales_pay, false) and not coalesce(credit, false);

create or replace function public.sales_exp_check() returns trigger
language plpgsql as $$
declare v_c numeric;
begin
  new.expenses := exp_clean(new.expenses);
  if new.expenses is not null then
    select coalesce(custody, 0) into v_c from branches where id = new.branch_id;
    if exp_sum(new.expenses) > coalesce(new.amt_cash, 0) + coalesce(v_c, 0) then
      raise exception 'المصروفات النقدية (%) أكبر من صافي المبيعات النقدية (%) والعهدة (%)', exp_sum(new.expenses), coalesce(new.amt_cash, 0), coalesce(v_c, 0);
    end if;
  end if;
  return new;
end $$;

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
    if k = 'b' then t := coalesce(nullif(t, ''), 'دفعة للبازل'); elsif k = 'j' then t := 'جمعية'; end if;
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

create or replace function public.sales_bz_pay_sync() returns trigger
language plpgsql security definer set search_path = public as $$
declare v numeric; a branch_accounts; bz int; nm text; ds text;
begin
  if tg_op in ('UPDATE', 'DELETE') then delete from credit_moves where src_sale_id = old.id; end if;
  if tg_op = 'DELETE' then return old; end if;
  select string_agg(nullif(e ->> 't', 'دفعة للبازل'), '، ') into ds
    from jsonb_array_elements(case when jsonb_typeof(new.expenses) = 'array' then new.expenses else '[]'::jsonb end) e where e ->> 'k' = 'b';
  select coalesce(sum(nullif(e ->> 'a', '')::numeric), 0) into v
    from jsonb_array_elements(case when jsonb_typeof(new.expenses) = 'array' then new.expenses else '[]'::jsonb end) e where e ->> 'k' = 'b';
  if v > 0 then
    select ba.* into a from branch_accounts ba join branches x on x.id = ba.branch_id
     where ba.linked_branch_id = new.branch_id and x.name like '%البازل%' and x.active order by ba.active desc, ba.id limit 1;
    if a.id is not null then
      select name into nm from branches where id = new.branch_id;
      insert into credit_moves (branch_id, move_date, kind, amount, col_cash, col_bank, col_card, split, note, entered_by, src_sale_id)
      values (a.branch_id, new.sale_date, 'collect', round(v, 2), round(v, 2), 0, 0, jsonb_build_object(a.id::text, round(v, 2)),
              'دفعة نقدية من ' || nm || ' (من مصروفاته)' || coalesce(': ' || ds, ''), 'branch', new.id);
    end if;
  end if;
  return new;
end $$;

create or replace function public.request_correction(p_token uuid, p_date date, p_new_amount numeric,
    p_note text default null, p_new_collected numeric default null,
    p_new_cash numeric default null, p_new_bank numeric default null, p_new_card numeric default null,
    p_new_split jsonb default null, p_new_col_split jsonb default null,
    p_new_amt_cash numeric default null, p_new_amt_bank numeric default null, p_new_expenses jsonb default null) returns json
language plpgsql security definer set search_path = public as $$
declare v_ac numeric; v_ab numeric; v_brk boolean := false; b branches; s sales; v_col numeric; v_split boolean := false; v_cash numeric; v_bank numeric; v_card numeric;
  v_given boolean := p_new_split is not null or p_new_col_split is not null; v_ns jsonb; v_nc jsonb; v_same_split boolean := true;
begin
  select * into b from branches where token = p_token and active;
  if not found then raise exception 'رابط الفرع غير صحيح. اطلب الرابط من الإدارة.'; end if;
  if b.sales_pay and (p_new_amt_cash is not null or p_new_amt_bank is not null) then
    v_ac := round(coalesce(p_new_amt_cash, 0), 2); v_ab := round(coalesce(p_new_amt_bank, 0), 2); v_brk := true;
    if v_ac < 0 or v_ab < 0 then raise exception 'أدخل مبالغ المبيعات النقدية والبنكية صحيحة'; end if;
    if exp_sum(exp_clean(p_new_expenses)) > v_ac + coalesce(b.custody, 0) then raise exception 'المصروفات النقدية (%) أكبر من صافي المبيعات النقدية (%) والعهدة (%)', exp_sum(exp_clean(p_new_expenses)), v_ac, coalesce(b.custody, 0); end if;
    p_new_amount := v_ac + v_ab;
  end if;
  if p_new_amount is null or p_new_amount < 0 then raise exception 'أدخل مبلغاً صحيحاً'; end if;
  select * into s from sales where branch_id = b.id and sale_date = p_date;
  if not found then raise exception 'لا توجد مبيعات مسجلة لهذا التاريخ'; end if;

  if v_given then
    v_ns := split_clean(b.id, p_new_split, round(p_new_amount, 2), 'المبيعات');
    v_same_split := coalesce(v_ns, '{}'::jsonb) = coalesce(s.sales_split, '{}'::jsonb);
  end if;
  if b.credit then
    if p_new_cash is not null or p_new_bank is not null or p_new_card is not null then
      v_split := true;
      v_cash := round(coalesce(p_new_cash, 0), 2); v_bank := round(coalesce(p_new_bank, 0), 2); v_card := round(coalesce(p_new_card, 0), 2);
      if v_cash < 0 or v_bank < 0 or v_card < 0 then raise exception 'أدخل مبالغ تحصيل صحيحة'; end if;
      v_col := v_cash + v_bank + v_card;
      if v_given then
        v_nc := split_clean(b.id, p_new_col_split, v_col, 'التحصيل');
        v_same_split := v_same_split and coalesce(v_nc, '{}'::jsonb) = coalesce(s.col_split, '{}'::jsonb);
      end if;
      if v_same_split and round(p_new_amount, 2) = s.amount and v_cash = s.col_cash and v_bank = s.col_bank and v_card = s.col_card and v_col = s.collected then
        raise exception 'المبالغ الجديدة مطابقة للمبالغ المسجلة';
      end if;
    else
      v_col := round(coalesce(p_new_collected, s.collected), 2);
      if v_col < 0 then raise exception 'أدخل مبلغ تحصيل صحيحاً'; end if;
      if v_same_split and round(p_new_amount, 2) = s.amount and v_col = s.collected then raise exception 'المبالغ الجديدة مطابقة للمبالغ المسجلة'; end if;
    end if;
  else
    v_col := null;
    if v_same_split and round(p_new_amount, 2) = s.amount and (not v_brk or (v_ac = coalesce(s.amt_cash, -1) and v_ab = coalesce(s.amt_bank, -1) and coalesce(exp_clean(p_new_expenses), '[]'::jsonb) = coalesce(s.expenses, '[]'::jsonb))) then raise exception 'المبلغ الجديد مطابق للمبلغ المسجل'; end if;
  end if;

  if exists (select 1 from correction_requests where sale_id = s.id and status = 'pending') then
    raise exception 'يوجد طلب تعديل لهذا التاريخ بانتظار الإدارة';
  end if;

  insert into correction_requests (sale_id, branch_id, sale_date, old_amount, new_amount, old_collected, new_collected, note,
                                   old_cash, old_bank, old_card, new_cash, new_bank, new_card,
                                   split_given, old_split, old_col_split, new_split, new_col_split,
                                   old_amt_cash, old_amt_bank, new_amt_cash, new_amt_bank, old_expenses, new_expenses)
  values (s.id, b.id, p_date, s.amount, round(p_new_amount, 2), case when b.credit then s.collected end, v_col, nullif(trim(p_note), ''),
          case when b.credit then s.col_cash end, case when b.credit then s.col_bank end, case when b.credit then s.col_card end,
          case when v_split then v_cash end, case when v_split then v_bank end, case when v_split then v_card end,
          v_given, s.sales_split, s.col_split, v_ns, v_nc,
          s.amt_cash, s.amt_bank, case when v_brk then v_ac end, case when v_brk then v_ab end,
          s.expenses, case when v_brk then exp_clean(p_new_expenses) end);
  return json_build_object('ok', true);
end $$;

-- صافي النقد لكل يوم (لحساب العهدة في صفحة الفرع)
create or replace function public.branch_custody(p_token uuid) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('custody', b.custody,
    'days', coalesce((select json_agg(json_build_array(s.sale_date, round(coalesce(s.amt_cash, 0) - coalesce(exp_sum(s.expenses), 0), 2)) order by s.sale_date)
      from sales s where s.branch_id = b.id and (s.amt_cash is not null or s.expenses is not null)), '[]'::json))
  from branches b where b.token = p_token and b.active
$$;
grant execute on function public.branch_custody(uuid) to anon, authenticated;

notify pgrst, 'reload schema';
