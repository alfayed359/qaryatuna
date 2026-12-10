-- One-time update for a database installed before the switch to e-mail sign-in (11 Dec 2026).
-- Safe to run once; it keeps all existing data.
alter table public.profiles add column if not exists email text unique
  check (email = lower(email) and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$');

drop function if exists public.create_my_profile(text, char, int, int, smallint);
drop function if exists public.register_on_behalf(text, text, char, int, int, jsonb);

create or replace function public.egypt_phone(p text) returns text
language sql immutable as $$
  select case when d ~ '^1[0125][0-9]{8}$' then '+20' || d end
  from (select regexp_replace(regexp_replace(coalesce(p, ''), '\D', '', 'g'), '^(0020|20|0)', '') as d) x
$$;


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

revoke execute on function public.create_my_profile(text, text, char, int, int, smallint), public.set_claim_email(text, text),
  public.register_on_behalf(text, text, char, int, int, jsonb, text) from public, anon;
grant execute on function public.create_my_profile(text, text, char, int, int, smallint), public.set_claim_email(text, text),
  public.egypt_phone(text), public.register_on_behalf(text, text, char, int, int, jsonb, text) to authenticated;
select 'email login ready' as result;
