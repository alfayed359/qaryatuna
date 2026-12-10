-- Storage for recorded recitations. Runs after the public schema (it uses its functions).
-- Files: bucket "recitations", path <student_id>/<file>. Private: read through signed links only.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('recitations', 'recitations', false, 10485760, array['audio/mp4','audio/m4a','audio/aac','audio/webm','audio/ogg','audio/mpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists recitations_read on storage.objects;
drop policy if exists recitations_upload on storage.objects;
drop policy if exists recitations_delete on storage.objects;
create policy recitations_read on storage.objects for select to authenticated
  using (bucket_id = 'recitations' and public.can_see_student(((storage.foldername(name))[1])::uuid));
create policy recitations_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'recitations' and public.can_record_for(((storage.foldername(name))[1])::uuid));
create policy recitations_delete on storage.objects for delete to authenticated
  using (bucket_id = 'recitations' and owner_id = auth.uid()::text);
