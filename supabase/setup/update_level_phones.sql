-- المستوى ليس شرطاً لدخول الحلقة + أرقام أولياء الأمور للمدير فقط
create or replace function public.eligibility_errors(p_student uuid, p_halaqa uuid) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare
  s students; h halaqas; b age_bands; e text[] := '{}'; lvl smallint; n int; age int;
begin
  select * into s from students where id = p_student;
  select * into h from halaqas where id = p_halaqa;
  if s.id is null then return array['الطالب غير موجود']; end if;
  if h.id is null then return array['الحلقة غير موجودة']; end if;
  age := student_age(s.birth_year);
  if h.status <> 'active' then e := array_append(e, 'الحلقة مغلقة'); end if;
  if s.status = 'stopped' then e := array_append(e, 'الطالب متوقف'); end if;
  if h.village_id <> s.village_id and markaz_of(h.village_id) is distinct from markaz_of(s.village_id) then
    e := array_append(e, 'الحلقة في مركز آخر، والمسموح حلقات قرية الطالب أو قرى نفس المركز');
  end if;
  if h.student_group = 'kids' then
    if age >= (select least(female_teacher_min_age, male_teacher_min_age) from settings) then
      e := array_append(e, 'حلقات الأطفال (بنين وبنات) لمن هم أقل من ' || (select least(female_teacher_min_age, male_teacher_min_age) from settings) || ' سنة');
    end if;
  elsif student_group(s) <> h.student_group then
    e := array_append(e, 'الحلقة لفئة أخرى (بنين/بنات/رجال/سيدات)');
  end if;
  if not teacher_allowed_for(h.teacher_id, s.id) then
    e := array_append(e, 'قاعدة المحفّظ: هذا الطالب يحتاج ' || case s.gender when 'f' then 'محفّظة' else 'محفّظاً' end);
  end if;
  select * into b from age_bands where id = h.age_band_id;
  if age < b.min_age or age > b.max_age then e := array_append(e, ('الفئة العمرية للحلقة ' || b.name)); end if;
  lvl := student_level_id(s.id);
  if lvl is null then e := array_append(e, 'الطالب لم يُقيَّم بعد'); end if;  -- المستوى ليس شرطاً: الحلقة تضم مستويات مختلفة
  select count(*) into n from halaqa_students where halaqa_id = h.id and left_at is null and student_id <> s.id;
  if n >= h.capacity then e := array_append(e, ('الحلقة مكتملة ' || h.capacity || '/' || h.capacity)); end if;
  return e;
end $$;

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

select 'level and phones update ready';
