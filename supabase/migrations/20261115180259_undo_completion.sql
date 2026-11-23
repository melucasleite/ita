-- Undo for a finished chore or special task, for the times "Done" is tapped by
-- accident. The caretaker can take back something finished today, and the game
-- goes back to exactly where it was: the hearts and XP, the need it filled, the
-- streak, even an evolution if that tap caused one.
--
-- To put things back exactly, a completion now leaves a small record of what it
-- changed. The records live in the private schema, which the API never exposes.

-- What one completion changed on the task and on Ita's needs.
create table private.completions (
  task_id uuid primary key references public.tasks (id) on delete cascade,
  prev_status public.task_status not null,
  -- True when it was a touch-up being redone, which pays nothing a second time.
  prev_rewarded boolean not null,
  prev_completed_at timestamptz,
  prev_completed_by uuid references public.profiles (id) on delete set null,
  prev_on_time boolean,
  -- How much the need really rose (less than the nominal fill if it hit 100).
  need_gain double precision not null default 0
);
alter table private.completions enable row level security;

-- The streak as it stood before the first finished thing of a day moved it.
create table private.streak_before (
  household_id uuid primary key references public.households (id) on delete cascade,
  day date not null,
  streak int not null,
  streak_last_day date,
  rainy_week date
);
alter table private.streak_before enable row level security;

revoke all on private.completions, private.streak_before from public, anon, authenticated;

-- One need's value right now, with the time since it was last settled drained off.
create function private.need_now(p_household uuid, p_kind public.need_kind)
returns double precision
language sql security definer set search_path = '' as $$
  select private.decayed(
    case p_kind
      when 'cozy' then cozy when 'fed' then fed when 'fresh' then fresh
      when 'garden' then garden else together
    end, p_kind, needs_updated_at)
  from public.pets where household_id = p_household
$$;

