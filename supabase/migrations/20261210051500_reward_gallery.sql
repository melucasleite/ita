-- Rewards become a gallery, and hearts stop being a currency.
--
-- Hearts now only ever count up, like XP. A reward unlocks at every 1,000
-- hearts and at every evolution. The keeper decides what each reward is and
-- how she gives it: a photo she takes, a doodle she draws or a special
-- message. She can choose now and fulfil it later, and edit it afterwards.
--
-- The old priced catalog and its coupons are retired: every redemption is
-- deleted and the hearts spent on them go back, so hearts equal XP again.

------------------------------------------------------------------------------
-- The gallery
------------------------------------------------------------------------------

create table public.gifts (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id) on delete cascade,
  -- What unlocked it: a heart milestone (threshold = 1000, 2000, ...) or an
  -- evolution (threshold = the stage reached, 1 to 4).
  source text not null check (source in ('hearts', 'stage')),
  threshold int not null check (threshold > 0),
  unlocked_at timestamptz not null default now(),
  -- Chosen by the keeper. Null until she picks.
  kind text check (kind in ('photo', 'doodle', 'message')),
  title text check (char_length(title) <= 80),
  message text check (char_length(message) <= 1000),
  image_path text,
  completed_at timestamptz,
  updated_at timestamptz not null default now(),
  unique (household_id, source, threshold)
);

alter table public.gifts enable row level security;
create policy "members read gifts" on public.gifts
  for select to authenticated
  using (household_id = (select private.my_household()));
grant select on public.gifts to authenticated;
alter publication supabase_realtime add table public.gifts;

-- Photos and doodles live under a folder named after the household.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('gifts', 'gifts', false, 5242880, array['image/jpeg', 'image/png'])
on conflict (id) do nothing;

create policy "household sees its gift pictures" on storage.objects
  for select to authenticated
  using (bucket_id = 'gifts'
    and (storage.foldername(name))[1] = (select private.my_household())::text);

create policy "keeper uploads gift pictures" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'gifts'
    and (storage.foldername(name))[1] = (select private.my_household())::text
    and (select private.my_role()) = 'keeper');

------------------------------------------------------------------------------
-- Unlocking follows the hearts and the stage, both ways
------------------------------------------------------------------------------

-- Whenever hearts or the stage change, every milestone reached has a reward.
-- If an undo takes a milestone back, a reward she has not touched yet goes
-- with it; one she has already chosen or given stays.
create function private.sync_gifts() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_names text[] := array['Sprout', 'Bloom', 'Farm Girl', 'Harvest Queen', 'Golden Ita'];
  v_keeper text;
  v_id uuid;
  m int;
begin
  select display_name into v_keeper from public.profiles
  where household_id = new.household_id and role = 'keeper' limit 1;
  v_keeper := coalesce(v_keeper, 'The keeper');

  for m in 1 .. new.hearts / 1000 loop
    insert into public.gifts (household_id, source, threshold)
    values (new.household_id, 'hearts', m * 1000)
    on conflict do nothing
    returning id into v_id;
    if v_id is not null then
      perform private.add_event(new.household_id, null, null, 'gift_unlocked',
        format('A reward unlocked at %s hearts!', to_char(m * 1000, 'FM999,999')),
        format('%s picks what it is: a photo, a doodle or a special message.', v_keeper),
        jsonb_build_object('gift_id', v_id));
      v_id := null;
    end if;
  end loop;

  for m in 1 .. new.stage loop
    insert into public.gifts (household_id, source, threshold)
    values (new.household_id, 'stage', m)
    on conflict do nothing
    returning id into v_id;
    if v_id is not null then
      perform private.add_event(new.household_id, null, null, 'gift_unlocked',
        format('A reward unlocked: Ita became %s!', v_names[m + 1]),
        format('%s picks what it is: a photo, a doodle or a special message.', v_keeper),
        jsonb_build_object('gift_id', v_id));
      v_id := null;
    end if;
  end loop;

  with gone as (
    delete from public.gifts
    where household_id = new.household_id and kind is null and completed_at is null
      and ((source = 'hearts' and threshold > new.hearts)
        or (source = 'stage' and threshold > new.stage))
    returning id
  )
  delete from public.events e using gone
  where e.household_id = new.household_id and e.kind = 'gift_unlocked'
    and e.payload ->> 'gift_id' = gone.id::text;

  return new;
end $$;

create trigger pets_sync_gifts after insert or update of hearts, stage on public.pets
for each row execute function private.sync_gifts();

