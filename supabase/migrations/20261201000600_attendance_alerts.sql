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
