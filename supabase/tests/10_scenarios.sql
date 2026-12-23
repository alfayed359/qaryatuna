-- Scenario tests. Run as postgres after the stub + migrations. Each check prints PASS or raises.
\set ON_ERROR_STOP 1
create or replace function pg_temp.expect_error(sql text, needle text) returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'FAIL: expected error containing "%" from: %', needle, sql;
exception when others then
  if sqlerrm like 'FAIL:%' then raise; end if;
  if position(needle in sqlerrm) = 0 then raise exception 'FAIL: wrong error "%" (wanted "%")', sqlerrm, needle; end if;
  raise notice 'PASS (refused): %', sqlerrm;
end $$;
create or replace function pg_temp.check(ok boolean, label text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'FAIL: %', label; end if; raise notice 'PASS: %', label; end $$;

-- ── Setup: general manager (admin); villages come from a request he approves ──
insert into auth.users (id, email) values
 ('00000000-0000-0000-0000-0000000000f0','f0@example.com'),  -- general manager
 ('00000000-0000-0000-0000-0000000000a1','a1@example.com'),  -- will request his village → its main supervisor
 ('00000000-0000-0000-0000-0000000000a2','a2@example.com'),  -- assistant
 ('00000000-0000-0000-0000-0000000000a3','a3@example.com'),  -- supervisor of a village in another markaz
 ('00000000-0000-0000-0000-0000000000b1','b1@example.com'),  -- teacher (male) juz 11-30
 ('00000000-0000-0000-0000-0000000000b2','b2@example.com'),  -- teacher (female) juz 1-30, lives in the neighbour village
 ('00000000-0000-0000-0000-0000000000b3','b3@example.com'),  -- teacher (male) in the other markaz
 ('00000000-0000-0000-0000-0000000000c1','c1@example.com'),  -- guardian
 ('00000000-0000-0000-0000-0000000000c2','c2@example.com');  -- another guardian
insert into profiles (id, auth_user_id, full_name, phone, gender) values
 ('10000000-0000-0000-0000-0000000000f0','00000000-0000-0000-0000-0000000000f0','محمد فايد','+201000000000','m');
insert into user_roles values ('10000000-0000-0000-0000-0000000000f0','admin',null,now());

-- A user whose village is not listed registers without a village and requests it
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select pg_temp.check((select count(*) from governorates) = 27, '27 governorates readable');
select create_my_profile('أ. محمود الشافعي','01111111111','m',null,null,1980::smallint) as sup1 \gset
select request_village(5::smallint, 'منيا القمح', 'قرية النور') as vreq \gset
select pg_temp.expect_error($$select request_village(5::smallint, 'منيا القمح', 'قرية أخرى')$$, 'طلب قيد المراجعة');
select pg_temp.expect_error(format('select decide_village_request(%L, true)', :'vreq'), 'للمدير العام فقط');
select pg_temp.check(not is_supervisor(), 'not a supervisor before approval');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000f0',false); set role authenticated;
select pg_temp.check((select count(*) from notifications where type = 'village_request') = 1, 'admin notified of village request');
select decide_village_request(:'vreq', true) as v1 \gset
select add_village(5::smallint, 'منيا القمح', 'قرية السلام') as v2 \gset
select add_village(5::smallint, 'بلبيس', 'قرية بعيدة') as v3 \gset
select pg_temp.check(:v1 <> :v2 and (select markaz_id from villages where id = :v1) = (select markaz_id from villages where id = :v2), 'same markaz reused');
select pg_temp.expect_error(format('select set_village_supervisor(%s, ''01144445555'', ''main'')', :v3), 'لا يوجد حساب');
reset role;
insert into profiles (id, auth_user_id, full_name, phone, gender, village_id) values
 ('10000000-0000-0000-0000-0000000000a2','00000000-0000-0000-0000-0000000000a2','أ. رضا حسن','+201122223333','m',:v1),
 ('10000000-0000-0000-0000-0000000000a3','00000000-0000-0000-0000-0000000000a3','أ. سامي علي','+201144445555','m',:v3),
 ('10000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000b1','الشيخ أحمد عبد الرحمن','+201098765432','m',:v1),
 ('10000000-0000-0000-0000-0000000000b2','00000000-0000-0000-0000-0000000000b2','أ. فاطمة محمود','+201055556666','f',:v2),
 ('10000000-0000-0000-0000-0000000000b3','00000000-0000-0000-0000-0000000000b3','الشيخ حسن','+201077778888','m',:v3);
insert into user_roles values
 ('10000000-0000-0000-0000-0000000000b1','teacher',null,now()),
 ('10000000-0000-0000-0000-0000000000b2','teacher',null,now()),
 ('10000000-0000-0000-0000-0000000000b3','teacher',null,now());
insert into memorization_ranges (teacher_id, kind, from_index, to_index, approved_by) values
 ('10000000-0000-0000-0000-0000000000b1','approved',1328,6236,'10000000-0000-0000-0000-0000000000f0'),
 ('10000000-0000-0000-0000-0000000000b2','approved',1,6236,'10000000-0000-0000-0000-0000000000f0'),
 ('10000000-0000-0000-0000-0000000000b3','approved',1,6236,'10000000-0000-0000-0000-0000000000f0');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000f0',false); set role authenticated;
select set_village_supervisor(:v3, '01144445555', 'main');
select set_village_supervisor(:v2, '01111111111', 'main');   -- محمود also supervises the neighbour village
reset role;

-- ── The new main supervisor sets up his village ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select pg_temp.check(is_village_main(:v1) and not is_village_main(:v3), 'main supervisor of his village only');
select pg_temp.check((select profiles.village_id from profiles where id = me()) = :v1, 'requester placed in his new village');
select pg_temp.check((select count(*) from my_villages()) = 2, 'my_villages lists his 2 villages');
select add_area(:v1, 'الشرقية') as a1 \gset
select add_area(:v1, 'الغربية') as a2 \gset
select pg_temp.expect_error(format('select add_area(%s, ''x'')', :v3), 'للمشرف الرئيسي للقرية فقط');
select set_village_supervisor(:v1, '01122223333', 'assistant', '{}');
select create_halaqa('10000000-0000-0000-0000-0000000000b1','حلقة الهدى','boys',2::smallint,1::smallint,:v1,:a1) as h_boys \gset
select create_halaqa('10000000-0000-0000-0000-0000000000b2','حلقة النور','girls',3::smallint,2::smallint,:v2) as h_girls \gset
select pg_temp.expect_error(format($$select create_halaqa('10000000-0000-0000-0000-0000000000b1','x','women',4::smallint,1::smallint,%s)$$, :v1),'حلقات السيدات');
select pg_temp.expect_error(format($$select create_halaqa('10000000-0000-0000-0000-0000000000b3','y','boys',2::smallint,1::smallint,%s)$$, :v3),'غير مسموح');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a3',false); set role authenticated;
select create_halaqa('10000000-0000-0000-0000-0000000000b3','حلقة بعيدة','girls',3::smallint,2::smallint,:v3) as h_far \gset
reset role;

-- ── Guardian signs up and adds children ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false); set role authenticated;
select pg_temp.check(link_my_profile() is null, 'new phone has no profile yet');
select pg_temp.expect_error(format('select create_my_profile(''محمد أحمد'',''01111111111'',''m'',%s)', :v1), 'مسجل بالفعل');
select pg_temp.expect_error(format('select create_my_profile(''محمد أحمد'',''0123'',''m'',%s)', :v1), 'رقم موبايل مصري');
select create_my_profile('محمد أحمد','0101 234 5678','m',:v1,:a1, 1985::smallint) is not null as ok \gset
select pg_temp.check((select phone from profiles where id = me()) = '+201012345678', 'typed phone normalised');
select pg_temp.check((select email from profiles where id = me()) = 'c1@example.com', 'e-mail taken from the sign-in');
select add_student('عمر محمد','m',2017::smallint,'[{"f":5673,"t":6236}]') as omar \gset
select add_student('فرح محمد','f',2011::smallint,'[{"f":4706,"t":6236}]') as farah \gset
select pg_temp.check((select status from students where id = :'omar') = 'awaiting_assessment', 'new child waits for assessment');
select pg_temp.check(claimed_juz(:'omar') = 1, 'claimed juz 30 = 1 juz');
select pg_temp.expect_error($$select add_student('سعيد','m',2017::smallint,'[{"f":10,"t":5}]')$$,'نطاق آيات غير صحيح');
select pg_temp.expect_error(format('select request_halaqa(%L,%L)', :'omar', :'h_boys'),'لم يُقيَّم');
select pg_temp.expect_error('update students set status = ''active''', 'permission denied');
select pg_temp.check((select village_id from students where id = :'omar') = :v1, 'child belongs to guardian village');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b3',false); set role authenticated;
select pg_temp.check(not can_see_student(:'omar'), 'teacher in another markaz cannot see the boy');
select pg_temp.expect_error(format('select record_assessment(%L, ''[{"f":5673,"t":5800}]'', 3::smallint)', :'omar'),'غير مسموح');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a3',false); set role authenticated;
select pg_temp.check((select count(*) from students) = 0, 'supervisor of another village sees no students here');
reset role;