-- As before, and it now remembers what the streak was before today moved it.
create or replace function private.bump_streak(p_household uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_today date := private.today_in(p_household);
  v_week date := date_trunc('week', private.today_in(p_household))::date;
  v_pet public.pets;
begin
  select * into v_pet from public.pets where household_id = p_household for update;
  if v_pet.streak_last_day is not null and v_pet.streak_last_day >= v_today then
    return;
  end if;

  insert into private.streak_before (household_id, day, streak, streak_last_day, rainy_week)
  values (p_household, v_today, v_pet.streak, v_pet.streak_last_day, v_pet.rainy_week)
  on conflict (household_id) do update set
    day = excluded.day, streak = excluded.streak,
    streak_last_day = excluded.streak_last_day, rainy_week = excluded.rainy_week;

  if v_pet.streak_last_day = v_today - 1 then
    update public.pets set streak = streak + 1, streak_last_day = v_today
    where household_id = p_household;
  elsif v_pet.streak_last_day = v_today - 2 and v_pet.rainy_week is distinct from v_week then
    update public.pets set streak = streak + 1, streak_last_day = v_today, rainy_week = v_week
    where household_id = p_household;
  else
    update public.pets set streak = 1, streak_last_day = v_today
    where household_id = p_household;
  end if;
end $$;

-- As before, and it now records what it changed so that it can be undone.
create or replace function private.complete_task(p_task uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_task public.tasks;
  v_need_before double precision;
begin
  if private.my_role() is distinct from 'caretaker' then
    raise exception 'Only the caretaker can complete tasks';
  end if;
  select * into v_task from public.tasks
  where id = p_task and household_id = v_household for update;
  if not found then raise exception 'Task not found'; end if;
  if v_task.kind not in ('chore', 'special') then
    raise exception 'This kind of task is confirmed, not completed';
  end if;
  if v_task.status = 'done' then raise exception 'Already done'; end if;

  perform 1 from public.pets where household_id = v_household for update;
  v_need_before := private.need_now(v_household, v_task.category);

  update public.tasks set
    status = 'done', completed_at = now(), completed_by = v_uid, rewarded = true,
    on_time = coalesce(on_time, private.today_in(v_household) <= due_day)
  where id = p_task;

  if not v_task.rewarded then
    perform private.award(v_household, v_task.points, v_task.category, v_task.id, v_task.kind::text);
    if v_task.kind = 'special' then
      update public.pets set specials_done = specials_done + 1 where household_id = v_household;
    end if;
    perform private.advance_stage(v_household);
  end if;
  perform private.bump_streak(v_household);

  insert into private.completions (
    task_id, prev_status, prev_rewarded, prev_completed_at, prev_completed_by, prev_on_time, need_gain)
  values (
    p_task, v_task.status, v_task.rewarded, v_task.completed_at, v_task.completed_by, v_task.on_time,
    greatest(0, private.need_now(v_household, v_task.category) - v_need_before))
  on conflict (task_id) do update set
    prev_status = excluded.prev_status, prev_rewarded = excluded.prev_rewarded,
    prev_completed_at = excluded.prev_completed_at, prev_completed_by = excluded.prev_completed_by,
    prev_on_time = excluded.prev_on_time, need_gain = excluded.need_gain;

  perform private.add_event(v_household, v_uid, 'keeper', 'task_done',
    format('%s finished a %s', private.name_of(v_uid),
      case when v_task.kind = 'special' then 'special task' else 'chore' end),
    v_task.title, jsonb_build_object('task_id', v_task.id));
end $$;

-- Takes a completion back. Only the caretaker, only for something finished
-- today, and never if the hearts it paid have already been spent.
create function private.undo_task(p_task uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_tz text;
  v_today date;
  v_task public.tasks;
  v_was private.completions;
  v_pet public.pets;
  v_paid int := 0;
  v_special int := 0;
  v_level int;
  v_stage smallint;
  v_wishes uuid[];
  v_wish_used boolean;
  q record;
  v_left int;
  v_latest public.events;
begin
  if private.my_role() is distinct from 'caretaker' then
    raise exception 'Only the caretaker can undo a finished task';
  end if;
  select * into v_task from public.tasks
  where id = p_task and household_id = v_household for update;
  if not found then raise exception 'Task not found'; end if;
  if v_task.kind not in ('chore', 'special') then
    raise exception 'Only chores and special tasks can be undone';
  end if;
  if v_task.status <> 'done' then raise exception 'That task is not done'; end if;

  select timezone, (now() at time zone timezone)::date into v_tz, v_today
  from public.households where id = v_household;
  if (v_task.completed_at at time zone v_tz)::date is distinct from v_today then
    raise exception 'Only something finished today can be undone';
  end if;
  select * into v_was from private.completions where task_id = p_task;
  if not found then raise exception 'This one can no longer be undone'; end if;

  select * into v_pet from public.pets where household_id = v_household for update;
  v_level := public.level_for_xp(v_pet.xp);
  v_stage := v_pet.stage;

  if not v_was.prev_rewarded then
    -- Everything the task has paid: its own points and any bonus heart.
    select coalesce(sum(delta), 0) into v_paid from public.heart_ledger where task_id = p_task;
    if v_paid > v_pet.hearts then
      raise exception 'Those hearts have already been spent, so this one stays done';
    end if;
    if v_task.kind = 'special' then v_special := 1; end if;

    v_level := public.level_for_xp(v_pet.xp - v_paid);
    v_stage := least(v_pet.stage, public.stage_for(v_pet.specials_done - v_special, v_level));
    if v_stage < v_pet.stage then
      -- Ita evolved because of this. The evolution goes back too, and so does
      -- the free wish it came with, unless that wish has already been used.
      select array_agg(w.id), bool_or(w.honored_at is not null) into v_wishes, v_wish_used
      from (
        -- The wish for each form she is losing (the newest, if it was ever re-earned).
        select distinct on (r.title) r.id, r.honored_at
        from public.redemptions r
        where r.household_id = v_household and r.reward_id is null and r.cost = 0
          and r.redeemed_by is null
          and r.title like any ((array[
            'Evolution wish (Bloom)%', 'Evolution wish (Farm Girl)%',
            'Evolution wish (Harvest Queen)%', 'Evolution wish (Golden %'
          ])[v_stage + 1 : v_pet.stage])
        order by r.title, r.redeemed_at desc
      ) w;
      if coalesce(v_wish_used, false) then
        raise exception 'Ita evolved because of this one and the wish has been used, so it stays done';
      end if;
    end if;

    -- Settle the needs up to now, take the hearts and XP back, then the need.
    perform private.award(v_household, -v_paid, v_task.category, p_task, 'undo', false);
    update public.pets set
      cozy = greatest(0, cozy - case when v_task.category = 'cozy' then v_was.need_gain else 0 end),
      fed = greatest(0, fed - case when v_task.category = 'fed' then v_was.need_gain else 0 end),
      fresh = greatest(0, fresh - case when v_task.category = 'fresh' then v_was.need_gain else 0 end),
      garden = greatest(0, garden - case when v_task.category = 'garden' then v_was.need_gain else 0 end),
      together = greatest(0, together - case when v_task.category = 'together' then v_was.need_gain else 0 end),
      specials_done = specials_done - v_special,
      stage = v_stage,
      updated_at = now()
    where household_id = v_household;

    if v_stage < v_pet.stage then
      delete from public.redemptions where id = any (v_wishes);
    end if;
  end if;

  update public.tasks set
    status = v_was.prev_status,
    rewarded = v_was.prev_rewarded,
    completed_at = v_was.prev_completed_at,
    completed_by = v_was.prev_completed_by,
    on_time = v_was.prev_on_time,
    hearted = hearted and v_was.prev_rewarded,
    bonus_points = case when v_was.prev_rewarded then bonus_points else 0 end,
    photo_path = case when v_was.prev_rewarded then photo_path else null end
  where id = p_task;
  delete from private.completions where task_id = p_task;

  -- If that was the only thing finished today, the streak goes back as well.
  if not exists (
    select 1 from public.tasks
    where household_id = v_household and completed_at is not null
      and (completed_at at time zone v_tz)::date = v_today
  ) then
    update public.pets p set
      streak = s.streak, streak_last_day = s.streak_last_day, rainy_week = s.rainy_week,
      updated_at = now()
    from private.streak_before s
    where p.household_id = v_household and s.household_id = v_household
      and s.day = v_today and p.streak_last_day = v_today;
    delete from private.streak_before where household_id = v_household and day = v_today;
  end if;

  -- The diary forgets it: the "finished" entry, a heart sent for it, and any
  -- level-up or evolution that is no longer true.
  delete from public.events
  where household_id = v_household
    and ((kind = 'task_done' and id = (
            select max(id) from public.events
            where household_id = v_household and kind = 'task_done'
              and payload ->> 'task_id' = p_task::text))
      or (kind = 'heart' and payload ->> 'task_id' = p_task::text and not v_was.prev_rewarded)
      or (kind = 'level_up' and (payload ->> 'level')::int > v_level)
      or (kind = 'evolution' and (payload ->> 'stage')::int > v_stage));

  -- Notifications that have not gone out yet are corrected to match.
  delete from public.push_queue pq
  using public.profiles pr
  where pr.id = pq.user_id and pr.household_id = v_household and pq.sent_at is null
    and ((pq.kind = 'level_up' and (pq.payload ->> 'level')::int > v_level)
      or (pq.kind = 'evolution' and (pq.payload ->> 'stage')::int > v_stage)
      or (pq.kind = 'heart' and pq.payload ->> 'task_id' = p_task::text and not v_was.prev_rewarded));

  for q in
    select pq.id, pq.created_at from public.push_queue pq
    join public.profiles pr on pr.id = pq.user_id
    where pr.household_id = v_household and pq.kind = 'task_done' and pq.sent_at is null
  loop
    select count(*) into v_left from public.events
    where household_id = v_household and kind = 'task_done' and created_at >= q.created_at;
    if v_left = 0 then
      delete from public.push_queue where id = q.id;
    else
      select * into v_latest from public.events
      where household_id = v_household and kind = 'task_done' and created_at >= q.created_at
      order by id desc limit 1;
      update public.push_queue set
        batch = v_left,
        title = case when v_left = 1 then v_latest.title
          else format('%s finished %s things', private.name_of(v_latest.actor_id), v_left) end,
        body = case when v_left = 1 then v_latest.body else format('Latest: %s', v_latest.body) end,
        payload = v_latest.payload
      where id = q.id;
    end if;
  end loop;
end $$;

create function public.undo_task(p_task uuid) returns void language sql set search_path = '' as $$
  select private.undo_task(p_task)
$$;

revoke execute on function public.undo_task(uuid) from public, anon;
grant execute on function public.undo_task(uuid) to authenticated;
revoke execute on all functions in schema private from public, anon;
grant execute on function private.undo_task(uuid) to authenticated;
