-- =====================================================================
--  سداد الالتزامات الشهرية: مبلغ فعلي لكل شهر (commit_dues) + السدادات (commit_pays) نقدي/بنكي
--  كل سداد يظهر مصروفاً للفرع في تقرير الدخل والمصروفات
--  شغّل هذا الملف مرة واحدة — يمكن إعادة تشغيله بأمان
-- =====================================================================
create table if not exists public.commit_dues (
  commitment_id bigint not null references public.commitments(id) on delete cascade,
  month text not null check (month ~ '^\d{4}-\d{2}$'),
  amount numeric(14,2) not null check (amount >= 0),
  primary key (commitment_id, month)
);
create table if not exists public.commit_pays (
  id bigserial primary key,
  commitment_id bigint not null references public.commitments(id) on delete cascade,
  branch_id int not null references public.branches(id) on delete cascade,
  month text not null check (month ~ '^\d{4}-\d{2}$'),
  p_date date not null,
  method text not null default 'cash' check (method in ('cash', 'bank')),
  amount numeric(14,2) not null check (amount > 0),
  note text,
  created_at timestamptz not null default now()
);
create index if not exists commit_pays_idx on public.commit_pays (branch_id, month);
alter table public.commit_dues enable row level security;
alter table public.commit_pays enable row level security;
drop policy if exists admin_all on public.commit_dues; create policy admin_all on public.commit_dues for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.commit_pays; create policy admin_all on public.commit_pays for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.commit_dues, public.commit_pays to authenticated;
grant usage, select on sequence public.commit_pays_id_seq to authenticated;
notify pgrst, 'reload schema';