-- The keeper chooses, fulfils or edits a reward. Choosing alone leaves it
-- pending; p_complete gives it. A reward that has been given stays given.
create function private.save_gift(
  p_gift uuid, p_kind text, p_title text, p_message text, p_image_path text, p_complete boolean
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_gift public.gifts;
  v_title text := nullif(btrim(coalesce(p_title, '')), '');
  v_message text := nullif(btrim(coalesce(p_message, '')), '');
  v_was_given boolean;
begin
  if private.my_role() is distinct from 'keeper' then
    raise exception 'Only the keeper chooses and gives rewards';
  end if;
  select * into v_gift from public.gifts
  where id = p_gift and household_id = v_household for update;
  if not found then raise exception 'Reward not found'; end if;
  v_was_given := v_gift.completed_at is not null;
  if p_kind is null or p_kind not in ('photo', 'doodle', 'message') then
    raise exception 'Pick a photo, a doodle or a message';
  end if;
  if p_image_path is not null
    and (p_image_path not like v_household::text || '/%' or p_image_path like '%..%') then
    raise exception 'That picture is not in your household''s folder';
  end if;

  update public.gifts set
    kind = p_kind,
    title = v_title,
    message = v_message,
    image_path = case when p_kind = 'message' then null else p_image_path end,
    completed_at = case when p_complete or completed_at is not null then coalesce(completed_at, now()) end,
    updated_at = now()
  where id = p_gift
  returning * into v_gift;

  if v_gift.completed_at is not null then
    if v_gift.kind = 'message' and v_gift.message is null then
      raise exception 'Write the message first';
    end if;
    if v_gift.kind <> 'message' and v_gift.image_path is null then
      raise exception 'Add the picture first';
    end if;
  end if;

  if p_complete and not v_was_given then
    perform private.add_event(v_household, v_uid, 'caretaker', 'gift_given',
      format('%s gave you a reward: %s', private.name_of(v_uid),
        coalesce(v_title, case p_kind when 'photo' then 'a photo' when 'doodle' then 'a doodle' else 'a message' end)),
      'Open Rewards to see it.',
      jsonb_build_object('gift_id', p_gift));
  end if;
end $$;

create function public.save_gift(
  p_gift uuid, p_kind text, p_title text, p_message text, p_image_path text, p_complete boolean
) returns void language sql set search_path = '' as $$
  select private.save_gift(p_gift, p_kind, p_title, p_message, p_image_path, p_complete)
$$;

revoke execute on function public.save_gift(uuid, text, text, text, text, boolean) from public, anon;
grant execute on function public.save_gift(uuid, text, text, text, text, boolean) to authenticated;
revoke execute on all functions in schema private from public, anon;
grant execute on function private.save_gift(uuid, text, text, text, text, boolean) to authenticated;

------------------------------------------------------------------------------
-- Evolving no longer hands out a coupon; the trigger above unlocks a reward
------------------------------------------------------------------------------

create or replace function private.advance_stage(p_household uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_pet public.pets;
  v_stage smallint;
  v_names text[] := array['Sprout', 'Bloom', 'Farm Girl', 'Harvest Queen', 'Golden Ita'];
begin
  select * into v_pet from public.pets where household_id = p_household for update;
  v_stage := public.stage_for(v_pet.specials_done, public.level_for_xp(v_pet.xp));
  if v_stage > v_pet.stage then
    update public.pets set stage = v_stage, updated_at = now() where household_id = p_household;
    perform private.add_event(p_household, null, null, 'evolution',
      format('Ita evolved into %s!', v_names[v_stage + 1]),
      'A new reward unlocked in Rewards.',
      jsonb_build_object('stage', v_stage));
  end if;
end $$;

-- Hearts cannot be spent any more.
create or replace function private.redeem_reward(p_reward uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'Hearts are no longer spent. Rewards unlock on their own now, so update the app.';
end $$;

------------------------------------------------------------------------------
-- Undo: hearts are never spent, and unlocked rewards follow the trigger
------------------------------------------------------------------------------

create or replace function private.undo_task(p_task uuid) returns void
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
    if v_task.kind = 'special' then v_special := 1; end if;

    v_level := public.level_for_xp(v_pet.xp - v_paid);
    v_stage := least(v_pet.stage, public.stage_for(v_pet.specials_done - v_special, v_level));

    -- Settle the needs up to now, take the hearts and XP back, then the need.
    -- A reward unlocked by this goes back too, unless the keeper has started on it.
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
      or (pq.kind = 'gift_unlocked'
        and not exists (select 1 from public.gifts g where g.id::text = pq.payload ->> 'gift_id'))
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

------------------------------------------------------------------------------
-- Retire the coupons and give the hearts back
------------------------------------------------------------------------------

delete from public.heart_ledger where redemption_id is not null or reason = 'redeem';
delete from public.redemptions;
delete from public.rewards;

-- Hearts equal XP from here on. This also fires the trigger, which unlocks
-- every reward already earned.
update public.pets set hearts = xp, updated_at = now();
