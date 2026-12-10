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