-- ── Teacher assesses in person ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select pg_temp.check(can_see_student(:'omar'), 'male teacher sees boy awaiting assessment');
select pg_temp.check(not can_see_student(:'farah'), 'male teacher cannot see girl aged 15 (female-teacher rule)');
select pg_temp.expect_error(format('select record_assessment(%L, ''[{"f":1,"t":7}]'', 3::smallint)', :'omar'),'خارج نطاق اعتمادك');
select record_assessment(:'omar', '[{"f":5673,"t":5800}]', 3::smallint, 'إتمام جزء عم', '2027-03-01');
select pg_temp.check(student_level_id(:'omar') = 1, 'omar level = مبتدئ');
reset role;
select pg_temp.check((select status from students where id = :'omar') = 'assessed', 'status assessed');
set role authenticated;
select pg_temp.expect_error(format('select record_assessment(%L, ''[{"f":5673,"t":6236}]'', 1::smallint)', :'farah'),'غير مسموح');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b2',false); set role authenticated;
select record_assessment(:'farah', '[{"f":4706,"t":6236}]', 1::smallint);
select pg_temp.check(student_level_id(:'farah') = 2, 'farah 4 juz = متوسط');
reset role;

-- ── Guardian requests halaqas ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false); set role authenticated;
select pg_temp.check((select count(*) from eligible_halaqas(:'omar')) = 1, 'omar sees exactly the boys 9-12 beginner halaqa');
select pg_temp.expect_error(format('select request_halaqa(%L,%L)', :'omar', :'h_girls'),'الحلقة لفئة أخرى');
select pg_temp.expect_error(format('select request_halaqa(%L,%L)', :'farah', :'h_far'),'مركز آخر');
select pg_temp.check((select village from eligible_halaqas(:'farah')) = 'قرية السلام', 'girl offered the neighbour-village halaqa');
select request_halaqa(:'omar', :'h_boys') as req_omar \gset
select request_halaqa(:'farah', :'h_girls') as req_farah \gset
select pg_temp.check((select status from students where id = :'omar') = 'requested', 'status requested');
select pg_temp.expect_error(format('select request_halaqa(%L,%L)', :'omar', :'h_boys'),'قيد المراجعة');
select pg_temp.check((select count(*) from students) = 2, 'guardian sees only his 2 children');
reset role;

