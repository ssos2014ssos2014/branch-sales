-- =====================================================================
--  سداد المديونيات (الأدوات ← سداد المديونيات)
--  debts: صاحب المديونية وقيمتها — debt_payments: السدادات (الفرع المسدد، نقدي/بنكي)
--  كل سداد يظهر مصروفاً عند الفرع المسدد في تقرير الدخل والمصروفات
--  شغّل هذا الملف مرة واحدة — يمكن إعادة تشغيله بأمان
-- =====================================================================
create table if not exists public.debts (
  id bigserial primary key,
  name text not null,
  amount numeric(14,2) not null check (amount > 0),
  note text,
  created_at timestamptz not null default now()
);
create table if not exists public.debt_payments (
  id bigserial primary key,
  debt_id bigint not null references public.debts(id) on delete cascade,
  branch_id int not null references public.branches(id) on delete restrict,
  p_date date not null,
  method text not null default 'cash' check (method in ('cash', 'bank')),
  amount numeric(14,2) not null check (amount > 0),
  note text,
  created_at timestamptz not null default now()
);
create index if not exists debt_payments_idx on public.debt_payments (branch_id, p_date);
alter table public.debts enable row level security;
alter table public.debt_payments enable row level security;
drop policy if exists admin_all on public.debts;         create policy admin_all on public.debts for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.debt_payments; create policy admin_all on public.debt_payments for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.debts, public.debt_payments to authenticated;
grant usage, select on sequence public.debts_id_seq, public.debt_payments_id_seq to authenticated;
notify pgrst, 'reload schema';
