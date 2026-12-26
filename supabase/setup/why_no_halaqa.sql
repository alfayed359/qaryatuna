-- ليه الطالب مش لاقي حلقة؟ لكل طالب بدون حلقة: كل حلقة في نفس المركز وسبب الرفض
select s.full_name                                   as "الطالب",
       case s.gender when 'f' then 'بنت' else 'ولد' end as "النوع",
       public.student_age(s.birth_year)              as "السن",
       h.name                                        as "الحلقة",
       h.student_group                               as "فئة الحلقة",
       coalesce(nullif(array_to_string(public.eligibility_errors(s.id, h.id), ' | '), ''), '✅ مناسبة') as "السبب"
from public.students s
join public.halaqas h on public.markaz_of(h.village_id) = public.markaz_of(s.village_id)
where s.status <> 'stopped'
  and not exists (select 1 from public.halaqa_students hs where hs.student_id = s.id and hs.left_at is null)
order by s.full_name, h.name;
