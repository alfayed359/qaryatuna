-- القرآن يحفظ قريتنا — stars and honor board, weekly study plan, recorded recitations.

-- ── Stars (teacher → student) ──
create table public.student_stars (
  id bigserial primary key,
  student_id uuid not null references public.students(id) on delete cascade,
  stars smallint not null check (stars between 1 and 3),
  reason text not null check (length(trim(reason)) between 2 and 120),
  given_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);
create index on public.student_stars (student_id, created_at);

create or replace function public.give_stars(p_student uuid, p_stars smallint, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare s students;
begin
  if not is_teacher_of(p_student) then raise exception 'النجوم يعطيها محفّظ الطالب'; end if;
  if (select coalesce(sum(stars), 0) from student_stars
      where student_id = p_student and given_by = me() and created_at::date = current_date) + p_stars > 3 then
    raise exception 'الحد 3 نجوم للطالب في اليوم';
  end if;
  insert into student_stars (student_id, stars, reason, given_by) values (p_student, p_stars, trim(p_reason), me());
  select * into s from students where id = p_student;
  perform notify(s.guardian_id, 'stars', repeat('⭐', p_stars) || ' لـ' || s.full_name, trim(p_reason), jsonb_build_object('student_id', s.id));
end $$;

-- Points this month: each star = 3, each session attended = 1, every 10 new ayahs = 1.
create or replace function public.student_points(p_student uuid, p_month date) returns int
language sql stable security definer set search_path = public as $$
  select (select coalesce(sum(stars), 0) * 3 from student_stars
          where student_id = p_student and date_trunc('month', created_at) = date_trunc('month', p_month))::int
       + (select count(*) from attendance
          where student_id = p_student and status = 'present' and date_trunc('month', session_date) = date_trunc('month', p_month))::int
       + (select coalesce(sum(new_to - new_from + 1), 0) / 10 from weekly_reports
          where student_id = p_student and date_trunc('month', week_start) = date_trunc('month', p_month))::int
$$;

-- Who may see a village's board: its people, its supervisors, and teachers of its markaz.
create or replace function public.can_see_village(p_village int) returns boolean
language sql stable security definer set search_path = public as $$
  select supervises(p_village)
      or exists (select 1 from profiles where id = me() and village_id = p_village)
      or exists (select 1 from students where village_id = p_village and (guardian_id = me() or self_profile_id = me()))
      or (has_role('teacher') and markaz_of(p_village) in (select teacher_markazes(me())))
$$;

-- Top 10 of the month in a village. Only first name and halaqa are shown.
create or replace function public.honor_board(p_village int, p_month date default current_date)
returns table (rank int, student_name text, gender char, halaqa text, points int)
language sql stable security definer set search_path = public as $$
  select (row_number() over (order by x.points desc, x.name))::int, x.name, x.gender, x.halaqa, x.points
  from (select split_part(s.full_name, ' ', 1) || coalesce(' ' || nullif(split_part(s.full_name, ' ', 2), ''), '') as name,
               s.gender, h.name as halaqa, student_points(s.id, p_month) as points
        from students s
        join halaqa_students hs on hs.student_id = s.id and hs.left_at is null
        join halaqas h on h.id = hs.halaqa_id
        where h.village_id = p_village and s.status = 'active') x
  where can_see_village(p_village) and x.points > 0
  order by 1 limit 10
$$;

-- Villages of one markaz compared: average points per active student this month.
create or replace function public.villages_board(p_village int, p_month date default current_date)
returns table (village text, students int, avg_points numeric, is_mine boolean)
language sql stable security definer set search_path = public as $$
  select v.name, count(s.id)::int, round(avg(student_points(s.id, p_month)), 1), v.id = p_village
  from villages v
  join halaqas h on h.village_id = v.id
  join halaqa_students hs on hs.halaqa_id = h.id and hs.left_at is null
  join students s on s.id = hs.student_id and s.status = 'active'
  where v.markaz_id = markaz_of(p_village) and can_see_village(p_village)
  group by v.id, v.name
  order by 3 desc nulls last
$$;

-- ── Weekly study plan per student (set by his teacher) ──
create table public.study_plans (
  student_id uuid primary key references public.students(id) on delete cascade,
  new_per_week smallint not null check (new_per_week between 1 and 600),        -- ayahs
  revision_per_week smallint not null check (revision_per_week between 0 and 6236),
  direction text not null default 'backward' check (direction in ('backward','forward')),  -- من الناس إلى البقرة أو العكس
  set_by uuid not null references public.profiles(id),
  updated_at timestamptz not null default now()
);

create or replace function public.set_study_plan(p_student uuid, p_new smallint, p_revision smallint, p_direction text)
returns void language plpgsql security definer set search_path = public as $$
declare s students;
begin
  if not is_teacher_of(p_student) then raise exception 'الخطة يضعها محفّظ الطالب'; end if;
  insert into study_plans (student_id, new_per_week, revision_per_week, direction, set_by)
  values (p_student, p_new, p_revision, p_direction, me())
  on conflict (student_id) do update set new_per_week = excluded.new_per_week, revision_per_week = excluded.revision_per_week,
    direction = excluded.direction, set_by = me(), updated_at = now();
  select * into s from students where id = p_student;
  perform notify(s.guardian_id, 'study_plan', 'خطة حفظ جديدة لـ' || s.full_name,
                 'حفظ ' || p_new || ' آية ومراجعة ' || p_revision || ' آية أسبوعياً', jsonb_build_object('student_id', s.id));
end $$;

-- ── Recorded recitations (audio in Storage bucket "recitations", path <student_id>/<file>) ──
create table public.recitations (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  storage_path text not null unique,
  from_index smallint check (from_index between 1 and 6236),
  to_index smallint check (to_index between 1 and 6236),
  duration_sec int,
  note text,
  recorded_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  check ((from_index is null) = (to_index is null) and (from_index is null or from_index <= to_index))
);
create index on public.recitations (student_id, created_at desc);

-- Teacher records in the halaqa, or guardian records at home for the teacher to hear.
create or replace function public.can_record_for(p_student uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select is_teacher_of(p_student)
      or exists (select 1 from students where id = p_student and (guardian_id = me() or self_profile_id = me()))
$$;

create or replace function public.add_recitation(p_student uuid, p_path text, p_from smallint default null, p_to smallint default null,
  p_duration int default null, p_note text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare rid uuid; s students; t uuid;
begin
  if not can_record_for(p_student) then raise exception 'غير مسموح'; end if;
  if split_part(p_path, '/', 1) <> p_student::text then raise exception 'مسار الملف غير صحيح'; end if;
  insert into recitations (student_id, storage_path, from_index, to_index, duration_sec, note, recorded_by)
  values (p_student, p_path, p_from, p_to, p_duration, nullif(trim(p_note), ''), me()) returning id into rid;
  select * into s from students where id = p_student;
  if is_teacher_of(p_student) then
    perform notify(s.guardian_id, 'recitation', 'تسجيل تسميع جديد لـ' || s.full_name, 'اسمعه من ملف الطالب', jsonb_build_object('student_id', s.id));
  else
    select h.teacher_id into t from halaqa_students hs join halaqas h on h.id = hs.halaqa_id
    where hs.student_id = p_student and hs.left_at is null;
    if t is not null then
      perform notify(t, 'recitation', s.full_name || ' أرسل تسميعاً من البيت', 'اسمعه من ملف الطالب', jsonb_build_object('student_id', s.id));
    end if;
  end if;
  return rid;
end $$;

create or replace function public.delete_recitation(p_id uuid) returns text
language plpgsql security definer set search_path = public as $$
declare r recitations;
begin
  select * into r from recitations where id = p_id;
  if r.id is null or r.recorded_by <> me() then raise exception 'يحذف التسجيل من سجّله فقط'; end if;
  delete from recitations where id = p_id;
  return r.storage_path;   -- the app then removes the file
end $$;

-- ── Security ──
alter table public.student_stars enable row level security;
alter table public.study_plans enable row level security;
alter table public.recitations enable row level security;
revoke all on public.student_stars, public.study_plans, public.recitations from anon, authenticated;
grant select on public.student_stars, public.study_plans, public.recitations to authenticated;
revoke all on sequence public.student_stars_id_seq from anon, authenticated;
create policy visible on public.student_stars for select to authenticated using (can_see_student(student_id));
create policy visible on public.study_plans for select to authenticated using (can_see_student(student_id));
create policy visible on public.recitations for select to authenticated using (can_see_student(student_id));

revoke execute on function public.give_stars(uuid, smallint, text), public.student_points(uuid, date), public.can_see_village(int),
  public.honor_board(int, date), public.villages_board(int, date), public.set_study_plan(uuid, smallint, smallint, text),
  public.can_record_for(uuid), public.add_recitation(uuid, text, smallint, smallint, int, text), public.delete_recitation(uuid)
  from public, anon;
grant execute on function public.give_stars(uuid, smallint, text), public.honor_board(int, date), public.villages_board(int, date),
  public.set_study_plan(uuid, smallint, smallint, text), public.can_record_for(uuid),
  public.add_recitation(uuid, text, smallint, smallint, int, text), public.delete_recitation(uuid), public.student_points(uuid, date)
  to authenticated;
grant execute on all functions in schema public to service_role;
