-- =====================================================================
--  المصروفات العامة الموزعة على الفروع
--  - gen_exps: المصروف العام (التاريخ، المبلغ، الوصف، ملاحظة)
--  - gen_exp_shares: حصة كل فرع (بالتساوي افتراضياً وقابلة للتعديل)
--  - gen_exp_pays: سداد حصة الفرع (نقدي/بنكي، كلي/جزئي) ← يظهر في مصروفات الفرع "مصروفات عامة: الوصف"
--  شغّل هذا الملف مرة واحدة — لا يحذف أي بيانات، ويمكن إعادة تشغيله بأمان
-- =====================================================================
create table if not exists public.gen_exps (
  id bigserial primary key,
  e_date date not null default ((now() at time zone 'Asia/Riyadh')::date),
  amount numeric(12,2) not null check (amount > 0),
  descr text not null,
  note text,
  created_at timestamptz not null default now()
);
create table if not exists public.gen_exp_shares (
  id bigserial primary key,
  gen_id bigint not null references public.gen_exps(id) on delete cascade,
  branch_id int not null references public.branches(id) on delete cascade,
  amount numeric(12,2) not null check (amount > 0),
  unique (gen_id, branch_id)
);
create table if not exists public.gen_exp_pays (
  id bigserial primary key,
  share_id bigint not null references public.gen_exp_shares(id) on delete cascade,
  branch_id int not null references public.branches(id) on delete cascade,
  p_date date not null default ((now() at time zone 'Asia/Riyadh')::date),
  method text not null default 'cash' check (method in ('cash', 'bank')),
  amount numeric(12,2) not null check (amount > 0),
  note text,
  created_at timestamptz not null default now()
);
create index if not exists gen_exp_shares_gen_idx on public.gen_exp_shares (gen_id);
create index if not exists gen_exp_pays_idx on public.gen_exp_pays (branch_id, p_date);
create index if not exists gen_exp_pays_share_idx on public.gen_exp_pays (share_id);
alter table public.gen_exps enable row level security;
alter table public.gen_exp_shares enable row level security;
alter table public.gen_exp_pays enable row level security;
drop policy if exists admin_all on public.gen_exps;       create policy admin_all on public.gen_exps for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.gen_exp_shares; create policy admin_all on public.gen_exp_shares for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists admin_all on public.gen_exp_pays;   create policy admin_all on public.gen_exp_pays for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.gen_exps, public.gen_exp_shares, public.gen_exp_pays to authenticated;
grant usage, select on sequence public.gen_exps_id_seq, public.gen_exp_shares_id_seq, public.gen_exp_pays_id_seq to authenticated;

notify pgrst, 'reload schema';