-- ── Assistant without permission cannot decide; main can ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a2',false); set role authenticated;
select pg_temp.expect_error(format('select decide_request(%L,true)', :'req_omar'),'غير مسموح');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select set_village_supervisor(:v1, '01122223333', 'assistant', array['decide_requests','transfer_students']);
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a2',false); set role authenticated;
select decide_request(:'req_omar', true);
select pg_temp.check((select status from students where id = :'omar') = 'active', 'omar active after approval');
select pg_temp.expect_error(format('select transfer_student(%L,%L)', :'omar', :'h_girls'),'النقل للمشرف فقط');  -- not his village
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select decide_request(:'req_farah', true);
reset role;

-- ── Capacity 10: fill boys halaqa to 10, the 11th is refused (admin inserts bypass RPC but not triggers) ──
insert into students (student_type, guardian_id, full_name, gender, birth_year, village_id)
select 'child', (select id from profiles where phone='+201012345678'), 'طالب ' || g, 'm', 2016, :v1 from generate_series(1,10) g;
insert into memorization_ranges (student_id, kind, from_index, to_index, approved_by)
select id, 'approved', 6100, 6236, '10000000-0000-0000-0000-0000000000f0' from students where full_name like 'طالب %';
do $$ declare s record; n int := 0; begin
  for s in select id from students where full_name like 'طالب %' order by full_name loop
    begin
      insert into halaqa_students (halaqa_id, student_id) select id, s.id from halaqas where name = 'حلقة الهدى';
      n := n + 1;
    exception when others then
      if position('مكتملة' in sqlerrm) = 0 then raise; end if;
      raise notice 'PASS (refused): %', sqlerrm;
    end;
  end loop;
  if n <> 9 then raise exception 'FAIL: expected 9 more joins (10 total), got %', n; end if;
  raise notice 'PASS: halaqa stopped at 10/10';
