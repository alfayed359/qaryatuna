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
create policy read_all on public.areas for select to authenticated using (true);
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
  using (id = me() or is_supervisor()
         or exists (select 1 from students s where s.guardian_id = profiles.id and is_teacher_of(s.id)));
create policy own_or_supervisor on public.user_roles for select to authenticated
  using (profile_id = me() or is_supervisor());
create policy own_or_main on public.supervisor_permissions for select to authenticated
  using (profile_id = me() or is_main_supervisor());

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
         or (application_id is not null and (is_supervisor()
             or exists (select 1 from teacher_applications a where a.id = application_id and a.profile_id = me()))));
create policy supervisor_only on public.weekly_report_revisions for select to authenticated using (is_supervisor());

-- Teachers
create policy own_or_supervisor on public.teacher_applications for select to authenticated
  using (profile_id = me() or is_supervisor());
create policy own_or_supervisor on public.teacher_assessments for select to authenticated
  using (is_supervisor() or exists (select 1 from teacher_applications a where a.id = application_id and a.profile_id = me()));
create policy read_all on public.halaqas for select to authenticated using (true);
grant select on public.teacher_directory to authenticated;

-- Personal
create policy own on public.notifications for select to authenticated using (profile_id = me());
create policy own on public.device_tokens for select to authenticated using (profile_id = me());
create policy main_only on public.audit_logs for select to authenticated using (is_main_supervisor());

-- Functions: only the app-facing ones are callable by signed-in users.
revoke execute on all functions in schema public from anon, public;
grant execute on function
  public.me(), public.has_role(text), public.is_supervisor(), public.is_main_supervisor(), public.can_sup(text),
  public.approved_juz(uuid), public.claimed_juz(uuid), public.student_level_id(uuid), public.student_age(smallint),
  public.eligibility_errors(uuid, uuid), public.can_see_student(uuid), public.is_teacher_of(uuid),
  public.teacher_allowed_for(uuid, uuid), public.teacher_covers(uuid, int, int),
  public.link_my_profile(), public.create_my_profile(text, char, smallint, smallint),
  public.add_student(text, char, smallint, jsonb, boolean), public.update_claimed(uuid, jsonb),
  public.apply_as_teacher(char, jsonb), public.schedule_teacher_test(uuid, timestamptz),
  public.record_teacher_result(uuid, text, jsonb, text),
  public.create_halaqa(uuid, text, text, smallint, smallint, smallint, smallint),
  public.update_my_halaqa_schedule(smallint[], time, smallint, text),
  public.record_assessment(uuid, jsonb, smallint, text, date, smallint, smallint),
  public.request_halaqa(uuid, uuid), public.cancel_request(uuid), public.decide_request(uuid, boolean, text),
  public.transfer_student(uuid, uuid, text), public.stop_student(uuid, text),
  public.submit_weekly_report(uuid, date, smallint, smallint, smallint, smallint, smallint, smallint, smallint, text, text),
  public.register_on_behalf(text, text, char, smallint, jsonb),
  public.update_settings(smallint, smallint), public.set_assistant(uuid, text[]),
  public.mark_notifications_read(), public.register_device(text, text),
  public.eligible_halaqas(uuid), public.monthly_report(uuid, date), public.supervisor_dashboard()
to authenticated;
grant execute on all functions in schema public to service_role;
