-- Either person can now edit, pause, resume or remove a chore, not only add one.
--
-- The keeper still has the last word on what a chore is worth: she is told
-- about every change the caretaker makes, and can change it back. Her own
-- edits stay quiet, as before. Tasks themselves are untouched by this: the
-- caretaker still cannot write points, hearts or a finished task directly.

------------------------------------------------------------------------------
-- 1. Who may write chores
------------------------------------------------------------------------------

drop policy "keeper edits chores" on public.chores;
create policy "members edit chores" on public.chores
  for update to authenticated
  using (household_id = (select private.my_household()))
  with check (household_id = (select private.my_household()));

drop policy "keeper removes chores" on public.chores;
create policy "members remove chores" on public.chores
  for delete to authenticated
  using (household_id = (select private.my_household()));

------------------------------------------------------------------------------
-- 2. The keeper hears about what the caretaker changes
------------------------------------------------------------------------------

-- As before, plus a diary line for the keeper when the caretaker edits,
-- pauses or resumes a chore.
create or replace function private.sync_chore() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_tz text;
  v_uid uuid := auth.uid();
  v_by_caretaker boolean := private.my_role() = 'caretaker';
begin
  select timezone into v_tz from public.households where id = new.household_id;

  if tg_op = 'UPDATE' and v_by_caretaker and new is distinct from old then
    perform private.add_event(new.household_id, v_uid, 'keeper', 'chore_changed',
      format(
        case
          when old.active and not new.active then '%s paused a chore: %s'
          when new.active and not old.active then '%s resumed a chore: %s'
          else '%s changed a chore: %s'
        end,
        private.name_of(v_uid), new.title),
      case
        when old.active and not new.active then 'It is off the list until one of you resumes it.'
        when new.points <> old.points then
          format('Now worth %s hearts (it was %s). You can change that under Routine.', new.points, old.points)
        when new.title <> old.title then
          format('It was called "%s". Still worth %s hearts.', old.title, new.points)
        else format('Still worth %s hearts. Have a look under Routine.', new.points)
      end,
      jsonb_build_object('chore_id', new.id));
  end if;

  if not new.active then
    delete from public.tasks where chore_id = new.id and status = 'open' and not rewarded;
    return new;
  end if;

  if tg_op = 'UPDATE' then
    if new.recurrence = 'once' then
      update public.tasks set due_day = new.due_date
      where chore_id = new.id and status = 'open' and not rewarded;
    end if;
    update public.tasks set
      title = new.title, category = new.category, points = new.points,
      due_at = (due_day + new.due_time) at time zone v_tz
    where chore_id = new.id and status = 'open' and not rewarded;
  end if;

  perform private.generate_tasks(new.household_id);

  if tg_op = 'INSERT' then
    if v_by_caretaker then
      perform private.add_event(new.household_id, v_uid, 'keeper', 'new_chore',
        format('%s added a chore: %s', private.name_of(v_uid), new.title),
        format('Worth %s hearts. You can change that under Routine.', new.points),
        jsonb_build_object('chore_id', new.id));
    else
      perform private.add_event(new.household_id, v_uid, 'caretaker', 'new_chore',
        format('New chore: %s', new.title),
        format('Worth %s hearts.', new.points),
        jsonb_build_object('chore_id', new.id));
    end if;
  end if;
  return new;
end $$;

-- As before, plus a diary line for the keeper when the caretaker removes a chore.
create or replace function private.drop_chore_tasks() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  delete from public.tasks where chore_id = old.id and status = 'open' and not rewarded;
  if private.my_role() = 'caretaker' then
    perform private.add_event(old.household_id, v_uid, 'keeper', 'chore_changed',
      format('%s removed a chore: %s', private.name_of(v_uid), old.title),
      format('It was worth %s hearts.', old.points),
      jsonb_build_object('chore_id', old.id));
  end if;
  return old;
end $$;

------------------------------------------------------------------------------
-- 3. Several changes in a row reach her phone as one notification
------------------------------------------------------------------------------

-- As before, with 'chore_changed' joining the kinds that wait and are counted.
create or replace function private.enqueue_push() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_wait interval;
begin
  -- Kinds that tend to arrive in bursts wait a little and are sent as one notification.
  v_wait := case new.kind
    when 'task_done' then interval '10 minutes'
    when 'new_chore' then interval '2 minutes'
    when 'chore_changed' then interval '2 minutes'
    when 'happiness' then interval '2 minutes'
  end;

  for r in
    select id from public.profiles
    where household_id = new.household_id
      and (new.recipient is null or role = new.recipient)
      and id is distinct from new.actor_id
  loop
    if v_wait is not null then
      update public.push_queue set
        batch = batch + 1,
        title = case new.kind
          when 'task_done' then format('%s finished %s things', private.name_of(new.actor_id), batch + 1)
          when 'chore_changed' then format('%s made %s changes to the chores', private.name_of(new.actor_id), batch + 1)
          when 'happiness' then new.title
          else format('%s new chores on the list', batch + 1)
        end,
        body = case new.kind
          when 'task_done' then format('Latest: %s', new.body)
          when 'chore_changed' then 'Have a look under Routine.'
          when 'happiness' then new.body
          else 'Have a look when you get a moment.'
        end,
        payload = case when new.kind = 'happiness' then new.payload else payload end
      where id = (
        select id from public.push_queue
        where user_id = r.id and kind = new.kind and sent_at is null
        order by id desc limit 1);
      if found then continue; end if;
    end if;

    insert into public.push_queue (user_id, kind, title, body, payload, send_after)
    values (r.id, new.kind, new.title, new.body, new.payload, now() + coalesce(v_wait, interval '0'));
  end loop;
  return new;
end $$;

-- A keeper who switched off "chores your partner adds" does not want to hear
-- about the changes either; the app shows the two as one switch.
update public.notification_prefs n set
  muted_kinds = n.muted_kinds || 'chore_changed'::text
from public.profiles p
where p.id = n.user_id and p.role = 'keeper'
  and 'new_chore' = any (n.muted_kinds)
  and not 'chore_changed' = any (n.muted_kinds);
