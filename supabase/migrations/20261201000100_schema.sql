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
