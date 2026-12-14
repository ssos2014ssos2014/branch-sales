-- =====================================================================
--  فاتورة البازل بالقيمة فقط (بدون تحديد الأصناف)
--  - bz_inv_create: معامل جديد p_amount (إذا كُتب تُصدر الفاتورة بسطر واحد "قيمة الفاتورة (بدون أصناف)")
--  - bz_inv_save (الإدارة): يحفظ علامة amt لسطر القيمة
--  - bz_inv_sync: سطر القيمة لا يُضاف لمخزون فرع التوزيع
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================
drop function if exists public.bz_inv_create(uuid, bigint, date, jsonb, text);
create or replace function public.bz_inv_create(p_token uuid, p_account bigint, p_date date, p_lines jsonb, p_note text default null, p_amount numeric default null) returns json
language plpgsql security definer set search_path = public as $$
declare b branches; a branch_accounts; it bz_items; x jsonb; q numeric; v_lines jsonb := '[]'::jsonb; v_total numeric := 0;
        v_id bigint; v_no int; v_today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  select * into b from branches where token = p_token and active;
  if not found then raise exception 'رابط غير صالح'; end if;
  if p_date is null or p_date > v_today or p_date < v_today - 30 then raise exception 'التاريخ يجب أن يكون خلال آخر 30 يوماً ولا يتجاوز اليوم'; end if;
  select * into a from branch_accounts where id = p_account and branch_id = b.id and is_rep and active;
  if not found then raise exception 'اختر المندوب أو العميل'; end if;
  if p_amount is not null then
    if p_amount <= 0 or p_amount > 10000000 then raise exception 'اكتب قيمة الفاتورة رقماً أكبر من صفر'; end if;
    v_total := round(p_amount, 2);
    v_lines := jsonb_build_array(jsonb_build_object('item_id', null, 'name', 'قيمة الفاتورة (بدون أصناف)', 'qty', 1, 'price', v_total, 'total', v_total, 'amt', true));
  else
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
  end if;
  perform pg_advisory_xact_lock(770000 + b.id);
  select coalesce(max(inv_no), 0) + 1 into v_no from bz_invoices where branch_id = b.id;
  insert into bz_invoices (branch_id, inv_no, account_id, acc_name, inv_date, total, lines, note, by_label, entered_by)
  values (b.id, v_no, a.id, a.name, p_date, v_total, v_lines, nullif(btrim(coalesce(p_note, '')), ''), 'موظف البازل', 'branch') returning id into v_id;
  perform bz_inv_sync(v_id);
  return json_build_object('id', v_id, 'no', v_no, 'total', v_total, 'lines', v_lines);
end $$;
grant execute on function public.bz_inv_create(uuid, bigint, date, jsonb, text, numeric) to anon, authenticated;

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
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('item_id', nullif(x ->> 'item_id', '')::bigint, 'name', nm, 'qty', q, 'price', pr, 'total', round(q * pr, 2))
                       || case when coalesce((x ->> 'amt')::boolean, false) then jsonb_build_object('amt', true) else '{}'::jsonb end);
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
    if coalesce((x ->> 'amt')::boolean, false) then continue; end if;   -- قيمة بدون أصناف: لا تدخل المخزون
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
revoke execute on function public.bz_inv_sync(bigint) from public, anon, authenticated;

notify pgrst, 'reload schema';
