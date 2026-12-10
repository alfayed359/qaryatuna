-- Run ONCE in Supabase › SQL Editor, after you (the general manager) have signed in to the app
-- with your e-mail and created your profile. Replace the e-mail below with yours.
insert into public.user_roles (profile_id, role)
select id, 'admin' from public.profiles where email = lower('your.email@gmail.com')
on conflict do nothing;
select full_name, email, phone, 'admin' as role from public.profiles p
where exists (select 1 from public.user_roles r where r.profile_id = p.id and r.role = 'admin');
