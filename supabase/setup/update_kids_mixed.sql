-- Update for the live database (23 Dec 2026): mixed halaqas for boys and girls under 14.
-- Keeps all existing data. Paste in SQL Editor and Run.
alter table public.halaqas drop constraint if exists halaqas_student_group_check;
alter table public.halaqas add constraint halaqas_student_group_check
  check (student_group in ('boys','girls','men','women','kids'));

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
  if lvl is null then e := array_append(e, 'الطالب لم يُقيَّم بعد');
  elsif lvl <> h.level_id then e := array_append(e, 'مستوى الطالب مختلف عن مستوى الحلقة'); end if;
  select count(*) into n from halaqa_students where halaqa_id = h.id and left_at is null and student_id <> s.id;
  if n >= h.capacity then e := array_append(e, ('الحلقة مكتملة ' || h.capacity || '/' || h.capacity)); end if;
  return e;
end $$;


create or replace function public.create_halaqa(p_teacher uuid, p_name text, p_group text, p_age_band smallint,
  p_level smallint, p_village int, p_area int default null, p_capacity smallint default 10) returns uuid
language plpgsql security definer set search_path = public as $$
declare hid uuid; tg char;
begin
  if not can_sup(p_village, 'manage_halaqas') then raise exception 'غير مسموح'; end if;
  if not exists (select 1 from user_roles where profile_id = p_teacher and role = 'teacher') then
    raise exception 'المحفّظ غير معتمد';
  end if;
  if p_area is not null and not exists (select 1 from areas where id = p_area and village_id = p_village) then
    raise exception 'المنطقة ليست في هذه القرية';
  end if;
  select gender into tg from profiles where id = p_teacher;
  if p_group = 'kids' and (select max_age from age_bands where id = p_age_band)
       >= (select least(female_teacher_min_age, male_teacher_min_age) from settings) then
    raise exception 'الحلقة المختلطة (بنين وبنات) للفئات العمرية الأقل من 14 سنة فقط';
  end if;
  if (p_group = 'women' and tg <> 'f') or (p_group = 'men' and tg <> 'm') then
    raise exception 'حلقات السيدات لمحفّظات وحلقات الرجال لمحفّظين';
  end if;
  insert into halaqas (teacher_id, name, student_group, age_band_id, level_id, village_id, area_id, capacity, created_by)
  values (p_teacher, p_name, p_group, p_age_band, p_level, p_village, p_area, coalesce(p_capacity, 10), me()) returning id into hid;
  perform notify(p_teacher, 'halaqa_created', 'أُنشئت حلقتك: ' || p_name, 'حدّد موعدها ومكانها من التطبيق');
  return hid;
end $$;

select 'mixed kids halaqas ready' as result;
