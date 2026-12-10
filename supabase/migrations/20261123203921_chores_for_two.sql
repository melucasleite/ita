-- Two changes to who writes chores and to what quality time is.
--
-- 1. Either person can add a chore. Editing, pausing and removing one stay
--    with the keeper, so what a chore is worth is still hers to decide: she is
--    told about every chore the caretaker adds and can change it.
-- 2. Time together is an ordinary chore category. The quest that both phones
--    had to confirm is gone; a Together chore is ticked off like any other.

------------------------------------------------------------------------------
-- 1. The caretaker may add chores
------------------------------------------------------------------------------

drop policy "keeper adds chores" on public.chores;
create policy "members add chores" on public.chores
  for insert to authenticated
  with check (household_id = (select private.my_household()));

-- As before, except that a new chore is announced to whoever did not write it.
create or replace function private.sync_chore() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_tz text;
  v_uid uuid := auth.uid();
begin
  select timezone into v_tz from public.households where id = new.household_id;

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
    if private.my_role() = 'caretaker' then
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

------------------------------------------------------------------------------
-- 2. Time together becomes a regular chore
------------------------------------------------------------------------------

alter table public.chores drop constraint chores_category_check;

-- Quests still waiting become one-off chores, keeping their title, hearts and
-- time of day. One whose day has already passed moves to today: a quest used
-- to wait on the list until it was done, and a chore does not, so without this
-- it would vanish and count as missed. Nobody is notified; the list simply
-- shows them as chores from now on.
alter table public.chores disable trigger chores_sync;

do $$
declare
  t record;
  v_chore uuid;
  v_day date;
  v_time time;
begin
  for t in
    select k.id, k.household_id, k.title, k.points, k.due_day, k.due_at, h.timezone,
           (now() at time zone h.timezone)::date as today
    from public.tasks k
    join public.households h on h.id = k.household_id
    where k.kind = 'together' and k.status <> 'done'
  loop
    v_day := greatest(t.due_day, t.today);
    v_time := date_trunc('minute', t.due_at at time zone t.timezone)::time;
    -- A chore tops out at 100 hearts; the task itself keeps what was promised.
    insert into public.chores (household_id, title, category, points, recurrence, due_date, due_time)
    values (t.household_id, t.title, 'together', least(100, greatest(1, t.points)), 'once', v_day, v_time)
    returning id into v_chore;
    update public.tasks set
      kind = 'chore', chore_id = v_chore, due_day = v_day,
      due_at = (v_day + v_time) at time zone t.timezone
    where id = t.id;
  end loop;
end $$;

alter table public.chores enable trigger chores_sync;

-- Finished quests stay in the history as the chores they would be today.
update public.tasks set kind = 'chore' where kind = 'together';

-- The enum keeps its 'together' value (Postgres cannot drop one), but no task
-- may use it again.
alter table public.tasks add constraint tasks_kind_check check (kind <> 'together');

drop function public.confirm_together(uuid);
drop function private.confirm_together(uuid);

-- The two confirmation columns go too. The keeper's task policies mention
-- them, so those are restated without them (and without the quest kind).
drop policy "keeper adds special tasks" on public.tasks;
drop policy "keeper edits open tasks" on public.tasks;

alter table public.tasks
  drop column keeper_confirmed_at,
  drop column caretaker_confirmed_at;

create policy "keeper adds special tasks" on public.tasks
  for insert to authenticated
  with check (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper'
    and kind = 'special' and chore_id is null
    and status = 'open' and not rewarded and not hearted and bonus_points = 0
    and completed_at is null and completed_by is null);
create policy "keeper edits open tasks" on public.tasks
  for update to authenticated
  using (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper'
    and status = 'open' and not rewarded)
  with check (household_id = (select private.my_household())
    and status = 'open' and not rewarded and not hearted and bonus_points = 0
    and completed_at is null and completed_by is null);

-- Only special tasks are announced one by one now.
create or replace function private.announce_task() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.kind = 'special' then
    perform private.add_event(new.household_id, (select auth.uid()), 'caretaker', 'new_special',
      format('Special task: %s', new.title),
      format('Worth %s hearts, and it counts toward Ita''s next evolution.', new.points),
      jsonb_build_object('task_id', new.id));
  end if;
  return new;
end $$;

-- A surprise act may be quality time as well.
create or replace function private.log_surprise_act(p_title text, p_category public.need_kind) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_task uuid;
begin
  if private.my_role() is distinct from 'caretaker' then
    raise exception 'Only the caretaker can log a surprise act';
  end if;

  insert into public.tasks (
    household_id, kind, title, category, points, due_day, due_at,
    status, completed_at, completed_by, on_time)
  values (
    v_household, 'surprise', p_title, p_category, 0, private.today_in(v_household), now(),
    'done', now(), v_uid, true)
  returning id into v_task;

  perform private.bump_streak(v_household);
  perform private.add_event(v_household, v_uid, 'keeper', 'surprise',
    format('%s did something nice', private.name_of(v_uid)),
    format('"%s". Decide what it''s worth.', p_title),
    jsonb_build_object('task_id', v_task));
  return v_task;
end $$;
