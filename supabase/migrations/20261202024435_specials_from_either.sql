-- Either person can now add a special task, and change one that is still open.
--
-- As with chores, the keeper is told about every special task the caretaker
-- adds or changes, and can change it back or remove it. Her own edits stay
-- quiet. Removing a special task, and everything about a task that has been
-- finished or paid, stays where it was: the caretaker still cannot write
-- hearts, or touch a chore's task directly.

------------------------------------------------------------------------------
-- 1. Who may write special tasks
------------------------------------------------------------------------------

drop policy "keeper adds special tasks" on public.tasks;
create policy "members add special tasks" on public.tasks
  for insert to authenticated
  with check (household_id = (select private.my_household())
    and kind = 'special' and chore_id is null
    and status = 'open' and not rewarded and not hearted and bonus_points = 0
    and completed_at is null and completed_by is null);

-- The keeper's rule, restated with her role in the second half as well.
-- Postgres accepts a new row that passes ANY update policy's check, so without
-- that, her looser check would also wave through the caretaker's rows.
drop policy "keeper edits open tasks" on public.tasks;
create policy "keeper edits open tasks" on public.tasks
  for update to authenticated
  using (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper'
    and status = 'open' and not rewarded)
  with check (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper'
    and status = 'open' and not rewarded and not hearted and bonus_points = 0
    and completed_at is null and completed_by is null);

-- The caretaker's rule reaches special tasks only: a chore's task follows its chore.
create policy "caretaker edits open special tasks" on public.tasks
  for update to authenticated
  using (household_id = (select private.my_household())
    and (select private.my_role()) = 'caretaker'
    and kind = 'special' and chore_id is null
    and status = 'open' and not rewarded)
  with check (household_id = (select private.my_household())
    and (select private.my_role()) = 'caretaker'
    and kind = 'special' and chore_id is null
    and status = 'open' and not rewarded and not hearted and bonus_points = 0
    and completed_at is null and completed_by is null);

------------------------------------------------------------------------------
-- 2. Each person hears about what the other adds
------------------------------------------------------------------------------

create or replace function private.announce_task() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if new.kind = 'special' then
    if private.my_role() = 'caretaker' then
      perform private.add_event(new.household_id, v_uid, 'keeper', 'new_special',
        format('%s added a special task: %s', private.name_of(v_uid), new.title),
        format('Worth %s hearts, and it counts toward Ita''s next evolution. Hold it on the list to change it.', new.points),
        jsonb_build_object('task_id', new.id));
    else
      perform private.add_event(new.household_id, v_uid, 'caretaker', 'new_special',
        format('Special task: %s', new.title),
        format('Worth %s hearts, and it counts toward Ita''s next evolution.', new.points),
        jsonb_build_object('task_id', new.id));
    end if;
  end if;
  return new;
end $$;

------------------------------------------------------------------------------
-- 3. The keeper hears about what the caretaker changes
------------------------------------------------------------------------------

-- A diary line for the keeper, of the same kind as a changed chore, so the
-- two share a notification switch and several in a row arrive as one.
create function private.announce_task_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if private.my_role() = 'caretaker' then
    perform private.add_event(new.household_id, v_uid, 'keeper', 'chore_changed',
      format('%s changed a special task: %s', private.name_of(v_uid), new.title),
      case
        when new.points <> old.points then
          format('Now worth %s hearts (it was %s). Hold it on the list to change it.', new.points, old.points)
        when new.title <> old.title then
          format('It was called "%s". Still worth %s hearts.', old.title, new.points)
        else format('Still worth %s hearts.', new.points)
      end,
      jsonb_build_object('task_id', new.id));
  end if;
  return new;
end $$;

-- Only a real change to what the task is, while it is still open. Finishing,
-- undoing and reminding all leave these columns alone.
create trigger tasks_announce_change
after update of title, category, points, due_day, due_at on public.tasks
for each row
when (new.kind = 'special' and new.status = 'open'
  and (new.title, new.category, new.points, new.due_day, new.due_at)
    is distinct from (old.title, old.category, old.points, old.due_day, old.due_at))
execute function private.announce_task_change();

-- A keeper who switched off "chores your partner adds or changes" does not
-- want to hear about his special tasks either; the app shows them as one switch.
update public.notification_prefs n set
  muted_kinds = n.muted_kinds || 'new_special'::text
from public.profiles p
where p.id = n.user_id and p.role = 'keeper'
  and 'new_chore' = any (n.muted_kinds)
  and not 'new_special' = any (n.muted_kinds);
