-- =====================================================================
--  إضافة عملاء من موظف البازل في "فاتورة مبيعات" (مع المناديب الثلاثة)
--  - branch_accounts: phone, note, cust (عميل أضافه موظف البازل)
--  - العميل الجديد = حساب فرعي في البازل is_rep (يظهر في فاتورة المبيعات وتحصيله، ولا يظهر في توزيع المبيعات اليومي)
--  - bz_data ترجع بيانات العميل، bz_cust_save للإضافة والتعديل من رابط الموظف
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================
alter table public.branch_accounts add column if not exists phone text;
alter table public.branch_accounts add column if not exists note text;
alter table public.branch_accounts add column if not exists cust boolean not null default false;

create or replace function public.bz_data(p_token uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare b branches; v_today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  select * into b from branches where token = p_token and active;
  if not found then raise exception 'رابط غير صالح'; end if;
  return json_build_object(
    'today', v_today, 'wa', b.sales_wa_link,
    'reps', coalesce((select json_agg(json_build_object('id', a.id, 'name', a.name, 'logo', lb.logo, 'badge', lb.badge, 'dist', lb.id is not null and not coalesce(lb.invoice_mode, false),
          'cust', a.cust, 'phone', a.phone, 'note', a.note)
        order by a.cust, (a.name like '%صادق%' or a.name like '%التوزيع%') desc, (a.name like '%بلال%') desc, a.sort_order, a.id)
      from branch_accounts a left join branches lb on lb.id = a.linked_branch_id where a.branch_id = b.id and a.is_rep and a.active), '[]'::json),
    'items', coalesce((select json_agg(json_build_object('id', i.id, 'name', i.name, 'price', i.price, 'image', i.image) order by i.sort_order, i.id)
      from bz_items i where i.branch_id = b.id and i.active), '[]'::json),
    'invoices', coalesce((select json_agg(json_build_object('id', v.id, 'no', v.inv_no, 'date', v.inv_date, 'account_id', v.account_id, 'acc_name', v.acc_name,
        'total', v.total, 'lines', v.lines, 'note', v.note, 'by', v.entered_by, 'at', v.created_at) order by v.inv_date desc, v.id desc)
      from bz_invoices v where v.branch_id = b.id and v.inv_date >= v_today - 45), '[]'::json));
end $$;
grant execute on function public.bz_data(uuid) to anon, authenticated;

-- إضافة عميل (p_id فارغ) أو تعديل بيانات عميل أضافه الموظف
create or replace function public.bz_cust_save(p_token uuid, p_id bigint, p_name text, p_phone text default null, p_note text default null) returns json
language plpgsql security definer set search_path = public as $$
declare b branches; a branch_accounts; v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
        v_phone text := nullif(btrim(coalesce(p_phone, '')), ''); v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_id bigint;
begin
  select * into b from branches where token = p_token and active;
  if not found then raise exception 'رابط غير صالح'; end if;
  if length(v_name) < 2 then raise exception 'اكتب اسم العميل'; end if;
  if length(v_name) > 80 or length(coalesce(v_phone, '')) > 30 or length(coalesce(v_note, '')) > 300 then raise exception 'البيانات أطول من المسموح'; end if;
  if exists (select 1 from branch_accounts x where x.branch_id = b.id and x.active and lower(x.name) = lower(v_name) and x.id is distinct from p_id) then
    raise exception 'يوجد عميل أو فرع بنفس الاسم'; end if;
  if p_id is null then
    insert into branch_accounts (branch_id, name, sort_order, active, is_rep, cust, phone, note)
    values (b.id, v_name, coalesce((select max(sort_order) from branch_accounts where branch_id = b.id), 0) + 1, true, true, true, v_phone, v_note)
    returning id into v_id;
  else
    select * into a from branch_accounts where id = p_id and branch_id = b.id and cust and active;
    if not found then raise exception 'لا يمكن تعديل هذا الحساب'; end if;
    update branch_accounts set name = v_name, phone = v_phone, note = v_note where id = p_id;
    update bz_invoices set acc_name = v_name where account_id = p_id;
    v_id := p_id;
  end if;
  return json_build_object('id', v_id, 'name', v_name);
end $$;
grant execute on function public.bz_cust_save(uuid, bigint, text, text, text) to anon, authenticated;

notify pgrst, 'reload schema';
