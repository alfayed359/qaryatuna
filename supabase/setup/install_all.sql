-- القرآن يحفظ قريتنا — تركيب قاعدة البيانات كاملة (كل ملفات migrations بالترتيب)
-- Paste ALL of this into Supabase › SQL Editor and press Run.
-- ⚠ It first ERASES everything in the public schema (safe now: no real data yet).

drop schema if exists public cascade;
create schema public;
grant usage on schema public to postgres, anon, authenticated, service_role;
grant all on schema public to postgres, service_role;
alter default privileges in schema public grant all on tables to postgres, service_role;
alter default privileges in schema public grant all on sequences to postgres, service_role;
alter default privileges in schema public grant all on functions to postgres, service_role;







-- ═══════ 20261201000100_schema.sql ═══════
-- القرآن يحفظ قريتنا — Database schema (Supabase / PostgreSQL 15+)
-- Spec: Master Specification v0.2
-- All writes from the app go through the RPC functions in the next migration.
-- Tables are read-only to clients and protected by Row Level Security.

create extension if not exists pgcrypto;

-- ───────────── Places: governorate › markaz/city › village › area ─────────────
create table public.governorates (
  id smallserial primary key,
  name text not null unique
);

create table public.markazes (                 -- مركز أو مدينة
  id serial primary key,
  governorate_id smallint not null references public.governorates(id),
  name text not null check (length(trim(name)) between 2 and 60),
  unique (governorate_id, name)
);

create table public.villages (
  id serial primary key,
  markaz_id int not null references public.markazes(id),
  name text not null check (length(trim(name)) between 2 and 60),
  status text not null default 'active' check (status in ('active','closed')),
  created_at timestamptz not null default now(),
  unique (markaz_id, name)
);

create table public.areas (                    -- منطقة داخل القرية (اختيارية)
  id serial primary key,
  village_id int not null references public.villages(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 60),
  sort_order smallint not null default 0,
  unique (village_id, name)
);

-- ───────────── Lookups & settings ─────────────

create table public.age_bands (
  id smallserial primary key,
  name text not null unique,
  min_age smallint not null,
  max_age smallint not null,
  check (min_age <= max_age)
);

create table public.levels (
  id smallserial primary key,
  name text not null unique,
  -- level applies when approved juz-equivalent >= min_juz and < max_juz
  min_juz numeric(5,2) not null,
  max_juz numeric(5,2) not null,
  check (min_juz < max_juz)
);

create table public.mastery_levels (
  id smallserial primary key,
  name text not null unique,
  rank smallint not null unique  -- 1 = best
);

create table public.settings (
  id boolean primary key default true check (id),           -- single row
  female_teacher_min_age smallint not null default 14,      -- girls from this age and women: female teacher only
  male_teacher_min_age smallint not null default 14,        -- boys from this age and men: male teacher only (proposed in v0.2 §18)
  sessions_per_week_default smallint not null default 3,
  updated_at timestamptz not null default now()
);

-- ───────────── Quran reference (6236 ayahs) ─────────────
create table public.surahs (
  number smallint primary key check (number between 1 and 114),
  name text not null,
  ayah_count smallint not null,
  first_index smallint not null,
  last_index smallint not null
);

create table public.quran_ayahs (
  global_index smallint primary key check (global_index between 1 and 6236),
  surah smallint not null references public.surahs(number),
  ayah smallint not null,
  juz smallint not null check (juz between 1 and 30),
  unique (surah, ayah)
);
create index on public.quran_ayahs (juz);

create table public.juz (
  number smallint primary key check (number between 1 and 30),
  first_index smallint not null,
  last_index smallint not null,
  ayah_count smallint generated always as (last_index - first_index + 1) stored
);

