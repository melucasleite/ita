-- Optional photo proof: the caretaker can attach a picture to a finished task,
-- and both people in the household can see it.

alter table public.tasks add column photo_path text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('proofs', 'proofs', false, 5242880, array['image/jpeg'])
on conflict (id) do nothing;

-- Files live under a folder named after the household: <household id>/<file>.jpg
create policy "household sees its proof photos" on storage.objects
  for select to authenticated
  using (bucket_id = 'proofs'
    and (storage.foldername(name))[1] = (select private.my_household())::text);

create policy "caretaker uploads proof photos" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'proofs'
    and (storage.foldername(name))[1] = (select private.my_household())::text
    and (select private.my_role()) = 'caretaker');

create function private.attach_photo(p_task uuid, p_path text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_household uuid := private.my_household();
begin
  if private.my_role() is distinct from 'caretaker' then
    raise exception 'Only the caretaker can add a photo';
  end if;
  if p_path is null or p_path not like v_household::text || '/%' or p_path like '%..%' then
    raise exception 'That photo is not in your household''s folder';
  end if;
  update public.tasks set photo_path = p_path
  where id = p_task and household_id = v_household and status <> 'open';
  if not found then raise exception 'Finish the task before adding a photo'; end if;
end $$;

create function public.attach_photo(p_task uuid, p_path text)
returns void language sql set search_path = '' as $$
  select private.attach_photo(p_task, p_path)
$$;

revoke execute on function public.attach_photo(uuid, text) from public, anon;
grant execute on function public.attach_photo(uuid, text) to authenticated;
revoke execute on all functions in schema private from public, anon;
grant execute on function private.attach_photo(uuid, text) to authenticated;
