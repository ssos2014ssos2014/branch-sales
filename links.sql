-- =====================================================================
--  1) ربط عملاء مصنع أفق النكهات بفروعنا (مثل البازل): مورا البلد، مورا سحر آل عاصم، بلانيت، فرع التوزيع...
--     فتظهر فواتير المصنع لهم في "مشتريات الفرع" وأي تحصيل من المصنع يُخصم من المتبقي عليهم
--  2) أصناف بضاعة فرع التوزيع المشتراة من البازل: dist_items (الصنف، سعر الشراء، سعر البيع) و dist_stock (الكميات)
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================

-- ربط بالاسم (فقط الحسابات غير المربوطة)
update public.branch_accounts a set linked_branch_id = b.id
from public.branches f, public.branches b
where a.branch_id = f.id and f.invoice_mode and a.linked_branch_id is null and b.id <> f.id and b.active
  and (btrim(a.name) = btrim(b.name) or btrim(a.name) = btrim(b.group_name)
       or (a.name like '%مورا%' and a.name like '%البلد%' and b.name like '%مورا%' and b.name like '%البلد%')
       or (a.name like '%سحر%' and b.name like '%سحر%')
       or (a.name like '%بلانيت%' and b.name like '%بلانيت%')
       or (a.name like '%التوزيع%' and b.name like '%التوزيع%' and a.name like '%1%' and b.name like '%1%')
       or (a.name like '%أفنون%' and b.name like '%أفنون%'));

create table if not exists public.dist_items (
  id bigserial primary key,
  branch_id int not null references public.branches(id) on delete cascade,
  name text not null,
  cost numeric(12,2) not null default 0 check (cost >= 0),     -- سعر الشراء
  price numeric(12,2) not null default 0 check (price >= 0),   -- سعر البيع
  active boolean not null default true,
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);
create table if not exists public.dist_stock (
  id bigserial primary key,
  branch_id int not null references public.branches(id) on delete cascade,
  item_id bigint references public.dist_items(id) on delete set null,
  item_name text not null,
  m_date date not null,
  qty numeric(12,3) not null check (qty > 0),
  unit_cost numeric(12,2) not null default 0,
  unit_price numeric(12,2) not null default 0,
  src_branch_id int references public.branches(id) on delete set null,   -- المورد (البازل)
  note text,
  created_at timestamptz not null default now()
);
create index if not exists dist_stock_branch_idx on public.dist_stock (branch_id, m_date);
alter table public.dist_items enable row level security;
alter table public.dist_stock enable row level security;
drop policy if exists admin_all on public.dist_items;  create policy admin_all on public.dist_items for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.dist_stock;  create policy admin_all on public.dist_stock for all to authenticated using (public.is_admin()) with check (public.is_admin());

notify pgrst, 'reload schema';
