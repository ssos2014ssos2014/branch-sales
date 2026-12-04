-- =====================================================================
--  فرع التوزيع (صادق النهاري) لا يُصدر له فاتورة مبيعات من أي رابط (ولا مدير المصنع): التعامل معه بالتحويل المخزني فقط
--  شغّل هذا الملف مرة واحدة بعد factory3.sql — يمكن إعادة تشغيله بأمان
-- =====================================================================
create or replace function public.inv_create(p_token uuid, p_account bigint, p_date date, p_lines jsonb, p_note text default null, p_discount numeric default 0) returns json
language plpgsql security definer set search_path = public as $$
declare b branches; acc branch_accounts; v_today date := (now() at time zone 'Asia/Riyadh')::date; e jsonb; it inv_items;
  v_qty numeric; v_w numeric; v_up numeric; v_uc numeric; v_tot numeric := 0; v_cost numeric := 0; v_no int; v_id bigint;
  v_boxrestrict boolean; v_ov numeric; v_name text; v_unit text; v_boxes int; v_cat text; v_disc numeric := round(coalesce(p_discount, 0), 2); v_net numeric; au record;
begin
  select * into au from inv_auth(p_token); b := au.b;
  perform 1 from branches where id = b.id for update;
  select * into acc from branch_accounts a where a.id = p_account and a.branch_id = b.id and a.active;
  if not found then raise exception 'اختر العميل'; end if;
  if (acc.name like '%التوزيع%' or acc.name like '%صادق%' or exists (select 1 from branches z where z.id = acc.linked_branch_id and (z.name like '%التوزيع%' or z.name like '%صادق%'))) then
    raise exception 'فرع التوزيع بالتحويل المخزني فقط وليس بفاتورة'; end if;
  if p_date is null or p_date > v_today or p_date < v_today - 30 then raise exception 'تاريخ الفاتورة يجب أن يكون خلال آخر 30 يوماً'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'أضف صنفاً واحداً على الأقل'; end if;
  if jsonb_array_length(p_lines) > 200 then raise exception 'الحد الأعلى 200 صنف في الفاتورة'; end if;
  if v_disc < 0 then raise exception 'الخصم المدرج غير مقبول'; end if;
  -- العميل العادي: إذا خُصصت له بوكسات معينة تظهر له هي فقط
  v_boxrestrict := exists (select 1 from inv_customer_items ci join inv_items i on i.id = ci.item_id where ci.account_id = p_account and i.cat = 'box');
  select coalesce(max(inv_no), 0) + 1 into v_no from invoices where branch_id = b.id;
  insert into invoices (branch_id, account_id, inv_no, inv_date, note, entered_by, choc_price, choc_cost)
  values (b.id, p_account, v_no, p_date, nullif(btrim(coalesce(p_note, '')), ''), case when au.role = 'supervisor' then 'supervisor' else 'branch' end, b.choc_price, b.choc_cost) returning id into v_id;
  update invoices set by_label = au.label, link_id = au.link_id where id = v_id;
  for e in select value from jsonb_array_elements(p_lines) loop
    v_qty := round(nullif(e ->> 'qty', '')::numeric, 3); v_w := null; v_boxes := null;
    if nullif(e ->> 'item_id', '') is null then
      -- صنف أخرى يكتبه الموظف
      v_name := left(btrim(coalesce(e ->> 'name', '')), 80); v_unit := left(coalesce(nullif(btrim(e ->> 'unit'), ''), 'حبة'), 20);
      if v_name = '' then raise exception 'اكتب اسم الصنف في "أخرى"'; end if;
      if v_qty is null or v_qty <= 0 or v_qty > 100000 then raise exception 'كمية غير صحيحة للصنف "%"', v_name; end if;
      v_up := round(nullif(e ->> 'price', '')::numeric, 2);
      if v_up is null or v_up < 0 or v_up > 1000000 then raise exception 'اكتب سعر الصنف "%"', v_name; end if;
      v_uc := 0; v_cat := 'other';
      insert into invoice_lines (invoice_id, item_id, name, unit, qty, weight_g, unit_price, unit_cost, total, cost, cat)
      values (v_id, null, 'أخرى: ' || v_name, v_unit, v_qty, null, v_up, 0, round(v_up * v_qty, 2), 0, v_cat);
      v_tot := v_tot + round(v_up * v_qty, 2);
      continue;
    end if;
    select * into it from inv_items where id = (e ->> 'item_id')::bigint and branch_id = b.id and active for update;
    if not found then raise exception 'صنف غير متاح'; end if;
    if it.cat = 'wbox' then
      if not acc.by_weight then raise exception 'البوكسات بالوزن غير مفعلة لهذا العميل'; end if;
    elsif acc.by_weight then
      if not exists (select 1 from inv_customer_items where account_id = p_account and item_id = it.id) then raise exception 'الصنف "%" غير مخصص لهذا العميل', it.name; end if;
    elsif it.cat = 'box' and v_boxrestrict then
      if not exists (select 1 from inv_customer_items where account_id = p_account and item_id = it.id) then raise exception 'الصنف "%" غير مخصص لهذا العميل', it.name; end if;
    end if;
    if v_qty is null or v_qty <= 0 or v_qty > 100000 then raise exception 'كمية غير صحيحة للصنف "%"', it.name; end if;
    select price into v_ov from inv_customer_items where account_id = p_account and item_id = it.id;
    v_up := coalesce(v_ov, case when acc.price_tier is not null then nullif(it.prices ->> acc.price_tier, '')::numeric end, it.price); v_uc := it.cost;
    if it.cat = 'box' and it.weighted then
      v_w := round(coalesce(nullif(e ->> 'weight_g', '')::numeric, it.weight_g), 2);
      if v_w is null or v_w < 0 or v_w > 100000 then raise exception 'وزن غير صحيح للصنف "%"', it.name; end if;
      v_up := v_up + v_w / 1000 * b.choc_price; v_uc := it.cost + v_w / 1000 * b.choc_cost;
    end if;
    -- البوكسات من المخزن: لا تتجاوز المتوفر، وتُخصم عند الإصدار
    if it.track_stock then
      if it.cat in ('box', 'block', 'bucket') and v_qty <> trunc(v_qty) then raise exception 'عدد الصنف "%" يجب أن يكون رقماً صحيحاً', it.name; end if;
      if v_qty > it.stock then raise exception 'الكمية المطلوبة من "%" (%) أكبر من المتوفر في المخزن (%)', it.name, trim_scale(v_qty), greatest(trim_scale(it.stock), 0); end if;
    end if;
    if it.cat = 'wbox' then
      v_boxes := nullif(e ->> 'boxes', '')::numeric::int;
      if v_boxes is not null and (v_boxes < 0 or v_boxes > 100000) then raise exception 'عدد البوكسات غير صحيح للصنف "%"', it.name; end if;
    end if;
    v_up := round(v_up, 2); v_uc := round(v_uc, 2);
    insert into invoice_lines (invoice_id, item_id, name, unit, qty, weight_g, unit_price, unit_cost, total, cost, cat, boxes)
    values (v_id, it.id, it.name, it.unit, v_qty, v_w, v_up, v_uc, round(v_up * v_qty, 2), round(v_uc * v_qty, 2), it.cat, v_boxes);
    if it.track_stock then
      insert into inv_stock (branch_id, item_id, m_date, qty, kind, invoice_id, unit_cost, note)
      values (b.id, it.id, p_date, -v_qty, 'invoice', v_id, v_uc, 'فاتورة رقم ' || v_no);
    end if;
    v_tot := v_tot + round(v_up * v_qty, 2); v_cost := v_cost + round(v_uc * v_qty, 2);
  end loop;
  -- الخصم: لا يقل هامش الربح بعده عن 10%
  v_net := v_tot - v_disc;
  if v_disc > 0 and (v_net <= 0 or (v_net - v_cost) < 0.10 * v_net) then raise exception 'الخصم المدرج غير مقبول'; end if;
  update invoices set subtotal = v_tot, discount = v_disc, total = v_net, cost_total = v_cost where id = v_id;
  return json_build_object('id', v_id, 'no', v_no, 'total', v_net);
end $$;

grant execute on function public.inv_create(uuid, bigint, date, jsonb, text, numeric) to anon, authenticated;
notify pgrst, 'reload schema';
