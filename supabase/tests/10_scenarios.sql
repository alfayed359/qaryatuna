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
begin if not ok then raise exception 'FAIL: %', label; end if; raise notice 'PASS: %', label; end $$;

-- ── Setup (as admin): supervisor, assistant, two teachers with approved scopes ──
insert into auth.users (id, phone) values
 ('00000000-0000-0000-0000-0000000000a1','201111111111'),  -- main supervisor
 ('00000000-0000-0000-0000-0000000000a2','201122223333'),  -- assistant
 ('00000000-0000-0000-0000-0000000000b1','201098765432'),  -- teacher (male) juz 11-30
 ('00000000-0000-0000-0000-0000000000b2','201055556666'),  -- teacher (female) juz 1-30
 ('00000000-0000-0000-0000-0000000000c1','201012345678'),  -- guardian
 ('00000000-0000-0000-0000-0000000000c2','201022223333');  -- another guardian
insert into profiles (id, auth_user_id, full_name, phone, gender, area_id) values
 ('10000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000a1','أ. محمود الشافعي','+201111111111','m',5),
 ('10000000-0000-0000-0000-0000000000a2','00000000-0000-0000-0000-0000000000a2','أ. رضا حسن','+201122223333','m',2),
 ('10000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000b1','الشيخ أحمد عبد الرحمن','+201098765432','m',1),
 ('10000000-0000-0000-0000-0000000000b2','00000000-0000-0000-0000-0000000000b2','أ. فاطمة محمود','+201055556666','f',3);
insert into user_roles values
 ('10000000-0000-0000-0000-0000000000a1','supervisor_main',null,now()),
 ('10000000-0000-0000-0000-0000000000a2','supervisor_assistant',null,now()),
 ('10000000-0000-0000-0000-0000000000b1','teacher',null,now()),
 ('10000000-0000-0000-0000-0000000000b2','teacher',null,now());
insert into memorization_ranges (teacher_id, kind, from_index, to_index, approved_by) values
 ('10000000-0000-0000-0000-0000000000b1','approved',1328,6236,'10000000-0000-0000-0000-0000000000a1'),
 ('10000000-0000-0000-0000-0000000000b2','approved',1,6236,'10000000-0000-0000-0000-0000000000a1');

-- ── Main supervisor creates halaqas ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select pg_temp.check(is_main_supervisor(), 'main supervisor recognised');
select create_halaqa('10000000-0000-0000-0000-0000000000b1','حلقة الهدى','boys',2::smallint,1::smallint,1::smallint) as h_boys \gset
select create_halaqa('10000000-0000-0000-0000-0000000000b2','حلقة النور','girls',3::smallint,2::smallint,3::smallint) as h_girls \gset
select pg_temp.expect_error($$select create_halaqa('10000000-0000-0000-0000-0000000000b1','x','women',4::smallint,1::smallint,1::smallint)$$,'حلقات السيدات');
reset role;

-- ── Guardian signs up and adds children ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false); set role authenticated;
select pg_temp.check(link_my_profile() is null, 'new phone has no profile yet');
select create_my_profile('محمد أحمد','m',1::smallint, 1985::smallint) is not null as ok \gset
select add_student('عمر محمد','m',2017::smallint,'[{"f":5673,"t":6236}]') as omar \gset
select add_student('فرح محمد','f',2011::smallint,'[{"f":4706,"t":6236}]') as farah \gset
select pg_temp.check((select status from students where id = :'omar') = 'awaiting_assessment', 'new child waits for assessment');
select pg_temp.check(claimed_juz(:'omar') = 1, 'claimed juz 30 = 1 juz');
select pg_temp.expect_error($$select add_student('سعيد','m',2017::smallint,'[{"f":10,"t":5}]')$$,'نطاق آيات غير صحيح');
select pg_temp.expect_error(format('select request_halaqa(%L,%L)', :'omar', :'h_boys'),'لم يُقيَّم');
select pg_temp.expect_error('update students set status = ''active''', 'permission denied');
reset role;

