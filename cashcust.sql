-- =====================================================================
--  عهدة الفرع في صفحة "صافي النقد المسلم" لرابط الاطلاع (?cash=TOKEN)
--  cash_data ترجع أيضاً: عهدة كل فرع + صافي النقد لكل يوم حتى نهاية الفترة (لحساب العجز والتعويض)
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================
create or replace function public.cash_data(p_token uuid, p_from date, p_to date) returns json
language plpgsql stable security definer set search_path = public as $$
declare l cash_links; v_today date := (now() at time zone 'Asia/Riyadh')::date; v_from date; v_to date;
begin
  select * into l from cash_links where token = p_token and active;
  if not found then raise exception 'الرابط غير صحيح أو تم إيقافه'; end if;
  v_to := least(coalesce(p_to, v_today), v_today);
  v_from := greatest(coalesce(p_from, date_trunc('month', v_today)::date), v_to - 400);
  return json_build_object(
    'label', l.label, 'today', v_today, 'from', v_from, 'to', v_to,
    'branches', coalesce((select json_agg(json_build_object('id', b.id, 'name', b.name, 'logo', b.logo, 'custody', coalesce(b.custody, 0)) order by b.sort_order, b.id)
       from branches b where b.active and b.sales_pay and not b.credit), '[]'::json),
    'rows', coalesce((select json_agg(json_build_object('d', s.sale_date, 'b', s.branch_id, 'cash', coalesce(s.amt_cash, 0), 'exp', coalesce(s.expenses, '[]'::jsonb)) order by s.sale_date, s.branch_id)
       from sales s join branches b on b.id = s.branch_id
       where b.active and b.sales_pay and not b.credit and s.sale_date between v_from and v_to and s.amt_cash is not null), '[]'::json),
    'cdays', coalesce((select json_object_agg(z.bid, z.days) from (
        select b.id bid, json_agg(json_build_array(s.sale_date, round(coalesce(s.amt_cash, 0) - coalesce(exp_sum(s.expenses), 0), 2)) order by s.sale_date) days
          from branches b join sales s on s.branch_id = b.id
         where b.active and b.sales_pay and not b.credit and coalesce(b.custody, 0) > 0 and s.sale_date <= v_to and (s.amt_cash is not null or s.expenses is not null)
         group by b.id) z), '{}'::json));
end $$;
revoke execute on function public.cash_data(uuid, date, date) from public, anon, authenticated;
grant execute on function public.cash_data(uuid, date, date) to anon, authenticated;

notify pgrst, 'reload schema';
