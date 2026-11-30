-- Run ONCE in Supabase › SQL Editor, after the main supervisor has signed in to the app
-- with his phone number and created his profile. Replace the number below with his.
insert into public.user_roles (profile_id, role)
select id, 'supervisor_main' from public.profiles where phone = '+201111111111'
on conflict do nothing;