end $$;
select pg_temp.check((select count(*) from halaqa_students hs join halaqas h on h.id=hs.halaqa_id where h.name='حلقة الهدى' and left_at is null) = 10, 'exactly 10 active');

-- ── Weekly report + revision history ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select submit_weekly_report(:'omar', '2026-11-28', 3::smallint, 3::smallint, 5801::smallint, 5820::smallint, 5673::smallint, 5800::smallint, 2::smallint, 'ممتاز', 'النازعات 1-20');
select submit_weekly_report(:'omar', '2026-11-28', 2::smallint, 3::smallint, 5801::smallint, 5815::smallint, 5673::smallint, 5800::smallint, 3::smallint, 'تصحيح', null);
select pg_temp.expect_error(format('select submit_weekly_report(%L, ''2026-11-28'', 3::smallint,3::smallint,null,null,null,null,1::smallint)', :'farah'),'ليس في حلقتك');
select pg_temp.expect_error(format('select submit_weekly_report(%L, ''2026-11-29'', 3::smallint,3::smallint,null,null,null,null,1::smallint)', :'omar'),'week_start_check');
select pg_temp.check((select count(*) from students where is_teacher_of(id)) = 10 and (select count(*) from students where gender='f') = 0, 'teacher sees his 10 students and no girls');
reset role;
select pg_temp.check((select count(*) from weekly_report_revisions) = 1, 'report correction kept previous version');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false); set role authenticated;
select pg_temp.check((select attendance_pct from monthly_report(:'omar','2026-11-01')) = 67, 'monthly attendance 2/3 = 67%');
select pg_temp.check((select count(*) from notifications) >= 3, 'guardian got notifications');
select pg_temp.expect_error(format('select supervisor_dashboard(%s)', :v1),'غير مسموح');
reset role;

-- ── Registration on behalf, then the owner signs in with the e-mail the teacher added ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select register_on_behalf('سيد عبده','01033334444','m',:v1,:a2,'[{"name":"يوسف سيد","gender":"m","birth_year":2019}]') as proxy \gset
select set_claim_email('01033334444', 'Sayed@Example.com');
reset role;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000c3','sayed@example.com');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c3',false); set role authenticated;
select pg_temp.check(link_my_profile() = :'proxy', 'owner claimed the account created on his behalf');
select pg_temp.check((select count(*) from students) = 1, 'and sees his child');
reset role;

-- ── Settings (general manager only) apply immediately; audit trail exists ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select pg_temp.expect_error('select update_settings(16::smallint, 14::smallint)','للمدير العام فقط');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000f0',false); set role authenticated;
select update_settings(16::smallint, 14::smallint);
select pg_temp.check(teacher_allowed_for('10000000-0000-0000-0000-0000000000b1', :'farah'), 'girl 15 allowed with male teacher when threshold = 16');
select update_settings(14::smallint, 14::smallint);
select pg_temp.expect_error(format('select transfer_student(%L,%L)', :'farah', :'h_boys'),'الحلقة لفئة أخرى');
select pg_temp.check((select (supervisor_dashboard(:v1)->>'full_halaqas')::int) = 1, 'dashboard: 1 full halaqa');
select pg_temp.check((select count(*) from audit_logs) > 20, 'audit log recorded ' || (select count(*) from audit_logs) || ' changes');
reset role;


