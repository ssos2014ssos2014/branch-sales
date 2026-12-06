-- =====================================================================
--  سند التحصيل: شعارات الفرع وفروعه الفرعية (العملاء المرتبطين بفروعنا) لصفحة الفرع وصفحة المصنع
--  شغّل هذا الملف مرة واحدة — يمكن إعادة تشغيله بأمان
-- =====================================================================
create or replace function public.acc_logos(p_token uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare b branches; l inv_links;
begin
  select * into b from branches where token = p_token and active;
  if not found then
    select * into l from inv_links where token = p_token and active;
    if not found then raise exception 'رابط غير صالح'; end if;
    select * into b from branches where id = l.branch_id and active;
    if not found then raise exception 'رابط غير صالح'; end if;
  end if;
  return json_build_object('id', b.id, 'name', b.name, 'logo', b.logo, 'badge', b.badge,
    'accounts', coalesce((select json_agg(json_build_object('id', a.id, 'name', a.name, 'logo', x.logo, 'badge', x.badge, 'linked', a.linked_branch_id is not null))
      from branch_accounts a left join branches x on x.id = a.linked_branch_id where a.branch_id = b.id), '[]'::json));
end $$;
grant execute on function public.acc_logos(uuid) to anon, authenticated;
notify pgrst, 'reload schema';
