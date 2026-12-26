-- أرقام أولياء الأمور: الاسم، الموبايل، الأبناء، الحلقة، القرية
select
  g.full_name                                   as "ولي الأمر",
  '0' || substr(g.phone, 4)                     as "الموبايل",
  string_agg(distinct s.full_name, ' ، ')       as "الأبناء",
  coalesce(string_agg(distinct h.name, ' ، '), 'بدون حلقة') as "الحلقة",
  v.name                                        as "القرية"
from public.students s
join public.profiles g on g.id = s.guardian_id
join public.villages v on v.id = s.village_id
left join public.halaqa_students hs on hs.student_id = s.id and hs.left_at is null
left join public.halaqas h on h.id = hs.halaqa_id
where s.status <> 'stopped'
group by g.full_name, g.phone, v.name
order by v.name, g.full_name;