-- ── Daily attendance: guardian told about each absence; 3 in a row alerts the supervisor ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select pg_temp.check(record_attendance(current_date - 2, array[:'omar']::uuid[]) = 10, 'attendance saved for the 10 students');
select record_attendance(current_date - 1, array[:'omar']::uuid[]);
select record_attendance(current_date, array[:'omar']::uuid[]);
select record_attendance(current_date, array[:'omar']::uuid[]);   -- saved twice: no second message
select pg_temp.expect_error('select record_attendance(current_date + 1)', 'لم يأتِ بعد');
select pg_temp.expect_error('select record_attendance(current_date - 30)', 'آخر أسبوعين');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false); set role authenticated;
select pg_temp.check((select count(*) from notifications where type = 'absence') = 3, 'guardian told about each of the 3 absences once');
select pg_temp.check((select count(*) from attendance where student_id = :'omar') = 3, 'guardian sees the attendance record');
select pg_temp.check((select count(*) from student_alerts) = 0, 'guardian does not see supervisor alerts');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select pg_temp.check((select kind from student_alerts where student_id = :'omar' and resolved_at is null) = 'absences', 'supervisor alerted after 3 absences');
select pg_temp.check((supervisor_dashboard(:v1)->>'open_alerts')::int = 1, 'dashboard counts the alert');
select pg_temp.check((select count(*) from notifications where type = 'student_alert') = 1, 'supervisor notified once');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a3',false); set role authenticated;
select pg_temp.check((select count(*) from student_alerts) = 0, 'other village supervisor does not see it');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select record_attendance(current_date);   -- came back
select pg_temp.check((select count(*) from student_alerts where resolved_at is null) = 0, 'alert closed when he attends again');
-- three weak weeks in a row
select submit_weekly_report(:'omar', '2026-12-05', 3::smallint, 3::smallint, null, null, null, null, 4::smallint);
select submit_weekly_report(:'omar', '2026-12-12', 3::smallint, 3::smallint, null, null, null, null, 4::smallint);
select pg_temp.check((select count(*) from student_alerts where resolved_at is null) = 0, 'two weak weeks: no alert yet');
select submit_weekly_report(:'omar', '2026-12-19', 3::smallint, 3::smallint, null, null, null, null, 4::smallint);
select pg_temp.check((select kind from student_alerts where resolved_at is null) = 'weak_mastery', 'three weak weeks: alert');
select submit_weekly_report(:'omar', '2026-12-26', 3::smallint, 3::smallint, null, null, null, null, 4::smallint);
select pg_temp.check((select count(*) from student_alerts where resolved_at is null and kind = 'no_progress') = 1, 'four weeks without new memorization: alert');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select resolve_alert((select id from student_alerts where kind = 'weak_mastery' and resolved_at is null));
select pg_temp.check((select count(*) from student_alerts where resolved_at is null) = 1, 'supervisor closed one alert');
reset role;

-- ── Stars, honor board, study plan, recitations ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select give_stars(:'omar', 2::smallint, 'حفظ متقن لسورة النبأ');
select pg_temp.expect_error(format('select give_stars(%L, 2::smallint, ''مرة أخرى'')', :'omar'), 'الحد 3 نجوم');
select set_study_plan(:'omar', 15::smallint, 60::smallint, 'backward');
select add_recitation(:'omar', :'omar' || '/a1.m4a', 5673::smallint, 5700::smallint, 45, 'تسميع الحلقة');
select pg_temp.expect_error(format('select add_recitation(%L, %L)', :'omar', 'x/a2.m4a'), 'مسار الملف');
select pg_temp.expect_error(format('select give_stars(%L, 1::smallint, ''ممتازة'')', :'farah'), 'محفّظ الطالب');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false); set role authenticated;
select pg_temp.check((select points from honor_board(:v1) where student_name = 'عمر محمد') >= 6, 'omar on the honor board (2 stars = 6 points + attendance)');
select pg_temp.check((select count(*) from villages_board(:v1)) = 2, 'markaz board compares the 2 villages with halaqas');
select pg_temp.check((select new_per_week from study_plans where student_id = :'omar') = 15, 'guardian sees the study plan');
select pg_temp.check((select count(*) from recitations) = 1, 'guardian sees the recitation');
select pg_temp.check((select count(*) from notifications where type in ('stars','study_plan','recitation')) = 3, 'guardian told about stars, plan, recording');
select add_recitation(:'omar', :'omar' || '/home1.webm', null, null, 30, 'من البيت');
select pg_temp.expect_error(format('select set_study_plan(%L, 5::smallint, 5::smallint, ''forward'')', :'omar'), 'محفّظ الطالب');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a3',false); set role authenticated;
select pg_temp.check((select count(*) from honor_board(:v1)) = 0, 'other markaz supervisor cannot see this board');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select pg_temp.check((select count(*) from notifications where type = 'recitation') = 1, 'teacher told about the home recording');
reset role;