-- ── Teacher assesses in person ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select pg_temp.check(can_see_student(:'omar'), 'male teacher sees boy awaiting assessment');
select pg_temp.check(not can_see_student(:'farah'), 'male teacher cannot see girl aged 15 (female-teacher rule)');
select pg_temp.expect_error(format('select record_assessment(%L, ''[{"f":1,"t":7}]'', 3::smallint)', :'omar'),'خارج نطاق اعتمادك');
select record_assessment(:'omar', '[{"f":5673,"t":5800}]', 3::smallint, 'إتمام جزء عم', '2027-03-01');
select pg_temp.check(student_level_id(:'omar') = 1, 'omar level = مبتدئ');
select pg_temp.check((select status from students where id = :'omar') = 'assessed', 'status assessed');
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
select set_assistant('10000000-0000-0000-0000-0000000000a2', array['decide_requests']);
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a2',false); set role authenticated;
select decide_request(:'req_omar', true);
select pg_temp.check((select status from students where id = :'omar') = 'active', 'omar active after approval');
select pg_temp.expect_error(format('select transfer_student(%L,%L)', :'omar', :'h_girls'),'النقل للمشرف فقط');
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select decide_request(:'req_farah', true);
reset role;

-- ── Capacity 10: fill boys halaqa to 10, the 11th is refused (admin inserts bypass RPC but not triggers) ──
insert into students (student_type, guardian_id, full_name, gender, birth_year)
select 'child', (select id from profiles where phone='+201012345678'), 'طالب ' || g, 'm', 2016 from generate_series(1,10) g;
insert into memorization_ranges (student_id, kind, from_index, to_index, approved_by)
select id, 'approved', 6100, 6236, '10000000-0000-0000-0000-0000000000a1' from students where full_name like 'طالب %';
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
select pg_temp.expect_error('select supervisor_dashboard()','غير مسموح');
reset role;

-- ── Registration on behalf, then the owner claims the account by OTP ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000b1',false); set role authenticated;
select register_on_behalf('سيد عبده','01033334444','m',4::smallint,'[{"name":"يوسف سيد","gender":"m","birth_year":2019}]') as proxy \gset
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-0000000000c3','201033334444');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c3',false); set role authenticated;
select pg_temp.check(link_my_profile() = :'proxy', 'owner claimed the account created on his behalf');
select pg_temp.check((select count(*) from students) = 1, 'and sees his child');
reset role;

-- ── Settings change applies immediately; audit trail exists ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',false); set role authenticated;
select update_settings(16::smallint, 14::smallint);
select pg_temp.check(teacher_allowed_for('10000000-0000-0000-0000-0000000000b1', :'farah'), 'girl 15 allowed with male teacher when threshold = 16');
select update_settings(14::smallint, 14::smallint);
select pg_temp.expect_error(format('select transfer_student(%L,%L)', :'farah', :'h_boys'),'الحلقة لفئة أخرى');
select pg_temp.check((select (supervisor_dashboard()->>'full_halaqas')::int) = 1, 'dashboard: 1 full halaqa');
select pg_temp.check((select count(*) from audit_logs) > 20, 'audit log recorded ' || (select count(*) from audit_logs) || ' changes');
reset role;


-- ── Views respect visibility ──
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false); set role authenticated;
select pg_temp.check((select count(*) from student_overview) = 12, 'guardian overview shows his 12 students (2 + 10 test)');
select pg_temp.check((select halaqa_name from student_overview where id = :'omar') = 'حلقة الهدى', 'overview shows halaqa name and teacher');
select pg_temp.check((select teacher_name from student_overview where id = :'omar') is not null, 'teacher name visible to guardian');
select pg_temp.check((select seats_taken from halaqa_overview where name='حلقة الهدى') = 10, 'halaqa overview seats 10');
reset role;
\echo VIEWS PASSED
\echo ALL SCENARIOS PASSED
