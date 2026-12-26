-- قائمة أولياء الأمور (للمدير العام فقط) (الاسم، الموبايل، الأبناء، الحلقات)
create or replace function public.village_guardians(p_village int)
returns table (guardian_id uuid, full_name text, phone text, children text, halaqas text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then
    raise exception 'أرقام أولياء الأمور للمدير العام فقط';
  end if;
  return query
  select g.id, g.full_name, g.phone,
         string_agg(distinct s.full_name, ' ، ') ,
         coalesce(string_agg(distinct h.name, ' ، '), '')
  from students s
  join profiles g on g.id = s.guardian_id
  left join halaqa_students hs on hs.student_id = s.id and hs.left_at is null
  left join halaqas h on h.id = hs.halaqa_id
  where s.village_id = p_village and s.status <> 'stopped'
  group by g.id, g.full_name, g.phone
  order by g.full_name;
end $$;
revoke execute on function public.village_guardians(int) from anon, public;
grant execute on function public.village_guardians(int) to authenticated;
select 'guardians list ready';
