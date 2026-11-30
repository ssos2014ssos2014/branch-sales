-- =====================================================================
--  تحويل مخزون البوكسات من مصنع أفق النكهات إلى مخزن فرع التوزيع (المناديب)
--  - حركة inv_stock جديدة نوعها transfer (عدد سالب من مخزن المصنع) + الفرع المستلم + التكلفة + سعر البيع المتوقع (سعر المحلات)
--  - التحويل لا يُحسب فاتورة بيع ولا يدخل في مبيعات المصنع
--  شغّل هذا الملف مرة واحدة بعد factory.sql — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================

alter table public.inv_stock add column if not exists to_branch_id int references public.branches(id) on delete set null;
alter table public.inv_stock add column if not exists unit_price numeric(12,2);
do $$ begin
  alter table public.inv_stock drop constraint if exists inv_stock_kind_check;
  alter table public.inv_stock add constraint inv_stock_kind_check check (kind in ('add', 'adjust', 'invoice', 'transfer'));
end $$;

create or replace function public.inv_stock_trg() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_stock numeric; v_name text;
begin
  if tg_op = 'INSERT' then
    if new.kind = 'transfer' then
      if new.qty >= 0 then raise exception 'عدد التحويل غير صحيح'; end if;
      if new.to_branch_id is null then raise exception 'اختر الفرع المستلم'; end if;
      select stock, name into v_stock, v_name from inv_items where id = new.item_id for update;
      if v_stock + new.qty < 0 then raise exception 'المتوفر من "%" في مخزن المصنع (%) أقل من الكمية المحولة', v_name, greatest(floor(v_stock), 0)::int; end if;
    end if;
    update inv_items set stock = stock + new.qty, track_stock = track_stock or new.kind in ('add', 'adjust') where id = new.item_id;
    return new;
  elsif tg_op = 'DELETE' then
    update inv_items set stock = stock - old.qty where id = old.item_id;
    return old;
  else
    update inv_items set stock = stock - old.qty + new.qty where id = new.item_id;
    return new;
  end if;
end $$;

notify pgrst, 'reload schema';
