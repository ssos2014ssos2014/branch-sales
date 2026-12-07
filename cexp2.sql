-- =====================================================================
--  المصروفات الآجلة: على فرع أو على "حساب التمويلات" + اسم المسدد لكل سداد
--  شغّل هذا الملف مرة واحدة بعد cexp.sql — يمكن إعادة تشغيله بأمان
-- =====================================================================
alter table public.credit_exps alter column branch_id drop not null;
alter table public.credit_exps add column if not exists target text not null default 'branch';
alter table public.credit_exps drop constraint if exists credit_exps_target_chk;
alter table public.credit_exps add constraint credit_exps_target_chk check ((target = 'branch' and branch_id is not null) or (target = 'fund' and branch_id is null));
alter table public.credit_exp_pays add column if not exists payer text;
notify pgrst, 'reload schema';
