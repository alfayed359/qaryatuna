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
