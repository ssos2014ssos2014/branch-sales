-- =====================================================================
--  شعار فرع التوزيع صادق النهاري = شعار مصنع أفق النكهات، وصورة الباص شعار إضافي بعد الاسم (branches.badge)
--  + inv_data / bz_data / dist_recon تُرجع badge
--  شغّل هذا الملف مرة واحدة بعد bzinv.sql — يمكن إعادة تشغيله بأمان
-- =====================================================================
alter table public.branches add column if not exists badge text;

-- أول مرة فقط: صورة الباص (الشعار الحالي) تنتقل إلى badge، والشعار يصير شعار أفق النكهات
update public.branches d set badge = d.logo,
  logo = coalesce((select f.logo from public.branches f where f.invoice_mode and f.logo is not null order by f.id limit 1), d.logo)
where d.name like '%التوزيع%' and d.name like '%صادق%' and d.badge is null and d.logo is not null;

create or replace function public.inv_data(p_token uuid) returns json
language plpgsql security definer set search_path = public as $$
declare au record; b branches; v_today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  select * into au from inv_auth(p_token); b := au.b;
  return json_build_object(
    'role', au.role, 'label', au.label, 'wa', au.wa, 'title', au.title,
    'dists', coalesce((select json_agg(json_build_object('id', x.id, 'name', x.name, 'logo', x.logo, 'badge', x.badge) order by x.sort_order, x.id) from branches x
        where x.active and not x.invoice_mode and (x.name like '%مندوب%' or x.name like '%التوزيع%' or x.name like '%طارق%')), '[]'::json),
    'ships', coalesce((select json_agg(json_build_object('id', s.id, 'date', s.ship_date, 'note', s.note, 'by', s.by_label, 'at', s.created_at,
        'lines', (select json_agg(json_build_object('item_id', i.id, 'name', i.name, 'qty', m.qty, 'unit', i.unit) order by m.id) from inv_stock m join inv_items i on i.id = m.item_id where m.ship_id = s.id))
      order by s.id desc) from inv_ships s where s.branch_id = b.id and s.ship_date >= v_today - 30), '[]'::json),
    'branch', json_build_object('id', b.id, 'name', b.name, 'logo', b.logo, 'choc_price', b.choc_price),
    'today', v_today,
    'customers', coalesce((select json_agg(json_build_object('id', a.id, 'name', a.name, 'by_weight', a.by_weight, 'tier', a.price_tier,
        'items', coalesce((select json_agg(ci.item_id) from inv_customer_items ci join inv_items it on it.id = ci.item_id and it.active where ci.account_id = a.id), '[]'::json),
        'prices', coalesce((select json_object_agg(ci.item_id::text, ci.price) from inv_customer_items ci where ci.account_id = a.id and ci.price is not null), '{}'::json),
        'dist', (a.name like '%التوزيع%' or a.name like '%صادق%' or exists (select 1 from branches z where z.id = a.linked_branch_id and (z.name like '%التوزيع%' or z.name like '%صادق%'))),
        'balance', case when au.role = 'supervisor' then null else coalesce((select round(x.invoiced - x.paid, 2) from inv_balances(b.id) x where x.account_id = a.id), 0) end)
      order by a.sort_order, a.id) from branch_accounts a where a.branch_id = b.id and a.active), '[]'::json),
    'items', coalesce((select json_agg(json_build_object('id', i.id, 'name', i.name, 'unit', i.unit, 'price', i.price,
        'weighted', i.weighted, 'weight_g', i.weight_g, 'image', i.image, 'cat', i.cat, 'grp', i.grp, 'variant', i.variant, 'prices', i.prices, 'stock', i.stock, 'track', i.track_stock) order by i.sort_order, i.id)
      from inv_items i where i.branch_id = b.id and i.active), '[]'::json),
    'invoices', coalesce((select json_agg(json_build_object('id', v.id, 'no', v.inv_no, 'date', v.inv_date, 'account_id', v.account_id,
        'total', v.total, 'subtotal', coalesce(v.subtotal, v.total), 'discount', v.discount, 'note', v.note, 'by', v.entered_by, 'by_label', v.by_label, 'at', v.created_at, 'choc_price', v.choc_price,
        'lines', (select json_agg(json_build_object('item_id', l.item_id, 'name', l.name, 'unit', l.unit, 'qty', l.qty, 'weight_g', l.weight_g, 'unit_price', l.unit_price, 'total', l.total, 'cat', l.cat, 'boxes', l.boxes) order by l.id) from invoice_lines l where l.invoice_id = v.id))
      order by v.inv_no desc) from invoices v where v.branch_id = b.id and v.inv_date >= v_today - 45), '[]'::json),
    'collections', coalesce((select json_agg(json_build_object('id', m.id, 'date', m.move_date, 'amount', m.amount, 'split', m.split, 'note', m.note, 'by', m.entered_by,
        'cash', m.col_cash, 'bank', m.col_bank, 'card', m.col_card) order by m.move_date desc, m.id desc)
      from credit_moves m where m.branch_id = b.id and m.kind = 'collect' and m.move_date >= v_today - 45), '[]'::json)
  );
end $$;

create or replace function public.bz_data(p_token uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare b branches; v_today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  select * into b from branches where token = p_token and active;
  if not found then raise exception 'رابط غير صالح'; end if;
  return json_build_object(
    'today', v_today, 'wa', b.sales_wa_link,
    'reps', coalesce((select json_agg(json_build_object('id', a.id, 'name', a.name, 'logo', lb.logo, 'badge', lb.badge, 'dist', lb.id is not null and not coalesce(lb.invoice_mode, false))
        order by (a.name like '%صادق%' or a.name like '%التوزيع%') desc, (a.name like '%بلال%') desc, a.sort_order, a.id)
      from branch_accounts a left join branches lb on lb.id = a.linked_branch_id where a.branch_id = b.id and a.is_rep and a.active), '[]'::json),
    'items', coalesce((select json_agg(json_build_object('id', i.id, 'name', i.name, 'price', i.price, 'image', i.image) order by i.sort_order, i.id)
      from bz_items i where i.branch_id = b.id and i.active), '[]'::json),
    'invoices', coalesce((select json_agg(json_build_object('id', v.id, 'no', v.inv_no, 'date', v.inv_date, 'account_id', v.account_id, 'acc_name', v.acc_name,
        'total', v.total, 'lines', v.lines, 'note', v.note, 'by', v.entered_by, 'at', v.created_at) order by v.inv_date desc, v.id desc)
      from bz_invoices v where v.branch_id = b.id and v.inv_date >= v_today - 45), '[]'::json));
end $$;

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
    'branch', json_build_object('id', d.id, 'name', d.name, 'logo', d.logo, 'badge', d.badge),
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

grant execute on function public.inv_data(uuid) to anon, authenticated;
grant execute on function public.bz_data(uuid) to anon, authenticated;
grant execute on function public.dist_recon(uuid, date, date, int) to anon, authenticated;
notify pgrst, 'reload schema';