-- ───────────── People ─────────────
-- A profile can exist before its owner ever signs in (created on behalf of a guardian
-- without a smartphone). It is linked to auth.users when its owner signs in with the e-mail
-- the supervisor recorded for it (or, later, with the same phone number by OTP).
-- Sign-in is by e-mail code; the phone is the contact number the user types in.
create table public.profiles (
  id uuid primary key default gen_random_uuid(),
  auth_user_id uuid unique references auth.users(id) on delete set null,
  full_name text not null check (length(trim(full_name)) between 2 and 80),
  phone text not null unique check (phone ~ '^\+201[0125][0-9]{8}$'),  -- Egyptian mobile, E.164 (contact number)
  email text unique check (email = lower(email) and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  gender char(1) not null check (gender in ('m','f')),
  birth_year smallint check (birth_year between 1920 and 2030),
  village_id int references public.villages(id),      -- null until the village is approved
  area_id int references public.areas(id),
  status text not null default 'active' check (status in ('active','pending_claim','disabled')),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);

create table public.user_roles (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  role text not null check (role in ('guardian','teacher','admin')),   -- admin = المدير العام
  granted_by uuid references public.profiles(id),
  granted_at timestamptz not null default now(),
  primary key (profile_id, role)
);

-- Supervisors are per village: one or more main supervisors and assistants.
create table public.village_supervisors (
  village_id int not null references public.villages(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  role text not null check (role in ('main','assistant')),
  granted_by uuid references public.profiles(id),
  granted_at timestamptz not null default now(),
  primary key (village_id, profile_id)
);
create index on public.village_supervisors (profile_id);

-- What an assistant may do in his village. A main supervisor can do everything there.
create table public.supervisor_permissions (
  village_id int not null references public.villages(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  permission text not null check (permission in
    ('decide_requests','register_on_behalf','view_reports','export','transfer_students','manage_halaqas','assess_teachers')),
  granted_by uuid references public.profiles(id),
  primary key (village_id, profile_id, permission)
);

-- Anyone may ask for his village to be added; the general manager (admin) approves.
create table public.village_requests (
  id uuid primary key default gen_random_uuid(),
  requested_by uuid not null references public.profiles(id),
  governorate_id smallint not null references public.governorates(id),
  markaz_name text not null check (length(trim(markaz_name)) between 2 and 60),
  village_name text not null check (length(trim(village_name)) between 2 and 60),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  village_id int references public.villages(id),
  decided_by uuid references public.profiles(id),
  decision_reason text,
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
create unique index one_pending_village_request on public.village_requests (requested_by) where status = 'pending';

-- ───────────── Students ─────────────
create table public.students (
  id uuid primary key default gen_random_uuid(),
  student_type text not null check (student_type in ('child','adult')),
  guardian_id uuid not null references public.profiles(id),    -- for an adult studying for himself: his own profile
  self_profile_id uuid references public.profiles(id),         -- set when the student is the account owner (adult)
  full_name text not null check (length(trim(full_name)) between 2 and 80),
  gender char(1) not null check (gender in ('m','f')),
  birth_year smallint not null check (birth_year between 1920 and 2030),
  village_id int not null references public.villages(id),
  area_id int references public.areas(id),
  status text not null default 'awaiting_assessment'
    check (status in ('awaiting_assessment','assessed','requested','active','stopped')),
  mastery_level_id smallint references public.mastery_levels(id),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  unique (self_profile_id)
);
create index on public.students (guardian_id);
create index on public.students (village_id);

-- Memorization as ayah ranges on the global index (1..6236).
-- kind = claimed (declared by guardian/applicant) or approved (after an assessment).
-- Approved ranges are never deleted: a new assessment supersedes the previous set.
create table public.memorization_ranges (
  id bigserial primary key,
  student_id uuid references public.students(id) on delete cascade,
  application_id uuid,                                  -- FK added below (teacher applicants' claims)
  teacher_id uuid references public.profiles(id),       -- a teacher's approved scope
  kind text not null check (kind in ('claimed','approved')),
  from_index smallint not null check (from_index between 1 and 6236),
  to_index smallint not null check (to_index between 1 and 6236),
  approved_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  superseded_at timestamptz,
  check (from_index <= to_index),
  check (num_nonnulls(student_id, application_id, teacher_id) = 1),
  check (kind = 'claimed' or approved_by is not null)
);
create index on public.memorization_ranges (student_id) where superseded_at is null;
create index on public.memorization_ranges (teacher_id) where superseded_at is null;

create table public.goals (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  description text not null,
  from_index smallint check (from_index between 1 and 6236),
  to_index smallint check (to_index between 1 and 6236),
  target_date date,
  progress smallint not null default 0 check (progress between 0 and 100),
  status text not null default 'active' check (status in ('active','achieved','replaced')),
  set_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);
create unique index goals_one_active on public.goals (student_id) where status = 'active';

-- ───────────── Teachers ─────────────
create table public.teacher_applications (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id),
  teacher_gender char(1) not null check (teacher_gender in ('m','f')),
  village_id int not null references public.villages(id),     -- the village whose supervisor tests him
  status text not null default 'pending' check (status in ('pending','scheduled','approved','retest','rejected')),
  created_at timestamptz not null default now()
);
create unique index one_open_application on public.teacher_applications (profile_id)
  where status in ('pending','scheduled','retest');
alter table public.memorization_ranges
  add foreign key (application_id) references public.teacher_applications(id) on delete cascade;

create table public.teacher_assessments (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.teacher_applications(id) on delete cascade,
  supervisor_id uuid not null references public.profiles(id),
  scheduled_at timestamptz,
  channel text not null default 'whatsapp',
  result text check (result in ('approved','retest','rejected')),
  notes text,
  assessed_at timestamptz,
  created_at timestamptz not null default now()
);

-- ───────────── Halaqas ─────────────
create table public.halaqas (
  id uuid primary key default gen_random_uuid(),
  teacher_id uuid not null unique references public.profiles(id),   -- one halaqa per teacher
  name text not null,
  student_group text not null check (student_group in ('boys','girls','men','women','kids')),  -- kids = boys and girls under 14
  age_band_id smallint not null references public.age_bands(id),
  level_id smallint not null references public.levels(id),
  village_id int not null references public.villages(id),   -- where the halaqa meets (teacher may live elsewhere)
  area_id int references public.areas(id),
  days smallint[] not null default '{}',        -- 0 = Saturday … 6 = Friday
  start_time time,
  duration_min smallint check (duration_min between 15 and 300),
  location_text text,
  capacity smallint not null default 10 check (capacity between 1 and 10),
  status text not null default 'active' check (status in ('active','closed')),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);

create table public.halaqa_students (
  id bigserial primary key,
  halaqa_id uuid not null references public.halaqas(id),
  student_id uuid not null references public.students(id) on delete cascade,
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  leave_reason text check (leave_reason in ('transfer','stopped','halaqa_closed','other')),
  added_by uuid references public.profiles(id)
);
create unique index one_active_halaqa_per_student on public.halaqa_students (student_id) where left_at is null;
create index on public.halaqa_students (halaqa_id) where left_at is null;

create table public.halaqa_requests (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  halaqa_id uuid not null references public.halaqas(id),
  requested_by uuid not null references public.profiles(id),
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  decided_by uuid references public.profiles(id),
  decision_reason text,
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
create unique index one_pending_request on public.halaqa_requests (student_id) where status = 'pending';

-- ───────────── Reports ─────────────
create table public.weekly_reports (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  teacher_id uuid not null references public.profiles(id),
  halaqa_id uuid not null references public.halaqas(id),
  week_start date not null check (extract(dow from week_start) = 6),  -- weeks start on Saturday
  attendance_count smallint not null check (attendance_count >= 0),
  sessions_count smallint not null check (sessions_count between 1 and 7),
  new_from smallint check (new_from between 1 and 6236),
  new_to smallint check (new_to between 1 and 6236),
  revision_from smallint check (revision_from between 1 and 6236),
  revision_to smallint check (revision_to between 1 and 6236),
  mastery_level_id smallint references public.mastery_levels(id),
  notes text,
  next_target text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (attendance_count <= sessions_count),
  check ((new_from is null) = (new_to is null) and (new_from is null or new_from <= new_to)),
  check ((revision_from is null) = (revision_to is null) and (revision_from is null or revision_from <= revision_to)),
  unique (student_id, week_start)
);

-- Every correction of a report keeps the previous version.
create table public.weekly_report_revisions (
  id bigserial primary key,
  report_id uuid not null references public.weekly_reports(id) on delete cascade,
  old_row jsonb not null,
  changed_by uuid references public.profiles(id),
  changed_at timestamptz not null default now()
);

-- ───────────── Notifications & audit ─────────────
create table public.notifications (
  id bigserial primary key,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  type text not null,
  title text not null,
  body text,
  data jsonb not null default '{}',
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index on public.notifications (profile_id, created_at desc);

create table public.device_tokens (
  token text primary key,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  platform text not null check (platform in ('android','ios','web')),
  updated_at timestamptz not null default now()
);

create table public.audit_logs (
  id bigserial primary key,
  actor_id uuid references public.profiles(id),
  action text not null,
  entity_type text not null,
  entity_id text,
  old_value jsonb,
  new_value jsonb,
  at timestamptz not null default now()
);
create index on public.audit_logs (entity_type, entity_id);

-- ═══════ 20261201000200_rules_and_rpc.sql ═══════
-- القرآن يحفظ قريتنا — business rules, triggers and app functions (RPC)
-- Every function that changes data checks the caller's role itself (security definer),
-- and the hard rules (capacity 10, gender/teacher rule, age band, level, teacher scope)
-- are enforced again by triggers, so no client can bypass them.

-- ───────────── Identity helpers ─────────────
create or replace function public.me() returns uuid
language sql stable security definer set search_path = public as $$
  select id from profiles where auth_user_id = auth.uid() and status = 'active'
$$;

create or replace function public.has_role(p_role text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from user_roles where profile_id = me() and role = p_role)
$$;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$ select has_role('admin') $$;

-- Main supervisor of this village (or the general manager).
create or replace function public.is_village_main(p_village int) returns boolean
language sql stable security definer set search_path = public as $$
  select has_role('admin') or exists (select 1 from village_supervisors
    where village_id = p_village and profile_id = me() and role = 'main')
$$;

-- Supervisor of any village (or the general manager).
create or replace function public.is_supervisor() returns boolean
language sql stable security definer set search_path = public as $$
  select has_role('admin') or exists (select 1 from village_supervisors where profile_id = me())
$$;

-- Supervisor (main or assistant) of this village, whatever his permissions.
create or replace function public.supervises(p_village int) returns boolean
language sql stable security definer set search_path = public as $$
  select has_role('admin') or exists (select 1 from village_supervisors where village_id = p_village and profile_id = me())
$$;

create or replace function public.markaz_of(p_village int) returns int
language sql stable security definer set search_path = public as $$ select markaz_id from villages where id = p_village $$;

-- Main supervisor: everything. Assistant: only the permissions granted to him.
-- Admin and the village's main supervisors: everything in the village.
-- Assistants: only the permissions granted to them in that village.
create or replace function public.can_sup(p_village int, p_perm text) returns boolean
language sql stable security definer set search_path = public as $$
  select is_village_main(p_village)
      or exists (select 1 from village_supervisors vs
                 join supervisor_permissions sp on sp.village_id = vs.village_id and sp.profile_id = vs.profile_id
                 where vs.village_id = p_village and vs.profile_id = me() and vs.role = 'assistant' and sp.permission = p_perm)
$$;

-- ───────────── Student helpers ─────────────
create or replace function public.student_age(p_birth_year smallint) returns int
language sql stable as $$ select extract(year from current_date)::int - p_birth_year $$;

create or replace function public.student_group(s public.students) returns text
language sql stable as $$
  select case when student_age(s.birth_year) >= 18
              then case s.gender when 'm' then 'men' else 'women' end
              else case s.gender when 'm' then 'boys' else 'girls' end end
$$;

-- Juz-equivalent of a set of ranges: sum over each juz of (covered ayahs / ayahs in that juz).
create or replace function public.approved_juz(p_student uuid) returns numeric
language sql stable security definer set search_path = public as $$
  with cov as (
    select qa.juz, count(distinct qa.global_index) as n
    from quran_ayahs qa
    join memorization_ranges r on qa.global_index between r.from_index and r.to_index
    where r.student_id = p_student and r.kind = 'approved' and r.superseded_at is null
    group by qa.juz)
  select coalesce(round(sum(cov.n::numeric / j.ayah_count), 2), 0)
  from cov join juz j on j.number = cov.juz
$$;

create or replace function public.claimed_juz(p_student uuid) returns numeric
language sql stable security definer set search_path = public as $$
  with cov as (
    select qa.juz, count(distinct qa.global_index) as n
    from quran_ayahs qa
    join memorization_ranges r on qa.global_index between r.from_index and r.to_index
    where r.student_id = p_student and r.kind = 'claimed' and r.superseded_at is null
    group by qa.juz)
  select coalesce(round(sum(cov.n::numeric / j.ayah_count), 2), 0)
  from cov join juz j on j.number = cov.juz
$$;

create or replace function public.student_level_id(p_student uuid) returns smallint
language sql stable security definer set search_path = public as $$
  select l.id from levels l
  where exists (select 1 from memorization_ranges r
                where r.student_id = p_student and r.kind = 'approved' and r.superseded_at is null)
    and approved_juz(p_student) >= l.min_juz and approved_juz(p_student) < l.max_juz
  order by l.min_juz limit 1
$$;

-- Female/male teacher rule (v0.2 §9.2): girls from the configured age and women only with a
-- female teacher; boys from the configured age and men only with a male teacher; younger
-- children with either.
create or replace function public.teacher_allowed_for(p_teacher uuid, p_student uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select case
    when s.gender = 'f' and student_age(s.birth_year) >= st.female_teacher_min_age then t.gender = 'f'
    when s.gender = 'm' and student_age(s.birth_year) >= st.male_teacher_min_age then t.gender = 'm'
    else true end
  from students s, profiles t, settings st
  where s.id = p_student and t.id = p_teacher
$$;

-- True when every ayah in [f, t] lies inside the teacher's approved scope.
create or replace function public.teacher_covers(p_teacher uuid, p_from int, p_to int) returns boolean
language sql stable security definer set search_path = public as $$
  select not exists (
    select 1 from generate_series(p_from, p_to) g
    where not exists (select 1 from memorization_ranges r
                      where r.teacher_id = p_teacher and r.kind = 'approved' and r.superseded_at is null
                        and g between r.from_index and r.to_index))
$$;

-- Every reason a student may not join a halaqa (empty array = allowed).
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

create or replace function public.is_teacher_of(p_student uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from halaqa_students hs join halaqas h on h.id = hs.halaqa_id
                 where hs.student_id = p_student and hs.left_at is null and h.teacher_id = me())
$$;

-- Markazes where a teacher works: where he lives and where his halaqa meets.
create or replace function public.teacher_markazes(p_teacher uuid) returns setof int
language sql stable security definer set search_path = public as $$
  select markaz_of(village_id) from profiles where id = p_teacher and village_id is not null
  union select markaz_of(village_id) from halaqas where teacher_id = p_teacher
$$;

create or replace function public.can_see_student(p_student uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from students s where s.id = p_student and (
      s.guardian_id = me() or s.self_profile_id = me()
      or supervises(s.village_id)
      or is_teacher_of(s.id)
      -- supervisor of the village where the student's halaqa meets
      or exists (select 1 from halaqa_students hs join halaqas h on h.id = hs.halaqa_id
                 where hs.student_id = s.id and hs.left_at is null and supervises(h.village_id))
      -- teachers see students waiting for an in-person assessment in their markaz, if allowed to teach them
      or (s.status = 'awaiting_assessment' and has_role('teacher')
          and markaz_of(s.village_id) in (select teacher_markazes(me())) and teacher_allowed_for(me(), s.id))))
$$;

-- ───────────── Range input ─────────────
-- Ranges arrive as JSON: [{"f": 5673, "t": 6236}, ...]
create or replace function public.parse_ranges(p jsonb) returns table (f smallint, t smallint)
language plpgsql immutable as $$
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) = 0 then
    raise exception 'أضف نطاقاً واحداً على الأقل' using errcode = 'P0001';
  end if;
  if exists (select 1 from jsonb_to_recordset(p) as x(f int, t int)
             where x.f is null or x.t is null or x.f < 1 or x.t > 6236 or x.f > x.t) then
    raise exception 'نطاق آيات غير صحيح' using errcode = 'P0001';
  end if;
  return query select x.f::smallint, x.t::smallint from jsonb_to_recordset(p) as x(f int, t int);
end $$;

-- ───────────── Notifications & audit ─────────────
create or replace function public.notify(p_to uuid, p_type text, p_title text, p_body text default null, p_data jsonb default '{}')
returns void language sql security definer set search_path = public as $$
  insert into notifications (profile_id, type, title, body, data) values (p_to, p_type, p_title, p_body, p_data)
$$;

create or replace function public.notify_supervisors(p_village int, p_perm text, p_type text, p_title text, p_body text default null, p_data jsonb default '{}')
returns void language sql security definer set search_path = public as $$
  insert into notifications (profile_id, type, title, body, data)
  select distinct vs.profile_id, p_type, p_title, p_body, p_data from village_supervisors vs
  where vs.village_id = p_village and (vs.role = 'main' or exists
        (select 1 from supervisor_permissions sp where sp.village_id = vs.village_id and sp.profile_id = vs.profile_id and sp.permission = p_perm))
$$;

create or replace function public.notify_admins(p_type text, p_title text, p_body text default null, p_data jsonb default '{}')
returns void language sql security definer set search_path = public as $$
  insert into notifications (profile_id, type, title, body, data)
  select profile_id, p_type, p_title, p_body, p_data from user_roles where role = 'admin'
$$;

create or replace function public.audit_row() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (me(), lower(tg_op), tg_table_name,
          coalesce((case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end) ->> 'id',
                   (case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end) ->> 'profile_id'),
          case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) end,
          case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) end);
  return coalesce(new, old);
end $$;

create trigger audit after insert or update or delete on public.halaqa_students for each row execute function audit_row();
create trigger audit after insert or update on public.halaqa_requests for each row execute function audit_row();
create trigger audit after insert or update on public.teacher_assessments for each row execute function audit_row();
create trigger audit after insert or update or delete on public.user_roles for each row execute function audit_row();
create trigger audit after insert or update or delete on public.supervisor_permissions for each row execute function audit_row();
create trigger audit after insert or update or delete on public.village_supervisors for each row execute function audit_row();
create trigger audit after insert or update on public.village_requests for each row execute function audit_row();
create trigger audit after insert or update on public.villages for each row execute function audit_row();
create trigger audit after update on public.settings for each row execute function audit_row();
create trigger audit after insert or update on public.halaqas for each row execute function audit_row();
create trigger audit after update of status, mastery_level_id on public.students for each row execute function audit_row();
create trigger audit after insert or update on public.memorization_ranges for each row
  when (new.kind = 'approved') execute function audit_row();
create trigger audit after insert or update on public.profiles for each row
  when (new.status = 'pending_claim' or new.created_by is not null) execute function audit_row();

-- ───────────── Enforcement triggers ─────────────
-- Capacity, group, teacher rule, age band and level are checked under a row lock on the halaqa,
-- so two approvals at the same moment cannot both take the 10th seat.
create or replace function public.enforce_halaqa_join() returns trigger
language plpgsql security definer set search_path = public as $$
declare errs text[];
begin
  if new.left_at is not null then return new; end if;
  perform 1 from halaqas where id = new.halaqa_id for update;
  errs := eligibility_errors(new.student_id, new.halaqa_id);
  if array_length(errs, 1) > 0 then
    raise exception '%', array_to_string(errs, '، ') using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger enforce_join before insert on public.halaqa_students for each row execute function enforce_halaqa_join();

create or replace function public.sync_student_status() returns trigger
language plpgsql security definer set search_path = public as $$
declare sid uuid := coalesce(new.student_id, old.student_id);
begin
  update students s set status = case
      when exists (select 1 from halaqa_students hs where hs.student_id = sid and hs.left_at is null) then 'active'
      when s.status = 'stopped' then 'stopped'
      when exists (select 1 from halaqa_requests q where q.student_id = sid and q.status = 'pending') then 'requested'
      when student_level_id(sid) is not null then 'assessed'
      else 'awaiting_assessment' end
  where s.id = sid;
  return null;
end $$;
create trigger sync_status after insert or update on public.halaqa_students for each row execute function sync_student_status();
create trigger sync_status after insert or update on public.halaqa_requests for each row execute function sync_student_status();

-- A student's memorization may only be approved by the main supervisor, or by a teacher whose
-- own approved scope covers it and who is allowed to teach this student.
create or replace function public.enforce_approval() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind <> 'approved' or new.student_id is null then return new; end if;
  if exists (select 1 from user_roles where profile_id = new.approved_by and role = 'admin')
     or exists (select 1 from village_supervisors vs join students st on st.village_id = vs.village_id
                where st.id = new.student_id and vs.profile_id = new.approved_by and vs.role = 'main') then
    return new;
  end if;
  if not exists (select 1 from user_roles where profile_id = new.approved_by and role = 'teacher') then
    raise exception 'الاعتماد للمحفّظين المعتمدين والمشرف الرئيسي فقط' using errcode = 'P0001';
  end if;
  if not teacher_allowed_for(new.approved_by, new.student_id) then
    raise exception 'قاعدة المحفّظ تمنعك من تقييم هذا الطالب' using errcode = 'P0001';
  end if;
  if not teacher_covers(new.approved_by, new.from_index, new.to_index) then
    raise exception 'هذا الحفظ خارج نطاق اعتمادك، ولا يمكنك اعتماده' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger enforce_approval before insert on public.memorization_ranges for each row execute function enforce_approval();

create or replace function public.keep_report_revision() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into weekly_report_revisions (report_id, old_row, changed_by) values (old.id, to_jsonb(old), me());
  new.updated_at := now();
  return new;
end $$;
create trigger keep_revision before update on public.weekly_reports for each row execute function keep_report_revision();

-- ═════════════ App functions (called from Flutter with supabase.rpc) ═════════════

-- Normalises an Egyptian mobile typed in any common form to +201XXXXXXXXX (null if invalid).
create or replace function public.egypt_phone(p text) returns text
language sql immutable as $$
  select case when d ~ '^1[0125][0-9]{8}$' then '+20' || d end
  from (select regexp_replace(regexp_replace(coalesce(p, ''), '\D', '', 'g'), '^(0020|20|0)', '') as d) x
$$;

-- After sign-in: link a profile created on behalf of this e-mail (or phone), if any. Returns my profile id or null.
create or replace function public.link_my_profile() returns uuid
language plpgsql security definer set search_path = public as $$
declare em text; ph text; pid uuid;
begin
  select lower(email), case when phone is not null and phone <> '' then '+' || ltrim(phone, '+') end into em, ph
  from auth.users where id = auth.uid();
  if em is null and ph is null then raise exception 'سجّل الدخول أولاً'; end if;
  select id into pid from profiles where auth_user_id = auth.uid();
  if pid is not null then return pid; end if;
  update profiles set auth_user_id = auth.uid(), status = 'active', email = coalesce(email, em)
  where status = 'pending_claim' and auth_user_id is null
    and ((em is not null and email = em) or (ph is not null and phone = ph))
  returning id into pid;
  return pid;
end $$;

-- p_village may be null when the user's village is not in the list yet (he then calls request_village).
create or replace function public.create_my_profile(p_full_name text, p_phone text, p_gender char, p_village int,
  p_area int default null, p_birth_year smallint default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare em text; ph text; pid uuid;
begin
  pid := link_my_profile();
  if pid is not null then return pid; end if;
  ph := egypt_phone(p_phone);
  if ph is null then raise exception 'اكتب رقم موبايل مصري صحيح من 11 رقم'; end if;
  if exists (select 1 from profiles where phone = ph) then
    raise exception 'هذا الرقم مسجل بالفعل. لو المشرف أو المحفّظ سجّلك قبل كده، اطلب منه يضيف إيميلك لحسابك';
  end if;
  if p_village is not null and not exists (select 1 from villages where id = p_village and status = 'active') then
    raise exception 'القرية غير متاحة';
  end if;
  if p_area is not null and not exists (select 1 from areas where id = p_area and village_id = p_village) then
    raise exception 'المنطقة ليست في هذه القرية';
  end if;
  select lower(email) into em from auth.users where id = auth.uid();
  insert into profiles (auth_user_id, full_name, phone, email, gender, village_id, area_id, birth_year)
  values (auth.uid(), trim(p_full_name), ph, em, p_gender, p_village, p_area, p_birth_year) returning id into pid;
  insert into user_roles (profile_id, role) values (pid, 'guardian');
  return pid;
end $$;

-- Supervisor/teacher adds the e-mail of someone they registered on behalf, so he can sign in and take over the account.
create or replace function public.set_claim_email(p_phone text, p_email text) returns void
language plpgsql security definer set search_path = public as $$
declare p profiles; em text := lower(trim(p_email));
begin
  select * into p from profiles where phone = egypt_phone(p_phone);
  if p.id is null or p.status <> 'pending_claim' then raise exception 'لا يوجد حساب بانتظار التفعيل بهذا الرقم'; end if;
  if not (can_sup(p.village_id, 'register_on_behalf') or p.created_by = me()) then raise exception 'غير مسموح'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'إيميل غير صحيح'; end if;
  if exists (select 1 from profiles where email = em and id <> p.id) then raise exception 'هذا الإيميل مسجل لحساب آخر'; end if;
  update profiles set email = em where id = p.id;
end $$;

create or replace function public.set_my_place(p_village int, p_area int default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from villages where id = p_village and status = 'active') then raise exception 'القرية غير متاحة'; end if;
  if p_area is not null and not exists (select 1 from areas where id = p_area and village_id = p_village) then
    raise exception 'المنطقة ليست في هذه القرية';
  end if;
  update profiles set village_id = p_village, area_id = p_area where id = me();
end $$;

-- ── Villages ──
create or replace function public.request_village(p_governorate smallint, p_markaz text, p_village text) returns uuid
language plpgsql security definer set search_path = public as $$
declare rid uuid; nm text;
begin
  if me() is null then raise exception 'سجّل الدخول أولاً'; end if;
  if exists (select 1 from village_requests where requested_by = me() and status = 'pending') then
    raise exception 'لديك طلب قيد المراجعة بالفعل';
  end if;
  if exists (select 1 from villages v join markazes m on m.id = v.markaz_id
             where m.governorate_id = p_governorate and m.name = trim(p_markaz) and v.name = trim(p_village)) then
    raise exception 'القرية موجودة بالفعل، اخترها من القائمة';
  end if;
  insert into village_requests (requested_by, governorate_id, markaz_name, village_name)
  values (me(), p_governorate, trim(p_markaz), trim(p_village)) returning id into rid;
  select full_name into nm from profiles where id = me();
  perform notify_admins('village_request', 'طلب إضافة قرية: ' || trim(p_village), nm || ' • ' || trim(p_markaz), jsonb_build_object('request_id', rid));
  return rid;
end $$;

-- Approve: create (or reuse) the markaz and the village, make the requester its main supervisor.
create or replace function public.decide_village_request(p_request uuid, p_approve boolean, p_reason text default null) returns int
language plpgsql security definer set search_path = public as $$
declare q village_requests; mid int; vid int;
begin
  if not is_admin() then raise exception 'للمدير العام فقط'; end if;
  select * into q from village_requests where id = p_request for update;
  if q.status <> 'pending' then raise exception 'تم البت في هذا الطلب'; end if;
  if not p_approve then
    update village_requests set status = 'rejected', decided_by = me(), decided_at = now(), decision_reason = p_reason where id = q.id;
    perform notify(q.requested_by, 'village_rejected', 'لم تتم الموافقة على إضافة ' || q.village_name, p_reason);
    return null;
  end if;
  insert into markazes (governorate_id, name) values (q.governorate_id, q.markaz_name)
  on conflict (governorate_id, name) do update set name = excluded.name returning id into mid;
  insert into villages (markaz_id, name) values (mid, q.village_name)
  on conflict (markaz_id, name) do update set status = 'active' returning id into vid;
  insert into village_supervisors (village_id, profile_id, role, granted_by) values (vid, q.requested_by, 'main', me())
  on conflict (village_id, profile_id) do update set role = 'main';
  update profiles set village_id = coalesce(village_id, vid) where id = q.requested_by;
  update village_requests set status = 'approved', village_id = vid, decided_by = me(), decided_at = now() where id = q.id;
  perform notify(q.requested_by, 'village_approved', 'تمت إضافة قرية ' || q.village_name,
                 'أنت الآن مشرفها الرئيسي. أضف مناطق القرية وابدأ باعتماد المحفّظين.');
  return vid;
end $$;

-- Admin adds a village directly (no request).
create or replace function public.add_village(p_governorate smallint, p_markaz text, p_village text) returns int
language plpgsql security definer set search_path = public as $$
declare mid int; vid int;
begin
  if not is_admin() then raise exception 'للمدير العام فقط'; end if;
  insert into markazes (governorate_id, name) values (p_governorate, trim(p_markaz))
  on conflict (governorate_id, name) do update set name = excluded.name returning id into mid;
  insert into villages (markaz_id, name) values (mid, trim(p_village))
  on conflict (markaz_id, name) do update set status = 'active' returning id into vid;
  return vid;
end $$;

create or replace function public.add_area(p_village int, p_name text) returns int
language plpgsql security definer set search_path = public as $$
declare aid int;
begin
  if not is_village_main(p_village) then raise exception 'للمشرف الرئيسي للقرية فقط'; end if;
  insert into areas (village_id, name, sort_order)
  values (p_village, trim(p_name), coalesce((select max(sort_order) + 1 from areas where village_id = p_village), 1))
  returning id into aid;
  return aid;
end $$;

-- Main supervisor (or admin) sets someone as main/assistant supervisor of the village, by phone number.
create or replace function public.set_village_supervisor(p_village int, p_phone text, p_role text, p_permissions text[] default '{}')
returns void language plpgsql security definer set search_path = public as $$
declare pid uuid; ph text;
begin
  if not is_village_main(p_village) then raise exception 'للمشرف الرئيسي للقرية فقط'; end if;
  if p_role not in ('main','assistant','none') then raise exception 'دور غير صحيح'; end if;
  ph := egypt_phone(p_phone);
  select id into pid from profiles where phone = ph;
  if pid is null then raise exception 'لا يوجد حساب بهذا الرقم. يجب أن يسجّل صاحبه في التطبيق أولاً'; end if;
  delete from supervisor_permissions where village_id = p_village and profile_id = pid;
  if p_role = 'none' then
    delete from village_supervisors where village_id = p_village and profile_id = pid;
    return;
  end if;
  insert into village_supervisors (village_id, profile_id, role, granted_by) values (p_village, pid, p_role, me())
  on conflict (village_id, profile_id) do update set role = excluded.role, granted_by = me(), granted_at = now();
  if p_role = 'assistant' then
    insert into supervisor_permissions (village_id, profile_id, permission, granted_by)
    select p_village, pid, unnest(p_permissions), me();
  end if;
  perform notify(pid, 'supervisor_role', 'أصبحت ' || case p_role when 'main' then 'مشرفاً رئيسياً' else 'مشرفاً مساعداً' end
                 || ' لقرية ' || (select name from villages where id = p_village));
end $$;

-- Guardian adds a child, or himself as an adult student (p_self = true).
-- Guardian adds a child, or himself as an adult student (p_self = true). The student belongs to the guardian's village.
create or replace function public.add_student(p_full_name text, p_gender char, p_birth_year smallint, p_claimed jsonb, p_self boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare g profiles; sid uuid;
begin
  select * into g from profiles where id = me();
  if g.id is null then raise exception 'سجّل الدخول أولاً'; end if;
  if g.village_id is null then raise exception 'اختر قريتك أولاً من حسابك'; end if;
  if p_self then
    if g.birth_year is null then raise exception 'أضف سنة ميلادك في حسابك أولاً'; end if;
    insert into students (student_type, guardian_id, self_profile_id, full_name, gender, birth_year, village_id, area_id, created_by)
    values ('adult', g.id, g.id, g.full_name, g.gender, g.birth_year, g.village_id, g.area_id, g.id) returning id into sid;
  else
    insert into students (student_type, guardian_id, full_name, gender, birth_year, village_id, area_id, created_by)
    values (case when student_age(p_birth_year) >= 18 then 'adult' else 'child' end,
            g.id, trim(p_full_name), p_gender, p_birth_year, g.village_id, g.area_id, g.id) returning id into sid;
  end if;
  insert into memorization_ranges (student_id, kind, from_index, to_index)
  select sid, 'claimed', f, t from parse_ranges(p_claimed);
  insert into user_roles (profile_id, role) values (g.id, 'guardian') on conflict do nothing;
  return sid;
end $$;

create or replace function public.update_claimed(p_student uuid, p_claimed jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from students where id = p_student and (guardian_id = me() or self_profile_id = me())) then
    raise exception 'غير مسموح';
  end if;
  update memorization_ranges set superseded_at = now()
  where student_id = p_student and kind = 'claimed' and superseded_at is null;
  insert into memorization_ranges (student_id, kind, from_index, to_index)
  select p_student, 'claimed', f, t from parse_ranges(p_claimed);
end $$;

-- ── Teacher applications ──
create or replace function public.apply_as_teacher(p_gender char, p_claimed jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare aid uuid; p profiles;
begin
  select * into p from profiles where id = me();
  if p.id is null then raise exception 'سجّل الدخول أولاً'; end if;
  if p.village_id is null then raise exception 'اختر قريتك أولاً من حسابك'; end if;
  if has_role('teacher') then raise exception 'أنت محفّظ معتمد بالفعل'; end if;
  insert into teacher_applications (profile_id, teacher_gender, village_id) values (p.id, p_gender, p.village_id) returning id into aid;
  insert into memorization_ranges (application_id, kind, from_index, to_index)
  select aid, 'claimed', f, t from parse_ranges(p_claimed);
  perform notify_supervisors(p.village_id, 'assess_teachers', 'teacher_application', 'طلب تحفيظ جديد', p.full_name, jsonb_build_object('application_id', aid));
  return aid;
end $$;

create or replace function public.schedule_teacher_test(p_application uuid, p_at timestamptz) returns void
language plpgsql security definer set search_path = public as $$
declare a teacher_applications;
begin
  select * into a from teacher_applications where id = p_application for update;
  if not can_sup(a.village_id, 'assess_teachers') then raise exception 'غير مسموح'; end if;
  if a.status not in ('pending','scheduled','retest') then raise exception 'الطلب مغلق'; end if;
  insert into teacher_assessments (application_id, supervisor_id, scheduled_at) values (a.id, me(), p_at);
  update teacher_applications set status = 'scheduled' where id = a.id;
  perform notify(a.profile_id, 'teacher_test_scheduled', 'تم تحديد موعد اختبارك',
                 'الاختبار مكالمة واتساب في ' || to_char(p_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'),
                 jsonb_build_object('application_id', a.id, 'at', p_at));
end $$;

create or replace function public.record_teacher_result(p_application uuid, p_result text, p_scope jsonb, p_notes text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a teacher_applications;
begin
  if p_result not in ('approved','retest','rejected') then raise exception 'نتيجة غير صحيحة'; end if;
  select * into a from teacher_applications where id = p_application for update;
  if not can_sup(a.village_id, 'assess_teachers') then raise exception 'غير مسموح'; end if;
  if a.status not in ('pending','scheduled','retest') then raise exception 'الطلب مغلق'; end if;
  update teacher_assessments set result = p_result, notes = p_notes, assessed_at = now()
  where id = (select id from teacher_assessments where application_id = a.id order by created_at desc limit 1);
  if not found then
    insert into teacher_assessments (application_id, supervisor_id, result, notes, assessed_at)
    values (a.id, me(), p_result, p_notes, now());
  end if;
  update teacher_applications set status = p_result where id = a.id;
  if p_result = 'approved' then
    update profiles set gender = a.teacher_gender where id = a.profile_id;
    insert into user_roles (profile_id, role, granted_by) values (a.profile_id, 'teacher', me()) on conflict do nothing;
    update memorization_ranges set superseded_at = now() where teacher_id = a.profile_id and superseded_at is null;
    insert into memorization_ranges (teacher_id, kind, from_index, to_index, approved_by)
    select a.profile_id, 'approved', f, t, me() from parse_ranges(p_scope);
    perform notify(a.profile_id, 'teacher_approved', 'تم اعتمادك محفّظاً', 'يمكنك الآن إدارة حلقتك');
  elsif p_result = 'retest' then
    perform notify(a.profile_id, 'teacher_retest', 'نتيجة الاختبار: يحتاج إعادة اختبار', p_notes);
  else
    perform notify(a.profile_id, 'teacher_rejected', 'نتيجة الاختبار: غير معتمد', p_notes);
  end if;
end $$;

-- ── Halaqas ──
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

create or replace function public.update_my_halaqa_schedule(p_days smallint[], p_start time, p_duration smallint, p_location text)
returns void language plpgsql security definer set search_path = public as $$
declare h halaqas;
begin
  select * into h from halaqas where teacher_id = me();
  if h.id is null then raise exception 'ليس لديك حلقة'; end if;
  if exists (select 1 from unnest(p_days) d where d < 0 or d > 6) then raise exception 'أيام غير صحيحة'; end if;
  update halaqas set days = p_days, start_time = p_start, duration_min = p_duration, location_text = trim(p_location)
  where id = h.id;
  insert into notifications (profile_id, type, title, body, data)
  select distinct s.guardian_id, 'halaqa_schedule', 'تغيّر موعد أو مكان ' || h.name, trim(p_location), jsonb_build_object('halaqa_id', h.id)
  from halaqa_students hs join students s on s.id = hs.student_id
  where hs.halaqa_id = h.id and hs.left_at is null;
end $$;

-- ── In-person assessment of a student ──
create or replace function public.record_assessment(p_student uuid, p_approved jsonb, p_mastery smallint,
  p_goal text default null, p_goal_date date default null, p_goal_from smallint default null, p_goal_to smallint default null)
returns void language plpgsql security definer set search_path = public as $$
declare s students;
begin
  select * into s from students where id = p_student;
  if s.id is null then raise exception 'الطالب غير موجود'; end if;
  if not (is_village_main(s.village_id) or (has_role('teacher') and (is_teacher_of(s.id)
          or (s.status in ('awaiting_assessment','assessed') and teacher_allowed_for(me(), s.id)
              and markaz_of(s.village_id) in (select teacher_markazes(me())))))) then
    raise exception 'غير مسموح لك بتقييم هذا الطالب';
  end if;
  update memorization_ranges set superseded_at = now()
  where student_id = s.id and kind = 'approved' and superseded_at is null;
  insert into memorization_ranges (student_id, kind, from_index, to_index, approved_by)
  select s.id, 'approved', f, t, me() from parse_ranges(p_approved);   -- enforce_approval checks scope
  update students set mastery_level_id = p_mastery,
         status = case when status in ('active','requested','stopped') then status else 'assessed' end
  where id = s.id;
  if p_goal is not null and length(trim(p_goal)) > 0 then
    update goals set status = 'replaced' where student_id = s.id and status = 'active';
    insert into goals (student_id, description, from_index, to_index, target_date, set_by)
    values (s.id, trim(p_goal), p_goal_from, p_goal_to, p_goal_date, me());
  end if;
  perform notify(s.guardian_id, 'assessment', 'تم اعتماد حفظ ' || s.full_name,
                 approved_juz(s.id) || ' جزء معتمد', jsonb_build_object('student_id', s.id));
end $$;

-- ── Joining a halaqa ──
create or replace function public.request_halaqa(p_student uuid, p_halaqa uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare s students; errs text[]; rid uuid;
begin
  select * into s from students where id = p_student;
  if s.id is null or not (s.guardian_id = me() or s.self_profile_id = me()) then raise exception 'غير مسموح'; end if;
  if s.status = 'active' then raise exception 'الطالب في حلقة بالفعل، والنقل عن طريق المشرف'; end if;
  if exists (select 1 from halaqa_requests where student_id = s.id and status = 'pending') then
    raise exception 'يوجد طلب قيد المراجعة لهذا الطالب'; end if;
  errs := eligibility_errors(s.id, p_halaqa);
  if array_length(errs, 1) > 0 then raise exception '%', array_to_string(errs, '، ') using errcode = 'P0001'; end if;
  insert into halaqa_requests (student_id, halaqa_id, requested_by) values (s.id, p_halaqa, me()) returning id into rid;
  perform notify_supervisors((select village_id from halaqas where id = p_halaqa), 'decide_requests', 'halaqa_request',
                             'طلب انضمام جديد', s.full_name, jsonb_build_object('request_id', rid));
  return rid;
end $$;

create or replace function public.cancel_request(p_request uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update halaqa_requests q set status = 'cancelled', decided_at = now()
  where q.id = p_request and q.status = 'pending'
    and exists (select 1 from students s where s.id = q.student_id and (s.guardian_id = me() or s.self_profile_id = me()));
  if not found then raise exception 'لا يمكن إلغاء هذا الطلب'; end if;
end $$;

-- The seat is taken only here, at approval (v0.2 §9.3).
create or replace function public.decide_request(p_request uuid, p_approve boolean, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare q halaqa_requests; s students; h halaqas;
begin
  select * into q from halaqa_requests where id = p_request for update;
  if q.status <> 'pending' then raise exception 'تم البت في هذا الطلب'; end if;
  select * into s from students where id = q.student_id;
  select * into h from halaqas where id = q.halaqa_id;
  if not can_sup(h.village_id, 'decide_requests') then raise exception 'غير مسموح'; end if;
  if p_approve then
    insert into halaqa_students (halaqa_id, student_id, added_by) values (h.id, s.id, me());  -- may raise (full, rules)
    update halaqa_requests set status = 'approved', decided_by = me(), decided_at = now() where id = q.id;
    perform notify(q.requested_by, 'request_approved', 'تمت الموافقة على انضمام ' || s.full_name, h.name, jsonb_build_object('student_id', s.id));
    perform notify(h.teacher_id, 'new_student', 'طالب جديد في حلقتك', s.full_name, jsonb_build_object('student_id', s.id));
  else
    update halaqa_requests set status = 'rejected', decided_by = me(), decided_at = now(),
           decision_reason = coalesce(nullif(trim(p_reason), ''), 'يرجى اختيار حلقة أخرى') where id = q.id;
    perform notify(q.requested_by, 'request_rejected', 'لم تتم الموافقة على طلب ' || s.full_name,
                   coalesce(nullif(trim(p_reason), ''), 'يرجى اختيار حلقة أخرى'), jsonb_build_object('student_id', s.id));
  end if;
end $$;

-- Transfer: allowed to a supervisor of the target village who also supervises the student's current halaqa village
-- (or the student's own village); the target must pass every rule (markaz, group, teacher, age, level, seats).
create or replace function public.transfer_student(p_student uuid, p_to uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare s students; h halaqas; cur int;
begin
  select * into s from students where id = p_student;
  select * into h from halaqas where id = p_to;
  select hh.village_id into cur from halaqa_students hs join halaqas hh on hh.id = hs.halaqa_id
  where hs.student_id = s.id and hs.left_at is null;
  if not (can_sup(h.village_id, 'transfer_students')
          and (can_sup(coalesce(cur, s.village_id), 'transfer_students') or can_sup(s.village_id, 'transfer_students'))) then
    raise exception 'النقل للمشرف فقط';
  end if;
  update halaqa_students set left_at = now(), leave_reason = 'transfer'
  where student_id = s.id and left_at is null;
  insert into halaqa_students (halaqa_id, student_id, added_by) values (h.id, s.id, me());   -- enforce_join checks
  perform notify(s.guardian_id, 'transfer', 'تم نقل ' || s.full_name || ' إلى ' || h.name, p_reason, jsonb_build_object('student_id', s.id));
  perform notify(h.teacher_id, 'new_student', 'طالب منقول إلى حلقتك', s.full_name, jsonb_build_object('student_id', s.id));
end $$;

create or replace function public.stop_student(p_student uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_village_main((select village_id from students where id = p_student)) then raise exception 'غير مسموح'; end if;
  update halaqa_students set left_at = now(), leave_reason = 'stopped' where student_id = p_student and left_at is null;
  update students set status = 'stopped' where id = p_student;
end $$;

-- ── Weekly report (teacher of the student's current halaqa) ──
create or replace function public.submit_weekly_report(p_student uuid, p_week_start date, p_attendance smallint, p_sessions smallint,
  p_new_from smallint, p_new_to smallint, p_rev_from smallint, p_rev_to smallint, p_mastery smallint,
  p_notes text default null, p_next text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare hid uuid; rid uuid; s students;
begin
  select hs.halaqa_id into hid from halaqa_students hs join halaqas h on h.id = hs.halaqa_id
  where hs.student_id = p_student and hs.left_at is null and h.teacher_id = me();
  if hid is null then raise exception 'هذا الطالب ليس في حلقتك'; end if;
  insert into weekly_reports (student_id, teacher_id, halaqa_id, week_start, attendance_count, sessions_count,
    new_from, new_to, revision_from, revision_to, mastery_level_id, notes, next_target)
  values (p_student, me(), hid, p_week_start, p_attendance, p_sessions, p_new_from, p_new_to, p_rev_from, p_rev_to,
          p_mastery, nullif(trim(p_notes), ''), nullif(trim(p_next), ''))
  on conflict (student_id, week_start) do update set
    attendance_count = excluded.attendance_count, sessions_count = excluded.sessions_count,
    new_from = excluded.new_from, new_to = excluded.new_to, revision_from = excluded.revision_from,
    revision_to = excluded.revision_to, mastery_level_id = excluded.mastery_level_id,
    notes = excluded.notes, next_target = excluded.next_target
  returning id into rid;
  select * into s from students where id = p_student;
  perform notify(s.guardian_id, 'weekly_report', 'تقرير أسبوعي جديد لـ' || s.full_name, null, jsonb_build_object('student_id', s.id, 'report_id', rid));
  perform check_student_alerts(s.id);   -- defined in the attendance migration
  return rid;
end $$;

-- ── Registration on behalf of a guardian without a smartphone ──
-- p_children: [{"name": "...", "gender": "m", "birth_year": 2016, "claimed": [{"f":1,"t":7}]}]
create or replace function public.register_on_behalf(p_full_name text, p_phone text, p_gender char, p_village int, p_area int, p_children jsonb,
  p_email text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare pid uuid; c jsonb; sid uuid; ph text;
begin
  if not (can_sup(p_village, 'register_on_behalf')
          or (has_role('teacher') and markaz_of(p_village) in (select teacher_markazes(me())))) then
    raise exception 'غير مسموح';
  end if;
  if p_area is not null and not exists (select 1 from areas where id = p_area and village_id = p_village) then
    raise exception 'المنطقة ليست في هذه القرية';
  end if;
  ph := egypt_phone(p_phone);
  if ph is null then raise exception 'رقم موبايل غير صحيح'; end if;
  if exists (select 1 from profiles where phone = ph) then raise exception 'هذا الرقم مسجل بالفعل'; end if;
  if nullif(trim(p_email), '') is not null and exists (select 1 from profiles where email = lower(trim(p_email))) then
    raise exception 'هذا الإيميل مسجل لحساب آخر';
  end if;
  insert into profiles (full_name, phone, email, gender, village_id, area_id, status, created_by)
  values (trim(p_full_name), ph, lower(nullif(trim(p_email), '')), p_gender, p_village, p_area, 'pending_claim', me()) returning id into pid;
  insert into user_roles (profile_id, role, granted_by) values (pid, 'guardian', me());
  for c in select * from jsonb_array_elements(coalesce(p_children, '[]')) loop
    insert into students (student_type, guardian_id, full_name, gender, birth_year, village_id, area_id, created_by)
    values (case when student_age((c->>'birth_year')::smallint) >= 18 then 'adult' else 'child' end,
            pid, trim(c->>'name'), (c->>'gender')::char, (c->>'birth_year')::smallint, p_village, p_area, me())
    returning id into sid;
    insert into memorization_ranges (student_id, kind, from_index, to_index)
    select sid, 'claimed', f, t from parse_ranges(coalesce(c->'claimed', '[{"f":1,"t":7}]'));
  end loop;
  return pid;
end $$;

-- ── Settings & supervisors ──
create or replace function public.update_settings(p_female_min_age smallint, p_male_min_age smallint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للمدير العام فقط'; end if;
  update settings set female_teacher_min_age = p_female_min_age, male_teacher_min_age = p_male_min_age, updated_at = now();
end $$;


create or replace function public.mark_notifications_read() returns void
language sql security definer set search_path = public as $$
  update notifications set read_at = now() where profile_id = me() and read_at is null
$$;

create or replace function public.register_device(p_token text, p_platform text) returns void
language sql security definer set search_path = public as $$
  insert into device_tokens (token, profile_id, platform) values (p_token, me(), p_platform)
  on conflict (token) do update set profile_id = excluded.profile_id, platform = excluded.platform, updated_at = now()
$$;

-- ═════════════ Read helpers ═════════════
-- Halaqas a student can request now (all rules pass), nearest area first.
-- Halaqas a student can request now (all rules pass): own village first, then same area, then the rest of the markaz.
create or replace function public.eligible_halaqas(p_student uuid)
returns table (halaqa_id uuid, name text, teacher_name text, village text, area text, same_village boolean, same_area boolean,
               seats_taken int, capacity smallint, days smallint[], start_time time, duration_min smallint, location_text text)
language sql stable security definer set search_path = public as $$
  select h.id, h.name, t.full_name, v.name, a.name, h.village_id = s.village_id,
         h.area_id is not null and h.area_id = s.area_id,
         (select count(*)::int from halaqa_students hs where hs.halaqa_id = h.id and hs.left_at is null),
         h.capacity, h.days, h.start_time, h.duration_min, h.location_text
  from students s cross join halaqas h
  join profiles t on t.id = h.teacher_id
  join villages v on v.id = h.village_id
  left join areas a on a.id = h.area_id
  where s.id = p_student and can_see_student(s.id)
    and markaz_of(h.village_id) = markaz_of(s.village_id)
    and coalesce(array_length(eligibility_errors(s.id, h.id), 1), 0) = 0
  order by (h.village_id = s.village_id) desc, (h.area_id is not distinct from s.area_id) desc, h.name
$$;

create or replace function public.monthly_report(p_student uuid, p_month date)
returns table (weeks int, attendance_pct int, new_ayahs int, last_mastery text)
language sql stable security definer set search_path = public as $$
  select count(*)::int,
         case when sum(r.sessions_count) > 0 then round(100.0 * sum(r.attendance_count) / sum(r.sessions_count))::int end,
         coalesce(sum(r.new_to - r.new_from + 1), 0)::int,
         (select m.name from weekly_reports r2 join mastery_levels m on m.id = r2.mastery_level_id
          where r2.student_id = p_student and date_trunc('month', r2.week_start) = date_trunc('month', p_month)
          order by r2.week_start desc limit 1)
  from weekly_reports r
  where r.student_id = p_student and can_see_student(p_student)
    and date_trunc('month', r.week_start) = date_trunc('month', p_month)
$$;

create or replace function public.supervisor_dashboard(p_village int) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare wk date := current_date - ((extract(dow from current_date)::int + 1) % 7);  -- this Saturday
begin
  if not supervises(p_village) then raise exception 'غير مسموح'; end if;
  return jsonb_build_object(
    'students', (select count(*) from students where village_id = p_village),
    'active_students', (select count(*) from students where village_id = p_village and status = 'active'),
    'awaiting_assessment', (select count(*) from students where village_id = p_village and status = 'awaiting_assessment'),
    'teachers', (select count(distinct h.teacher_id) from halaqas h where h.village_id = p_village),
    'pending_applications', (select count(*) from teacher_applications where village_id = p_village and status in ('pending','scheduled','retest')),
    'halaqas', (select count(*) from halaqas where village_id = p_village and status = 'active'),
    'full_halaqas', (select count(*) from halaqas h where village_id = p_village and status = 'active' and
                     (select count(*) from halaqa_students hs where hs.halaqa_id = h.id and hs.left_at is null) >= h.capacity),
    'pending_requests', (select count(*) from halaqa_requests q join halaqas h on h.id = q.halaqa_id
                         where h.village_id = p_village and q.status = 'pending'),
    'approved_juz_total', (select coalesce(sum(approved_juz(id)), 0) from students where village_id = p_village),
    'attendance_pct', (select round(100.0 * sum(r.attendance_count) / nullif(sum(r.sessions_count), 0))
                       from weekly_reports r join halaqas h on h.id = r.halaqa_id
                       where h.village_id = p_village and r.week_start >= current_date - 28),
    'week_start', wk,
    'open_alerts', (select count(*) from student_alerts a where a.resolved_at is null and student_place(a.student_id) = p_village),
    'missing_reports', (select coalesce(jsonb_agg(x), '[]') from (
        select t.full_name as teacher, h.name as halaqa, count(*) as students
        from halaqa_students hs join halaqas h on h.id = hs.halaqa_id join profiles t on t.id = h.teacher_id
        where h.village_id = p_village and hs.left_at is null
          and not exists (select 1 from weekly_reports r where r.student_id = hs.student_id and r.week_start = wk)
        group by t.full_name, h.name) x)
  );
end $$;

-- Villages the caller supervises (all active villages for the general manager).
create or replace function public.my_villages()
returns table (village_id int, village text, markaz_id int, markaz text, governorate text, role text)
language sql stable security definer set search_path = public as $$
  select v.id, v.name, m.id, m.name, g.name,
         case when has_role('admin') then 'admin' else vs.role end
  from villages v join markazes m on m.id = v.markaz_id join governorates g on g.id = m.governorate_id
  left join village_supervisors vs on vs.village_id = v.id and vs.profile_id = me()
  where v.status = 'active' and (has_role('admin') or vs.profile_id is not null)
  order by g.id, m.name, v.name
$$;

-- Teachers' public card (no phone numbers), readable by every signed-in user.
create view public.teacher_directory as
  select p.id, p.full_name, p.gender, p.village_id, v.name as village_name, v.markaz_id
  from profiles p left join villages v on v.id = p.village_id
  where exists (select 1 from user_roles r where r.profile_id = p.id and r.role = 'teacher');

-- ═══════ 20261201000300_security.sql ═══════
-- القرآن يحفظ قريتنا — Row Level Security
-- Clients may only SELECT, and only what their role allows. Every change goes through the
-- functions in the previous migration.

do $$ declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
revoke all on all sequences in schema public from anon, authenticated;

-- Reference data: readable by anyone signed in (Quran tables also before sign-in)
grant select on public.governorates, public.markazes, public.villages, public.areas to anon;
create policy read_all on public.governorates for select to anon, authenticated using (true);
create policy read_all on public.markazes for select to anon, authenticated using (true);
create policy read_all on public.villages for select to anon, authenticated using (true);
create policy read_all on public.areas for select to anon, authenticated using (true);
create policy read_all on public.age_bands for select to authenticated using (true);
create policy read_all on public.levels for select to authenticated using (true);
create policy read_all on public.mastery_levels for select to authenticated using (true);
create policy read_all on public.settings for select to authenticated using (true);
grant select on public.surahs, public.quran_ayahs, public.juz to anon;
create policy read_all on public.surahs for select to anon, authenticated using (true);
create policy read_all on public.quran_ayahs for select to anon, authenticated using (true);
create policy read_all on public.juz for select to anon, authenticated using (true);

-- People
create policy own_or_supervisor on public.profiles for select to authenticated
  using (id = me() or has_role('admin') or supervises(village_id)
         or exists (select 1 from village_supervisors vs where vs.profile_id = profiles.id and supervises(vs.village_id))
         or exists (select 1 from village_requests q where q.requested_by = profiles.id and has_role('admin'))
         or exists (select 1 from halaqas h where h.teacher_id = profiles.id and supervises(h.village_id))
         or exists (select 1 from students s where s.guardian_id = profiles.id and is_teacher_of(s.id)));
create policy own_or_supervisor on public.user_roles for select to authenticated
  using (profile_id = me() or is_supervisor());
create policy own_or_village on public.village_supervisors for select to authenticated
  using (profile_id = me() or supervises(village_id));
create policy own_or_main on public.supervisor_permissions for select to authenticated
  using (profile_id = me() or is_village_main(village_id));
create policy own_or_admin on public.village_requests for select to authenticated
  using (requested_by = me() or has_role('admin'));

-- Students and everything about them follow can_see_student()
create policy visible on public.students for select to authenticated using (can_see_student(id));
create policy visible on public.goals for select to authenticated using (can_see_student(student_id));
create policy visible on public.weekly_reports for select to authenticated using (can_see_student(student_id));
create policy visible on public.halaqa_requests for select to authenticated using (can_see_student(student_id));
create policy visible on public.halaqa_students for select to authenticated
  using (can_see_student(student_id)
         or exists (select 1 from halaqas h where h.id = halaqa_id and h.teacher_id = me()));
create policy visible on public.memorization_ranges for select to authenticated
  using ((student_id is not null and can_see_student(student_id))
         or (teacher_id is not null and (teacher_id = me() or is_supervisor()))
         or (application_id is not null and exists (select 1 from teacher_applications a
             where a.id = application_id and (a.profile_id = me() or supervises(a.village_id)))));
create policy supervisor_only on public.weekly_report_revisions for select to authenticated
  using (exists (select 1 from weekly_reports r join halaqas h on h.id = r.halaqa_id
                 where r.id = report_id and supervises(h.village_id)));

-- Teachers
create policy own_or_supervisor on public.teacher_applications for select to authenticated
  using (profile_id = me() or supervises(village_id));
create policy own_or_supervisor on public.teacher_assessments for select to authenticated
  using (exists (select 1 from teacher_applications a where a.id = application_id and (a.profile_id = me() or supervises(a.village_id))));
create policy read_all on public.halaqas for select to authenticated using (true);
grant select on public.teacher_directory to authenticated;

-- Personal
create policy own on public.notifications for select to authenticated using (profile_id = me());
create policy own on public.device_tokens for select to authenticated using (profile_id = me());
create policy admin_only on public.audit_logs for select to authenticated using (has_role('admin'));

-- Functions: only the app-facing ones are callable by signed-in users.
revoke execute on all functions in schema public from anon, public;
grant execute on function
  public.me(), public.has_role(text), public.is_admin(), public.is_supervisor(), public.supervises(int),
  public.is_village_main(int), public.can_sup(int, text), public.markaz_of(int),
  public.approved_juz(uuid), public.claimed_juz(uuid), public.student_level_id(uuid), public.student_age(smallint),
  public.eligibility_errors(uuid, uuid), public.can_see_student(uuid), public.is_teacher_of(uuid),
  public.teacher_allowed_for(uuid, uuid), public.teacher_covers(uuid, int, int),
  public.link_my_profile(), public.create_my_profile(text, text, char, int, int, smallint), public.set_claim_email(text, text), public.egypt_phone(text), public.set_my_place(int, int),
  public.request_village(smallint, text, text), public.decide_village_request(uuid, boolean, text),
  public.add_village(smallint, text, text), public.add_area(int, text),
  public.set_village_supervisor(int, text, text, text[]), public.my_villages(),
  public.add_student(text, char, smallint, jsonb, boolean), public.update_claimed(uuid, jsonb),
  public.apply_as_teacher(char, jsonb), public.schedule_teacher_test(uuid, timestamptz),
  public.record_teacher_result(uuid, text, jsonb, text),
  public.create_halaqa(uuid, text, text, smallint, smallint, int, int, smallint),
  public.update_my_halaqa_schedule(smallint[], time, smallint, text),
  public.record_assessment(uuid, jsonb, smallint, text, date, smallint, smallint),
  public.request_halaqa(uuid, uuid), public.cancel_request(uuid), public.decide_request(uuid, boolean, text),
  public.transfer_student(uuid, uuid, text), public.stop_student(uuid, text),
  public.submit_weekly_report(uuid, date, smallint, smallint, smallint, smallint, smallint, smallint, smallint, text, text),
  public.register_on_behalf(text, text, char, int, int, jsonb, text),
  public.update_settings(smallint, smallint),
  public.mark_notifications_read(), public.register_device(text, text),
  public.eligible_halaqas(uuid), public.monthly_report(uuid, date), public.supervisor_dashboard(int)
to authenticated;
grant execute on all functions in schema public to service_role;

-- ═══════ 20261201000400_seed_reference.sql ═══════
-- القرآن يحفظ قريتنا — reference data and default settings (v0.2 §18 defaults, editable)

-- 27 Egyptian governorates. Markazes, villages and areas are added from the app (village requests).
insert into public.governorates (name) values ('القاهرة'),('الجيزة'),('الإسكندرية'),('القليوبية'),('الشرقية'),('الدقهلية'),('الغربية'),('المنوفية'),('كفر الشيخ'),('البحيرة'),('دمياط'),('بورسعيد'),('الإسماعيلية'),('السويس'),('الفيوم'),('بني سويف'),('المنيا'),('أسيوط'),('سوهاج'),('قنا'),('الأقصر'),('أسوان'),('البحر الأحمر'),('الوادي الجديد'),('مطروح'),('شمال سيناء'),('جنوب سيناء');
insert into public.age_bands (name, min_age, max_age) values ('5–8',5,8),('9–12',9,12),('13–17',13,17),('بالغون 18+',18,120);
insert into public.levels (name, min_juz, max_juz) values ('مبتدئ',0,1),('متوسط',1,5.01),('متقدم',5.01,31);
insert into public.mastery_levels (name, rank) values ('ممتاز',1),('جيد جداً',2),('جيد',3),('يحتاج مراجعة',4);
insert into public.settings default values;

-- 114 surahs (Hafs numbering), 6236 ayahs, 30 juz
insert into public.surahs (number, name, ayah_count, first_index, last_index) values
(1,'الفاتحة',7,1,7),
(2,'البقرة',286,8,293),
(3,'آل عمران',200,294,493),
(4,'النساء',176,494,669),
(5,'المائدة',120,670,789),
(6,'الأنعام',165,790,954),
(7,'الأعراف',206,955,1160),
(8,'الأنفال',75,1161,1235),
(9,'التوبة',129,1236,1364),
(10,'يونس',109,1365,1473),
(11,'هود',123,1474,1596),
(12,'يوسف',111,1597,1707),
(13,'الرعد',43,1708,1750),
(14,'إبراهيم',52,1751,1802),
(15,'الحجر',99,1803,1901),
(16,'النحل',128,1902,2029),
(17,'الإسراء',111,2030,2140),
(18,'الكهف',110,2141,2250),
(19,'مريم',98,2251,2348),
(20,'طه',135,2349,2483),
(21,'الأنبياء',112,2484,2595),
(22,'الحج',78,2596,2673),
(23,'المؤمنون',118,2674,2791),
(24,'النور',64,2792,2855),
(25,'الفرقان',77,2856,2932),
(26,'الشعراء',227,2933,3159),
(27,'النمل',93,3160,3252),
(28,'القصص',88,3253,3340),
(29,'العنكبوت',69,3341,3409),
(30,'الروم',60,3410,3469),
(31,'لقمان',34,3470,3503),
(32,'السجدة',30,3504,3533),
(33,'الأحزاب',73,3534,3606),
(34,'سبأ',54,3607,3660),
(35,'فاطر',45,3661,3705),
(36,'يس',83,3706,3788),
(37,'الصافات',182,3789,3970),
(38,'ص',88,3971,4058),
(39,'الزمر',75,4059,4133),
(40,'غافر',85,4134,4218),
(41,'فصلت',54,4219,4272),
(42,'الشورى',53,4273,4325),
(43,'الزخرف',89,4326,4414),
(44,'الدخان',59,4415,4473),
(45,'الجاثية',37,4474,4510),
(46,'الأحقاف',35,4511,4545),
(47,'محمد',38,4546,4583),
(48,'الفتح',29,4584,4612),
(49,'الحجرات',18,4613,4630),
(50,'ق',45,4631,4675),
(51,'الذاريات',60,4676,4735),
(52,'الطور',49,4736,4784),
(53,'النجم',62,4785,4846),
(54,'القمر',55,4847,4901),
(55,'الرحمن',78,4902,4979),
(56,'الواقعة',96,4980,5075),
(57,'الحديد',29,5076,5104),
(58,'المجادلة',22,5105,5126),
(59,'الحشر',24,5127,5150),
(60,'الممتحنة',13,5151,5163),
(61,'الصف',14,5164,5177),
(62,'الجمعة',11,5178,5188),
(63,'المنافقون',11,5189,5199),
(64,'التغابن',18,5200,5217),
(65,'الطلاق',12,5218,5229),
(66,'التحريم',12,5230,5241),
(67,'الملك',30,5242,5271),
(68,'القلم',52,5272,5323),
(69,'الحاقة',52,5324,5375),
(70,'المعارج',44,5376,5419),
(71,'نوح',28,5420,5447),
(72,'الجن',28,5448,5475),
(73,'المزمل',20,5476,5495),
(74,'المدثر',56,5496,5551),
(75,'القيامة',40,5552,5591),
(76,'الإنسان',31,5592,5622),
(77,'المرسلات',50,5623,5672),
(78,'النبأ',40,5673,5712),
(79,'النازعات',46,5713,5758),
(80,'عبس',42,5759,5800),
(81,'التكوير',29,5801,5829),
(82,'الانفطار',19,5830,5848),
(83,'المطففين',36,5849,5884),
(84,'الانشقاق',25,5885,5909),
(85,'البروج',22,5910,5931),
(86,'الطارق',17,5932,5948),
(87,'الأعلى',19,5949,5967),
(88,'الغاشية',26,5968,5993),
(89,'الفجر',30,5994,6023),
(90,'البلد',20,6024,6043),
(91,'الشمس',15,6044,6058),
(92,'الليل',21,6059,6079),
(93,'الضحى',11,6080,6090),
(94,'الشرح',8,6091,6098),
(95,'التين',8,6099,6106),
(96,'العلق',19,6107,6125),
(97,'القدر',5,6126,6130),
(98,'البينة',8,6131,6138),
(99,'الزلزلة',8,6139,6146),
(100,'العاديات',11,6147,6157),
(101,'القارعة',11,6158,6168),
(102,'التكاثر',8,6169,6176),
(103,'العصر',3,6177,6179),
(104,'الهمزة',9,6180,6188),
(105,'الفيل',5,6189,6193),
(106,'قريش',4,6194,6197),
(107,'الماعون',7,6198,6204),
(108,'الكوثر',3,6205,6207),
(109,'الكافرون',6,6208,6213),
(110,'النصر',3,6214,6216),
(111,'المسد',5,6217,6221),
(112,'الإخلاص',4,6222,6225),
(113,'الفلق',5,6226,6230),
(114,'الناس',6,6231,6236);
insert into public.juz (number, first_index, last_index) values
(1,1,148),
(2,149,259),
(3,260,385),
(4,386,516),
(5,517,640),
(6,641,750),
(7,751,899),
(8,900,1041),
(9,1042,1200),
(10,1201,1327),
(11,1328,1478),
(12,1479,1648),
(13,1649,1802),
(14,1803,2029),
(15,2030,2214),
(16,2215,2483),
(17,2484,2673),
(18,2674,2875),
(19,2876,3214),
(20,3215,3385),
(21,3386,3563),
(22,3564,3732),
(23,3733,4089),
(24,4090,4264),
(25,4265,4510),
(26,4511,4705),
(27,4706,5104),
(28,5105,5241),
(29,5242,5672),
(30,5673,6236);
insert into public.quran_ayahs (global_index, surah, ayah, juz)
select s.first_index + g - 1, s.number, g,
       (select max(j.number) from public.juz j where j.first_index <= s.first_index + g - 1)
from public.surahs s cross join lateral generate_series(1, s.ayah_count) g;

-- ═══════ 20261201000500_views.sql ═══════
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

-- ═══════ 20261201000600_attendance_alerts.sql ═══════
-- القرآن يحفظ قريتنا — daily attendance (guardian told at once about an absence)
-- and alerts to the village supervisor about a student who is struggling.

create table public.attendance (
  id uuid primary key default gen_random_uuid(),
  halaqa_id uuid not null references public.halaqas(id),
  student_id uuid not null references public.students(id) on delete cascade,
  session_date date not null,
  status text not null check (status in ('present','absent','excused')),
  recorded_by uuid references public.profiles(id),
  recorded_at timestamptz not null default now(),
  unique (student_id, session_date)
);
create index on public.attendance (halaqa_id, session_date);

create table public.student_alerts (
  id bigserial primary key,
  student_id uuid not null references public.students(id) on delete cascade,
  kind text not null check (kind in ('absences','weak_mastery','no_progress')),
  detail text not null,
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  resolved_by uuid references public.profiles(id)
);
create unique index student_alerts_open on public.student_alerts (student_id, kind) where resolved_at is null;

-- Village of the student's current halaqa, else his own village.
create or replace function public.student_place(p_student uuid) returns int
language sql stable security definer set search_path = public as $$
  select coalesce((select h.village_id from halaqa_students hs join halaqas h on h.id = hs.halaqa_id
                   where hs.student_id = p_student and hs.left_at is null),
                  (select village_id from students where id = p_student))
$$;

create or replace function public.raise_alert(p_student uuid, p_kind text, p_detail text) returns void
language plpgsql security definer set search_path = public as $$
declare nm text;
begin
  if exists (select 1 from student_alerts where student_id = p_student and kind = p_kind and resolved_at is null) then return; end if;
  insert into student_alerts (student_id, kind, detail) values (p_student, p_kind, p_detail);
  select full_name into nm from students where id = p_student;
  perform notify_supervisors(student_place(p_student), 'decide_requests', 'student_alert',
                             'تنبيه: ' || nm, p_detail, jsonb_build_object('student_id', p_student));
end $$;

create or replace function public.clear_alert(p_student uuid, p_kind text) returns void
language sql security definer set search_path = public as $$
  update student_alerts set resolved_at = now() where student_id = p_student and kind = p_kind and resolved_at is null
$$;

-- Re-checks the three warning signs after each attendance entry and weekly report.
create or replace function public.check_student_alerts(p_student uuid) returns void
language plpgsql security definer set search_path = public as $$
declare last_att text[]; last_rank int[]; last_new boolean[]; worst int;
begin
  select array_agg(status order by session_date desc) into last_att
  from (select status, session_date from attendance where student_id = p_student order by session_date desc limit 3) x;
  if coalesce(array_length(last_att, 1), 0) = 3 and last_att = array['absent','absent','absent'] then
    perform raise_alert(p_student, 'absences', 'غاب 3 مرات متتالية');
  elsif last_att[1] = 'present' then
    perform clear_alert(p_student, 'absences');
  end if;

  select max(rank) into worst from mastery_levels;
  select array_agg(m.rank order by r.week_start desc), array_agg(r.new_from is not null order by r.week_start desc)
  into last_rank, last_new
  from (select * from weekly_reports where student_id = p_student order by week_start desc limit 4) r
  left join mastery_levels m on m.id = r.mastery_level_id;
  if coalesce(array_length(last_rank, 1), 0) >= 3 and last_rank[1] = worst and last_rank[2] = worst and last_rank[3] = worst then
    perform raise_alert(p_student, 'weak_mastery', 'الإتقان «يحتاج مراجعة» 3 أسابيع متتالية');
  elsif last_rank[1] < worst then
    perform clear_alert(p_student, 'weak_mastery');
  end if;
  if coalesce(array_length(last_new, 1), 0) = 4 and not (true = any(last_new)) then
    perform raise_alert(p_student, 'no_progress', 'لا يوجد حفظ جديد منذ 4 أسابيع');
  elsif last_new[1] then
    perform clear_alert(p_student, 'no_progress');
  end if;
end $$;

-- Teacher records one session: everyone in his halaqa is present except the listed students.
create or replace function public.record_attendance(p_date date, p_absent uuid[] default '{}', p_excused uuid[] default '{}')
returns int language plpgsql security definer set search_path = public as $$
declare h halaqas; st record; new_status text; old_status text; n int := 0;
begin
  select * into h from halaqas where teacher_id = me() and status = 'active';
  if h.id is null then raise exception 'ليس لديك حلقة'; end if;
  if p_date > current_date then raise exception 'لا يمكن تسجيل حضور يوم لم يأتِ بعد'; end if;
  if p_date < current_date - 14 then raise exception 'يمكن تسجيل الحضور لآخر أسبوعين فقط'; end if;
  for st in select s.id, s.full_name, s.guardian_id from halaqa_students hs join students s on s.id = hs.student_id
            where hs.halaqa_id = h.id and hs.left_at is null loop
    new_status := case when st.id = any(p_absent) then 'absent' when st.id = any(p_excused) then 'excused' else 'present' end;
    select status into old_status from attendance where student_id = st.id and session_date = p_date;
    insert into attendance (halaqa_id, student_id, session_date, status, recorded_by)
    values (h.id, st.id, p_date, new_status, me())
    on conflict (student_id, session_date) do update set status = excluded.status, recorded_by = me(), recorded_at = now();
    if new_status = 'absent' and old_status is distinct from 'absent' then
      perform notify(st.guardian_id, 'absence', 'غياب ' || st.full_name || ' عن الحلقة',
                     h.name || ' • ' || to_char(p_date, 'YYYY-MM-DD'), jsonb_build_object('student_id', st.id));
    end if;
    perform check_student_alerts(st.id);
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function public.resolve_alert(p_alert bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a student_alerts;
begin
  select * into a from student_alerts where id = p_alert;
  if a.id is null or not supervises(student_place(a.student_id)) then raise exception 'غير مسموح'; end if;
  update student_alerts set resolved_at = now(), resolved_by = me() where id = a.id;
end $$;

alter table public.attendance enable row level security;
alter table public.student_alerts enable row level security;
revoke all on public.attendance, public.student_alerts from anon, authenticated;
grant select on public.attendance, public.student_alerts to authenticated;
create policy visible on public.attendance for select to authenticated
  using (can_see_student(student_id) or exists (select 1 from halaqas h where h.id = halaqa_id and h.teacher_id = me()));
create policy supervisors on public.student_alerts for select to authenticated
  using (supervises(student_place(student_id)) or is_teacher_of(student_id));
revoke all on sequence public.student_alerts_id_seq from anon, authenticated;

revoke execute on function public.student_place(uuid), public.raise_alert(uuid, text, text), public.clear_alert(uuid, text),
  public.check_student_alerts(uuid), public.record_attendance(date, uuid[], uuid[]), public.resolve_alert(bigint) from public, anon;
grant execute on function public.record_attendance(date, uuid[], uuid[]), public.resolve_alert(bigint), public.student_place(uuid)
  to authenticated;
grant execute on all functions in schema public to service_role;

-- ═══════ 20261201000700_motivation_plans_audio.sql ═══════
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

-- ═══════ 20261201000800_online_halaqa.sql ═══════
-- القرآن يحفظ قريتنا — online halaqa: the teacher opens a free video room (Jitsi Meet) and his students are notified.

create table public.online_sessions (
  id uuid primary key default gen_random_uuid(),
  halaqa_id uuid not null references public.halaqas(id) on delete cascade,
  room text not null unique,
  started_by uuid not null references public.profiles(id),
  started_at timestamptz not null default now(),
  ended_at timestamptz
);
create unique index online_sessions_one_open on public.online_sessions (halaqa_id) where ended_at is null;

create or replace function public.start_online_session() returns text
language plpgsql security definer set search_path = public as $$
declare h halaqas; r text; st record;
begin
  select * into h from halaqas where teacher_id = me() and status = 'active';
  if h.id is null then raise exception 'ليس لديك حلقة'; end if;
  select room into r from online_sessions where halaqa_id = h.id and ended_at is null;
  if r is not null then return r; end if;
  -- long random name: nobody can guess the room
  r := 'qaryatuna-' || replace(gen_random_uuid()::text, '-', '');
  insert into online_sessions (halaqa_id, room, started_by) values (h.id, r, me());
  for st in select s.id, s.full_name, s.guardian_id from halaqa_students hs join students s on s.id = hs.student_id
            where hs.halaqa_id = h.id and hs.left_at is null loop
    perform notify(st.guardian_id, 'online_halaqa', h.name || ' أونلاين الآن',
                   'ادخل من ملف ' || st.full_name, jsonb_build_object('student_id', st.id, 'room', r));
  end loop;
  return r;
end $$;

create or replace function public.end_online_session() returns void
language sql security definer set search_path = public as $$
  update online_sessions set ended_at = now()
  where ended_at is null and halaqa_id in (select id from halaqas where teacher_id = me())
$$;

alter table public.online_sessions enable row level security;
revoke all on public.online_sessions from anon, authenticated;
grant select on public.online_sessions to authenticated;
create policy members on public.online_sessions for select to authenticated
  using (exists (select 1 from halaqas h where h.id = halaqa_id and (h.teacher_id = me() or supervises(h.village_id)))
      or exists (select 1 from halaqa_students hs where hs.halaqa_id = online_sessions.halaqa_id and hs.left_at is null
                 and can_see_student(hs.student_id)));
revoke execute on function public.start_online_session(), public.end_online_session() from public, anon;
grant execute on function public.start_online_session(), public.end_online_session() to authenticated;
grant execute on all functions in schema public to service_role;

-- ═══════ 20261201000900_guardians.sql ═══════
-- قائمة أولياء الأمور لمشرف القرية (الاسم، الموبايل، الأبناء، الحلقات)
create or replace function public.village_guardians(p_village int)
returns table (guardian_id uuid, full_name text, phone text, children text, halaqas text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not supervises(p_village) then
    raise exception 'هذه القائمة لمشرفي القرية فقط';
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

-- ═══════ storage.sql ═══════
-- Storage for recorded recitations. Runs after the public schema (it uses its functions).
-- Files: bucket "recitations", path <student_id>/<file>. Private: read through signed links only.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('recitations', 'recitations', false, 10485760, array['audio/mp4','audio/m4a','audio/aac','audio/webm','audio/ogg','audio/mpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists recitations_read on storage.objects;
drop policy if exists recitations_upload on storage.objects;
drop policy if exists recitations_delete on storage.objects;
create policy recitations_read on storage.objects for select to authenticated
  using (bucket_id = 'recitations' and public.can_see_student(((storage.foldername(name))[1])::uuid));
create policy recitations_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'recitations' and public.can_record_for(((storage.foldername(name))[1])::uuid));
create policy recitations_delete on storage.objects for delete to authenticated
  using (bucket_id = 'recitations' and owner_id = auth.uid()::text);

select (select count(*) from public.quran_ayahs) as ayahs, (select count(*) from public.governorates) as governorates,
       (select count(*) from pg_tables t where schemaname = 'public' and not rowsecurity) as unprotected_tables;
