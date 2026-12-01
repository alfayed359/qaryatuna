-- القرآن يحفظ قريتنا — read views for the app

-- One row per student the caller may see (security_invoker: RLS of the caller applies).
create view public.student_overview with (security_invoker = true) as
select s.id, s.full_name, s.gender, s.birth_year, student_age(s.birth_year) as age, s.student_type, s.status,
       s.guardian_id, s.self_profile_id, s.village_id, sv.name as village_name, s.area_id, sa.name as area_name,
       approved_juz(s.id) as approved_juz, claimed_juz(s.id) as claimed_juz,
       l.name as level_name, m.name as mastery_name,
       hs.halaqa_id, h.name as halaqa_name, h.village_id as halaqa_village_id, t.full_name as teacher_name, t.gender as teacher_gender,
       (select q.halaqa_id from halaqa_requests q where q.student_id = s.id and q.status = 'pending' limit 1) as pending_halaqa_id
from students s
join villages sv on sv.id = s.village_id
left join areas sa on sa.id = s.area_id
left join levels l on l.id = student_level_id(s.id)
left join mastery_levels m on m.id = s.mastery_level_id
left join halaqa_students hs on hs.student_id = s.id and hs.left_at is null
left join halaqas h on h.id = hs.halaqa_id
left join teacher_directory t on t.id = h.teacher_id;

-- Public card of each halaqa (no student data), readable by every signed-in user.
create view public.halaqa_overview as
select h.id, h.name, h.teacher_id, t.full_name as teacher_name, t.gender as teacher_gender,
       h.student_group, b.name as age_band, h.age_band_id, lv.name as level_name, h.level_id,
       h.village_id, v.name as village_name, mk.id as markaz_id, mk.name as markaz_name,
       a.name as area_name, h.area_id, h.days, h.start_time, h.duration_min, h.location_text, h.capacity, h.status,
       (select count(*)::int from halaqa_students hs where hs.halaqa_id = h.id and hs.left_at is null) as seats_taken
from halaqas h
join profiles t on t.id = h.teacher_id
join age_bands b on b.id = h.age_band_id
join levels lv on lv.id = h.level_id
join villages v on v.id = h.village_id
join markazes mk on mk.id = v.markaz_id
left join areas a on a.id = h.area_id;

-- Full place name of each village, for pickers and labels.
create view public.village_directory as
select v.id, v.name, v.status, m.id as markaz_id, m.name as markaz_name, g.id as governorate_id, g.name as governorate_name,
       (select count(*)::int from halaqas h where h.village_id = v.id and h.status = 'active') as halaqas
from villages v join markazes m on m.id = v.markaz_id join governorates g on g.id = m.governorate_id;

revoke all on public.student_overview, public.halaqa_overview from anon;
grant select on public.student_overview, public.halaqa_overview, public.village_directory to authenticated;
grant select on public.village_directory to anon;
