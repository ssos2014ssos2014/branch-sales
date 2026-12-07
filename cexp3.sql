-- =====================================================================
--  المصروفات الآجلة: اسم الممول (الشخص الذي دفع الفاتورة وتسدده الفروع) على كل مصروف
--  شغّل هذا الملف مرة واحدة بعد cexp2.sql — يمكن إعادة تشغيله بأمان
-- =====================================================================
alter table public.credit_exps add column if not exists creditor text;
-- ما كُتب سابقاً في "اسم المسدد" يُنقل اسماً للممول
update public.credit_exps e set creditor = p.payer
  from (select distinct on (cexp_id) cexp_id, payer from public.credit_exp_pays where nullif(btrim(payer), '') is not null order by cexp_id, id) p
 where p.cexp_id = e.id and e.creditor is null;
notify pgrst, 'reload schema';
