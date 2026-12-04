-- =====================================================================
--  الرصيد الافتتاحي لمديونية السوق (للإدارة): مبلغ مديونية سابقة على فرع آجل ككل أو على عميل/فرع فرعي معيّن
--  يُحسب ضمن "المديونية السابقة" ويُبنى عليه كل شهر
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================
create table if not exists public.opening_balances (
  id bigserial primary key,
  branch_id int not null references public.branches(id) on delete cascade,
  account_id bigint references public.branch_accounts(id) on delete set null,   -- فارغ = على الفرع (غير موزع)
  amount numeric(14,2) not null check (amount <> 0),                            -- موجب = مديونية، سالب = رصيد لهم
  as_of date not null,
  note text,
  created_at timestamptz not null default now()
);
create index if not exists opening_balances_branch_idx on public.opening_balances (branch_id);
alter table public.opening_balances enable row level security;
drop policy if exists admin_all on public.opening_balances;
create policy admin_all on public.opening_balances for all to authenticated using (public.is_admin()) with check (public.is_admin());
notify pgrst, 'reload schema';