-- ── Online halaqa ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select start_online_session() as room \gset
select pg_temp.check(start_online_session() = :'room', 'starting twice returns the same room');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false); set role authenticated;
select pg_temp.check((select room from online_sessions where ended_at is null) = :'room', 'guardian sees the open room');
select pg_temp.check((select count(*) from notifications where type = 'online_halaqa') = 10, 'guardian notified for each child in the halaqa');
select pg_temp.expect_error('select start_online_session()', 'ليس لديك حلقة');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a3',false); set role authenticated;
select pg_temp.check((select count(*) from online_sessions) = 0, 'other village supervisor does not see it');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select end_online_session();
select pg_temp.check((select count(*) from online_sessions where ended_at is null) = 0, 'teacher ended the session');
reset role;

-- ── Mixed halaqa for boys and girls under 14 ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select pg_temp.expect_error(format($$select create_halaqa('10000000-0000-0000-0000-0000000000b3','مختلطة','kids',3::smallint,1::smallint,%s)$$, :v1), 'أقل من 14');
reset role;
insert into profiles (id, auth_user_id, full_name, phone, gender, village_id) values
 ('10000000-0000-0000-0000-0000000000b4', null, 'أ. منى', '+201066660000', 'f', :v1);
insert into user_roles values ('10000000-0000-0000-0000-0000000000b4','teacher',null,now());
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select create_halaqa('10000000-0000-0000-0000-0000000000b4','البراعم','kids',1::smallint,1::smallint,:v1) as h_kids \gset
reset role;
insert into students (id, student_type, guardian_id, full_name, gender, birth_year, village_id, status) values
 ('20000000-0000-0000-0000-0000000000a1','child','10000000-0000-0000-0000-0000000000b4','ليلى','f',extract(year from current_date)::int-7,:v1,'assessed'),
 ('20000000-0000-0000-0000-0000000000a2','child','10000000-0000-0000-0000-0000000000b4','يوسف','m',extract(year from current_date)::int-7,:v1,'assessed');
insert into memorization_ranges (student_id, kind, from_index, to_index, approved_by) values
 ('20000000-0000-0000-0000-0000000000a1','approved',6200,6236,'10000000-0000-0000-0000-0000000000f0'),
 ('20000000-0000-0000-0000-0000000000a2','approved',6200,6236,'10000000-0000-0000-0000-0000000000f0');
select pg_temp.check(coalesce(array_length(eligibility_errors('20000000-0000-0000-0000-0000000000a1', :'h_kids'),1),0) = 0, 'girl aged 7 can join the mixed halaqa');
select pg_temp.check(coalesce(array_length(eligibility_errors('20000000-0000-0000-0000-0000000000a2', :'h_kids'),1),0) = 0, 'boy aged 7 can join the mixed halaqa');
select pg_temp.check(array_to_string(eligibility_errors(:'farah', :'h_kids'),',') like '%أقل من 14%', 'girl aged 15 cannot join the mixed halaqa');

-- ── Views respect visibility ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false); set role authenticated;
select pg_temp.check((select count(*) from student_overview) = 12, 'guardian overview shows his 12 students (2 + 10 test)');
select pg_temp.check((select halaqa_name from student_overview where id = :'omar') = 'حلقة الهدى', 'overview shows halaqa name and teacher');
select pg_temp.check((select teacher_name from student_overview where id = :'omar') is not null, 'teacher name visible to guardian');
select pg_temp.check((select seats_taken from halaqa_overview where name='حلقة الهدى') = 10, 'halaqa overview seats 10');
select pg_temp.check((select village_name from student_overview where id = :'omar') = 'قرية النور', 'overview shows village');
select pg_temp.check((select count(*) from village_directory) = 3, 'village directory lists 3 villages');
reset role;
\echo VIEWS PASSED
\echo ALL SCENARIOS PASSED
