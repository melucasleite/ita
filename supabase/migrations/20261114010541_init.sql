-- Mikaelagochi: schema, row-level security and game logic.
--
-- Two people share one household: the keeper (sets chores and rewards) and the
-- caretaker (does them). Anything that moves points goes through a function in
-- the `private` schema, so the client can never write hearts or XP directly.

create schema if not exists private;
grant usage on schema private to authenticated;
alter default privileges in schema private revoke execute on functions from public;

create type public.member_role as enum ('keeper', 'caretaker');
create type public.need_kind as enum ('cozy', 'fed', 'fresh', 'garden', 'together');
create type public.task_kind as enum ('chore', 'special', 'together', 'surprise');
create type public.task_status as enum ('open', 'done', 'touch_up');
create type public.recurrence as enum ('once', 'daily', 'weekly');

------------------------------------------------------------------------------
-- Tables
------------------------------------------------------------------------------

create table public.households (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 60),
  invite_code text not null unique,
  timezone text not null default 'UTC',
  created_at timestamptz not null default now()
);

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  household_id uuid not null references public.households (id) on delete cascade,
  role public.member_role not null,
  display_name text not null check (char_length(display_name) between 1 and 40),
  created_at timestamptz not null default now(),
  -- One keeper and one caretaker per household.
  unique (household_id, role)
);

-- Chore templates. Each produces one task per day it applies to.
create table public.chores (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id) on delete cascade,
  title text not null check (char_length(title) between 1 and 80),
  category public.need_kind not null check (category <> 'together'),
  points int not null default 10 check (points between 1 and 100),
  recurrence public.recurrence not null default 'daily',
  -- For weekly chores: 0 = Sunday … 6 = Saturday.
  weekdays smallint[] not null default '{}',
  -- For one-off chores.
  due_date date,
  due_time time not null default '21:00',
  active boolean not null default true,
  created_at timestamptz not null default now(),
  check (recurrence <> 'once' or due_date is not null)
);
create index chores_household_idx on public.chores (household_id);

-- Things to do on a given day: chore instances, special tasks, quality-time
-- quests and surprise acts of service.
create table public.tasks (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id) on delete cascade,
  chore_id uuid references public.chores (id) on delete set null,
  kind public.task_kind not null default 'chore',
  title text not null check (char_length(title) between 1 and 80),
  category public.need_kind not null,
  points int not null default 10 check (points between 0 and 500),
  due_day date not null,
  due_at timestamptz not null,
  status public.task_status not null default 'open',
  -- Points are paid once, even if the task is reopened for a touch-up.
  rewarded boolean not null default false,
  completed_at timestamptz,
  completed_by uuid references public.profiles (id) on delete set null,
  on_time boolean,
  hearted boolean not null default false,
  bonus_points int not null default 0 check (bonus_points between 0 and 50),
  note text check (char_length(note) <= 280),
  keeper_confirmed_at timestamptz,
  caretaker_confirmed_at timestamptz,
  nudged_at timestamptz,
  created_at timestamptz not null default now(),
  unique (chore_id, due_day)
);
create index tasks_household_day_idx on public.tasks (household_id, due_day);
create index tasks_completed_by_idx on public.tasks (completed_by);

create table public.pets (
  household_id uuid primary key references public.households (id) on delete cascade,
  name text not null default 'Mika',
  xp int not null default 0 check (xp >= 0),
  hearts int not null default 0 check (hearts >= 0),
  specials_done int not null default 0,
  stage smallint not null default 0,
  -- Need values as of needs_updated_at; they drain over time and are
  -- recomputed whenever something is completed.
  cozy double precision not null default 70,
  fed double precision not null default 70,
  fresh double precision not null default 70,
  garden double precision not null default 70,
  together double precision not null default 70,
  needs_updated_at timestamptz not null default now(),
  streak int not null default 0,
  streak_last_day date,
  rainy_week date,
  equipped jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table public.rewards (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id) on delete cascade,
  title text not null check (char_length(title) between 1 and 80),
  description text check (char_length(description) <= 280),
  -- Null while it is still a wishlist suggestion waiting for a price.
  cost int check (cost between 1 and 100000),
  suggested_by uuid references public.profiles (id) on delete set null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create index rewards_household_idx on public.rewards (household_id);
create index rewards_suggested_by_idx on public.rewards (suggested_by);

create table public.redemptions (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id) on delete cascade,
  reward_id uuid references public.rewards (id) on delete set null,
  title text not null,
  cost int not null,
  redeemed_by uuid references public.profiles (id) on delete set null,
  redeemed_at timestamptz not null default now(),
  honored_at timestamptz
);
create index redemptions_household_idx on public.redemptions (household_id, redeemed_at desc);
create index redemptions_reward_idx on public.redemptions (reward_id);
create index redemptions_redeemed_by_idx on public.redemptions (redeemed_by);

create table public.heart_ledger (
  id bigint generated always as identity primary key,
  household_id uuid not null references public.households (id) on delete cascade,
  delta int not null,
  reason text not null,
  task_id uuid references public.tasks (id) on delete set null,
  redemption_id uuid references public.redemptions (id) on delete set null,
  created_at timestamptz not null default now()
);
create index heart_ledger_household_idx on public.heart_ledger (household_id, created_at desc);
create index heart_ledger_task_idx on public.heart_ledger (task_id);
create index heart_ledger_redemption_idx on public.heart_ledger (redemption_id);

-- The shared feed, and the source of push notifications.
create table public.events (
  id bigint generated always as identity primary key,
  household_id uuid not null references public.households (id) on delete cascade,
  actor_id uuid references public.profiles (id) on delete set null,
  -- Who should be notified; null means both.
  recipient public.member_role,
  kind text not null,
  title text not null,
  body text,
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index events_household_idx on public.events (household_id, created_at desc);
create index events_actor_idx on public.events (actor_id);

create table public.push_tokens (
  token text primary key,
  user_id uuid not null references public.profiles (id) on delete cascade,
  environment text not null default 'production' check (environment in ('sandbox', 'production')),
  updated_at timestamptz not null default now()
);
create index push_tokens_user_idx on public.push_tokens (user_id);

create table public.notification_prefs (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  quiet_start time not null default '22:00',
  quiet_end time not null default '07:00',
  -- Event kinds this person has switched off.
  muted_kinds text[] not null default '{}',
  updated_at timestamptz not null default now()
);

------------------------------------------------------------------------------
-- Who am I?
------------------------------------------------------------------------------

create function private.my_household() returns uuid
language sql stable security definer set search_path = '' as $$
  select household_id from public.profiles where id = (select auth.uid())
$$;

create function private.my_role() returns public.member_role
language sql stable security definer set search_path = '' as $$
  select role from public.profiles where id = (select auth.uid())
$$;

create function private.name_of(p_user uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select display_name from public.profiles where id = p_user), 'Someone')
$$;

create function private.today_in(p_household uuid) returns date
language sql stable security definer set search_path = '' as $$
  select (now() at time zone timezone)::date from public.households where id = p_household
$$;

------------------------------------------------------------------------------
-- Game maths. These mirror the GameCore Swift package.
------------------------------------------------------------------------------

create function public.level_for_xp(p_xp int) returns int
language sql immutable set search_path = '' as $$
  select coalesce(max(l), 1)::int
  from generate_series(1, 30) as l
  where p_xp >= 50 * (l - 1) + 25 * (l - 1) * (l - 2) / 2
$$;

create function public.stage_for(p_specials int, p_level int) returns smallint
language sql immutable set search_path = '' as $$
  select (case
    when p_specials >= 25 and p_level >= 24 then 4
    when p_specials >= 15 and p_level >= 16 then 3
    when p_specials >= 8 and p_level >= 9 then 2
    when p_specials >= 3 and p_level >= 4 then 1
    else 0
  end)::smallint
$$;

create function private.need_decay_days(p_kind public.need_kind) returns double precision
language sql immutable set search_path = '' as $$
  select case p_kind
    when 'cozy' then 3 when 'fed' then 1.5 when 'fresh' then 3
    when 'garden' then 7 when 'together' then 4
  end::double precision
$$;

create function private.decayed(p_value double precision, p_kind public.need_kind, p_since timestamptz)
returns double precision
language sql stable set search_path = '' as $$
  select least(100, greatest(0,
    p_value - 100 * greatest(0, extract(epoch from now() - p_since))
      / (private.need_decay_days(p_kind) * 86400)))
$$;

create function private.need_fill(p_points int) returns double precision
language sql immutable set search_path = '' as $$
  select least(60, 10 + 2 * greatest(0, p_points))::double precision
$$;

------------------------------------------------------------------------------
-- Internal helpers (only called from other private functions)
------------------------------------------------------------------------------

create function private.add_event(
  p_household uuid, p_actor uuid, p_recipient public.member_role,
  p_kind text, p_title text, p_body text default null, p_payload jsonb default '{}'::jsonb
) returns void
language sql security definer set search_path = '' as $$
  insert into public.events (household_id, actor_id, recipient, kind, title, body, payload)
  values (p_household, p_actor, p_recipient, p_kind, p_title, p_body, p_payload)
$$;

-- Settle need decay up to now, then pay out points and fill one need.
create function private.award(
  p_household uuid, p_points int, p_category public.need_kind,
  p_task uuid, p_reason text, p_fill boolean default true
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_old_level int;
  v_new_level int;
  v_fill double precision := case when p_fill then private.need_fill(p_points) else 0 end;
begin
  select public.level_for_xp(xp) into v_old_level
  from public.pets where household_id = p_household for update;

  update public.pets set
    cozy = least(100, private.decayed(cozy, 'cozy', needs_updated_at)
      + case when p_category = 'cozy' then v_fill else 0 end),
    fed = least(100, private.decayed(fed, 'fed', needs_updated_at)
      + case when p_category = 'fed' then v_fill else 0 end),
    fresh = least(100, private.decayed(fresh, 'fresh', needs_updated_at)
      + case when p_category = 'fresh' then v_fill else 0 end),
    garden = least(100, private.decayed(garden, 'garden', needs_updated_at)
      + case when p_category = 'garden' then v_fill else 0 end),
    together = least(100, private.decayed(together, 'together', needs_updated_at)
      + case when p_category = 'together' then v_fill else 0 end),
    needs_updated_at = now(),
    xp = xp + p_points,
    hearts = hearts + p_points,
    updated_at = now()
  where household_id = p_household
  returning public.level_for_xp(xp) into v_new_level;

  if p_points <> 0 then
    insert into public.heart_ledger (household_id, delta, reason, task_id)
    values (p_household, p_points, p_reason, p_task);
  end if;

  if v_new_level > v_old_level then
    perform private.add_event(p_household, null, null, 'level_up',
      format('Mika reached level %s!', v_new_level),
      'Something new just unlocked on the farm.',
      jsonb_build_object('level', v_new_level));
  end if;
end $$;

-- Evolve Mika if she has earned it. Each evolution comes with a free coupon.
create function private.advance_stage(p_household uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_pet public.pets;
  v_stage smallint;
  v_names text[] := array['Sprout', 'Bloom', 'Farm Girl', 'Harvest Queen', 'Golden Mika'];
begin
  select * into v_pet from public.pets where household_id = p_household for update;
  v_stage := public.stage_for(v_pet.specials_done, public.level_for_xp(v_pet.xp));
  if v_stage > v_pet.stage then
    update public.pets set stage = v_stage, updated_at = now() where household_id = p_household;
    insert into public.redemptions (household_id, title, cost)
    values (p_household, format('Evolution wish (%s): any reward, on the house', v_names[v_stage + 1]), 0);
    perform private.add_event(p_household, null, null, 'evolution',
      format('Mika evolved into %s!', v_names[v_stage + 1]),
      'A free evolution wish is waiting in Rewards.',
      jsonb_build_object('stage', v_stage));
  end if;
end $$;

-- Daily streak with one forgiven "rainy day" per ISO week.
create function private.bump_streak(p_household uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_today date := private.today_in(p_household);
  v_week date := date_trunc('week', private.today_in(p_household))::date;
  v_pet public.pets;
begin
  select * into v_pet from public.pets where household_id = p_household for update;
  if v_pet.streak_last_day is not null and v_pet.streak_last_day >= v_today then
    return;
  elsif v_pet.streak_last_day = v_today - 1 then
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

-- Create today's tasks from chore templates. Safe to call as often as you like.
create function private.generate_tasks(p_household uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_tz text;
  v_today date;
begin
  select timezone, (now() at time zone timezone)::date into v_tz, v_today
  from public.households where id = p_household;

  insert into public.tasks (household_id, chore_id, kind, title, category, points, due_day, due_at)
  select c.household_id, c.id, 'chore', c.title, c.category, c.points, d.day,
         (d.day + c.due_time) at time zone v_tz
  from public.chores c
  cross join lateral (
    select case when c.recurrence = 'once' then c.due_date else v_today end as day
  ) d
  where c.household_id = p_household
    and c.active
    and (c.recurrence = 'daily'
      or c.recurrence = 'once'
      or (c.recurrence = 'weekly' and extract(dow from v_today)::int = any (c.weekdays)))
  on conflict (chore_id, due_day) do nothing;
end $$;

------------------------------------------------------------------------------
-- Triggers
------------------------------------------------------------------------------

-- Keep open tasks in step with their chore template.
create function private.sync_chore() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_tz text;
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
    perform private.add_event(new.household_id, (select auth.uid()), 'caretaker', 'new_chore',
      format('New chore: %s', new.title),
      format('Worth %s hearts.', new.points),
      jsonb_build_object('chore_id', new.id));
  end if;
  return new;
end $$;

create trigger chores_sync after insert or update on public.chores
for each row execute function private.sync_chore();

create function private.drop_chore_tasks() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.tasks where chore_id = old.id and status = 'open' and not rewarded;
  return old;
end $$;

create trigger chores_cleanup before delete on public.chores
for each row execute function private.drop_chore_tasks();

create function private.announce_task() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.kind = 'special' then
    perform private.add_event(new.household_id, (select auth.uid()), 'caretaker', 'new_special',
      format('Special task: %s', new.title),
      format('Worth %s hearts, and it counts toward Mika''s next evolution.', new.points),
      jsonb_build_object('task_id', new.id));
  elsif new.kind = 'together' then
    perform private.add_event(new.household_id, (select auth.uid()), 'caretaker', 'new_together',
      format('Time together: %s', new.title),
      'Mika loves it when you two spend time together.',
      jsonb_build_object('task_id', new.id));
  end if;
  return new;
end $$;

create trigger tasks_announce after insert on public.tasks
for each row execute function private.announce_task();

------------------------------------------------------------------------------
-- Actions. Each has a thin public wrapper further down.
------------------------------------------------------------------------------

create function private.create_household(
  p_name text, p_display_name text, p_role public.member_role, p_timezone text
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid;
  v_tz text := 'UTC';
begin
  if v_uid is null then raise exception 'Not signed in'; end if;
  if exists (select 1 from public.profiles where id = v_uid) then
    raise exception 'You already belong to a household';
  end if;
  if exists (select 1 from pg_catalog.pg_timezone_names where name = p_timezone) then
    v_tz := p_timezone;
  end if;

  insert into public.households (name, invite_code, timezone)
  values (p_name, upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8)), v_tz)
  returning id into v_household;

  insert into public.profiles (id, household_id, role, display_name)
  values (v_uid, v_household, p_role, p_display_name);
  insert into public.pets (household_id) values (v_household);
  insert into public.notification_prefs (user_id) values (v_uid);
  return v_household;
end $$;

create function private.join_household(p_code text, p_display_name text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid;
  v_role public.member_role;
begin
  if v_uid is null then raise exception 'Not signed in'; end if;
  if exists (select 1 from public.profiles where id = v_uid) then
    raise exception 'You already belong to a household';
  end if;

  select id into v_household from public.households
  where invite_code = upper(trim(p_code)) for update;
  if v_household is null then raise exception 'That invite code was not found'; end if;

  select r into v_role
  from unnest(enum_range(null::public.member_role)) as r
  where not exists (
    select 1 from public.profiles where household_id = v_household and role = r)
  limit 1;
  if v_role is null then raise exception 'This household already has two people'; end if;

  insert into public.profiles (id, household_id, role, display_name)
  values (v_uid, v_household, v_role, p_display_name);
  insert into public.notification_prefs (user_id) values (v_uid);
  perform private.add_event(v_household, v_uid, null, 'joined',
    format('%s joined the farm', p_display_name), 'Mika is doing a happy little dance.');
  return v_household;
end $$;

create function private.refresh_today() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_household uuid := private.my_household();
begin
  if v_household is null then raise exception 'No household'; end if;
  perform private.generate_tasks(v_household);
end $$;

create function private.complete_task(p_task uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_task public.tasks;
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

  perform private.add_event(v_household, v_uid, 'keeper', 'task_done',
    format('%s finished a %s', private.name_of(v_uid),
      case when v_task.kind = 'special' then 'special task' else 'chore' end),
    v_task.title, jsonb_build_object('task_id', v_task.id));
end $$;

-- The keeper's optional reactions: 'heart' (bonus points), 'touch_up' (gently
-- reopen) or 'note'.
create function private.react_to_task(
  p_task uuid, p_reaction text, p_note text default null, p_bonus int default 5
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_task public.tasks;
  v_bonus int := least(50, greatest(1, coalesce(p_bonus, 5)));
begin
  if private.my_role() is distinct from 'keeper' then
    raise exception 'Only the keeper can react to tasks';
  end if;
  select * into v_task from public.tasks
  where id = p_task and household_id = v_household for update;
  if not found then raise exception 'Task not found'; end if;
  if v_task.status <> 'done' then raise exception 'That task is not done yet'; end if;

  if p_reaction = 'heart' then
    if v_task.hearted then raise exception 'Already hearted'; end if;
    update public.tasks set hearted = true, bonus_points = v_bonus, note = coalesce(p_note, note)
    where id = p_task;
    perform private.award(v_household, v_bonus, v_task.category, v_task.id, 'heart', false);
    perform private.add_event(v_household, v_uid, 'caretaker', 'heart',
      format('%s sent a heart for "%s"', private.name_of(v_uid), v_task.title),
      coalesce(p_note, format('+%s bonus hearts', v_bonus)),
      jsonb_build_object('task_id', v_task.id, 'bonus', v_bonus));
  elsif p_reaction = 'touch_up' then
    if v_task.kind not in ('chore', 'special') then
      raise exception 'Only chores and special tasks can be reopened';
    end if;
    update public.tasks set status = 'touch_up', note = coalesce(p_note, note) where id = p_task;
    perform private.add_event(v_household, v_uid, 'caretaker', 'touch_up',
      format('"%s" could use a little touch-up', v_task.title),
      coalesce(p_note, 'No rush. Mika believes in you.'),
      jsonb_build_object('task_id', v_task.id));
  elsif p_reaction = 'note' then
    if coalesce(trim(p_note), '') = '' then raise exception 'The note is empty'; end if;
    update public.tasks set note = p_note where id = p_task;
    perform private.add_event(v_household, v_uid, 'caretaker', 'note',
      format('%s left a note on "%s"', private.name_of(v_uid), v_task.title), p_note,
      jsonb_build_object('task_id', v_task.id));
  else
    raise exception 'Unknown reaction';
  end if;
end $$;

-- Quality time only counts once both people have confirmed it.
create function private.confirm_together(p_task uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_role public.member_role := private.my_role();
  v_task public.tasks;
begin
  select * into v_task from public.tasks
  where id = p_task and household_id = v_household for update;
  if not found then raise exception 'Task not found'; end if;
  if v_task.kind <> 'together' then raise exception 'Not a time-together quest'; end if;
  if v_task.status = 'done' then raise exception 'Already done'; end if;

  if v_role = 'keeper' then
    update public.tasks set keeper_confirmed_at = coalesce(keeper_confirmed_at, now())
    where id = p_task returning * into v_task;
  else
    update public.tasks set caretaker_confirmed_at = coalesce(caretaker_confirmed_at, now())
    where id = p_task returning * into v_task;
  end if;

  if v_task.keeper_confirmed_at is not null and v_task.caretaker_confirmed_at is not null then
    update public.tasks set
      status = 'done', completed_at = now(), rewarded = true,
      on_time = private.today_in(v_household) <= due_day
    where id = p_task;
    perform private.award(v_household, v_task.points, 'together', v_task.id, 'together');
    perform private.bump_streak(v_household);
    perform private.add_event(v_household, null, null, 'together_done',
      format('Time together: %s', v_task.title),
      format('Mika is beaming. +%s hearts.', v_task.points),
      jsonb_build_object('task_id', v_task.id));
  else
    perform private.add_event(v_household, v_uid,
      (case when v_role = 'keeper' then 'caretaker' else 'keeper' end)::public.member_role,
      'together_waiting',
      format('Did you two do "%s"?', v_task.title),
      format('%s says yes. Tap to confirm.', private.name_of(v_uid)),
      jsonb_build_object('task_id', v_task.id));
  end if;
end $$;

-- The caretaker did something nice without being asked.
create function private.log_surprise_act(p_title text, p_category public.need_kind) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_task uuid;
begin
  if private.my_role() is distinct from 'caretaker' then
    raise exception 'Only the caretaker can log a surprise act';
  end if;
  if p_category = 'together' then raise exception 'Pick a household category'; end if;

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

create function private.award_surprise(p_task uuid, p_points int, p_note text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_task public.tasks;
  v_points int := least(100, greatest(1, coalesce(p_points, 10)));
begin
  if private.my_role() is distinct from 'keeper' then
    raise exception 'Only the keeper can award a surprise act';
  end if;
  select * into v_task from public.tasks
  where id = p_task and household_id = v_household for update;
  if not found then raise exception 'Task not found'; end if;
  if v_task.kind <> 'surprise' then raise exception 'Not a surprise act'; end if;
  if v_task.rewarded then raise exception 'Already awarded'; end if;

  update public.tasks set points = v_points, rewarded = true, note = coalesce(p_note, note)
  where id = p_task;
  perform private.award(v_household, v_points, v_task.category, v_task.id, 'surprise');
  perform private.advance_stage(v_household);
  perform private.add_event(v_household, v_uid, 'caretaker', 'surprise_awarded',
    format('%s loved "%s"', private.name_of(v_uid), v_task.title),
    coalesce(p_note, format('+%s hearts', v_points)),
    jsonb_build_object('task_id', v_task.id, 'points', v_points));
end $$;

create function private.redeem_reward(p_reward uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_reward public.rewards;
  v_hearts int;
  v_redemption uuid;
begin
  if private.my_role() is distinct from 'caretaker' then
    raise exception 'Only the caretaker can redeem rewards';
  end if;
  select * into v_reward from public.rewards
  where id = p_reward and household_id = v_household and active;
  if not found then raise exception 'Reward not found'; end if;
  if v_reward.cost is null then raise exception 'That reward has no price yet'; end if;

  select hearts into v_hearts from public.pets where household_id = v_household for update;
  if v_hearts < v_reward.cost then
    raise exception 'Not enough hearts yet (% of %)', v_hearts, v_reward.cost;
  end if;

  update public.pets set hearts = hearts - v_reward.cost, updated_at = now()
  where household_id = v_household;
  insert into public.redemptions (household_id, reward_id, title, cost, redeemed_by)
  values (v_household, v_reward.id, v_reward.title, v_reward.cost, v_uid)
  returning id into v_redemption;
  insert into public.heart_ledger (household_id, delta, reason, redemption_id)
  values (v_household, -v_reward.cost, 'redeem', v_redemption);

  perform private.add_event(v_household, v_uid, 'keeper', 'redeemed',
    format('%s redeemed: %s', private.name_of(v_uid), v_reward.title),
    format('For %s hearts. Mark it honored when it happens.', v_reward.cost),
    jsonb_build_object('redemption_id', v_redemption));
  return v_redemption;
end $$;

create function private.honor_redemption(p_redemption uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_title text;
begin
  if private.my_role() is distinct from 'keeper' then
    raise exception 'Only the keeper can honor a reward';
  end if;
  update public.redemptions set honored_at = now()
  where id = p_redemption and household_id = v_household and honored_at is null
  returning title into v_title;
  if not found then raise exception 'Nothing to honor'; end if;
  perform private.add_event(v_household, v_uid, 'caretaker', 'honored',
    format('Reward honored: %s', v_title), 'Enjoy it. You earned it.',
    jsonb_build_object('redemption_id', p_redemption));
end $$;

-- A little "thinking of you" from one phone to the other.
create function private.send_love(p_message text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_role public.member_role := private.my_role();
begin
  if v_household is null then raise exception 'No household'; end if;
  perform private.add_event(v_household, v_uid,
    (case when v_role = 'keeper' then 'caretaker' else 'keeper' end)::public.member_role,
    'love',
    format('%s is thinking of you', private.name_of(v_uid)),
    nullif(left(trim(coalesce(p_message, '')), 200), ''));
end $$;

create function private.set_equipped(p_equipped jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_household uuid := private.my_household();
begin
  if v_household is null then raise exception 'No household'; end if;
  if jsonb_typeof(p_equipped) <> 'object' or pg_column_size(p_equipped) > 2000 then
    raise exception 'Invalid outfit';
  end if;
  update public.pets set equipped = p_equipped, updated_at = now()
  where household_id = v_household;
end $$;

------------------------------------------------------------------------------
-- Public API: thin wrappers the app calls through PostgREST.
------------------------------------------------------------------------------

create function public.create_household(
  p_name text, p_display_name text, p_role public.member_role, p_timezone text
) returns uuid language sql set search_path = '' as $$
  select private.create_household(p_name, p_display_name, p_role, p_timezone)
$$;

create function public.join_household(p_code text, p_display_name text)
returns uuid language sql set search_path = '' as $$
  select private.join_household(p_code, p_display_name)
$$;

create function public.refresh_today() returns void language sql set search_path = '' as $$
  select private.refresh_today()
$$;

create function public.complete_task(p_task uuid) returns void language sql set search_path = '' as $$
  select private.complete_task(p_task)
$$;

create function public.react_to_task(
  p_task uuid, p_reaction text, p_note text default null, p_bonus int default 5
) returns void language sql set search_path = '' as $$
  select private.react_to_task(p_task, p_reaction, p_note, p_bonus)
$$;

create function public.confirm_together(p_task uuid) returns void language sql set search_path = '' as $$
  select private.confirm_together(p_task)
$$;

create function public.log_surprise_act(p_title text, p_category public.need_kind)
returns uuid language sql set search_path = '' as $$
  select private.log_surprise_act(p_title, p_category)
$$;

create function public.award_surprise(p_task uuid, p_points int, p_note text default null)
returns void language sql set search_path = '' as $$
  select private.award_surprise(p_task, p_points, p_note)
$$;

create function public.redeem_reward(p_reward uuid) returns uuid language sql set search_path = '' as $$
  select private.redeem_reward(p_reward)
$$;

create function public.honor_redemption(p_redemption uuid) returns void language sql set search_path = '' as $$
  select private.honor_redemption(p_redemption)
$$;

create function public.send_love(p_message text default null) returns void language sql set search_path = '' as $$
  select private.send_love(p_message)
$$;

create function public.set_equipped(p_equipped jsonb) returns void language sql set search_path = '' as $$
  select private.set_equipped(p_equipped)
$$;

-- Everything the farm screen needs in one row, including health: the share of
-- chores from the last 14 days that were done on time.
create view public.farm_state with (security_invoker = true) as
select
  p.household_id, p.name, p.xp, public.level_for_xp(p.xp) as level, p.hearts,
  p.specials_done, p.stage, p.cozy, p.fed, p.fresh, p.garden, p.together,
  p.needs_updated_at, p.streak, p.streak_last_day, p.rainy_week, p.equipped,
  coalesce((
    select round(100.0 * count(*) filter (where t.on_time) / nullif(count(*), 0))
    from public.tasks t
    where t.household_id = p.household_id
      and t.kind = 'chore'
      and t.due_day >= h.today - 14
      and (t.status <> 'open' or t.due_day < h.today)
  ), 100)::int as health
from public.pets p
cross join lateral (
  select (now() at time zone hh.timezone)::date as today
  from public.households hh where hh.id = p.household_id
) h;

------------------------------------------------------------------------------
-- Privileges: nothing by default, then exactly what the app needs.
------------------------------------------------------------------------------

revoke all on all tables in schema public from anon, authenticated;
revoke execute on all functions in schema public from public, anon;
revoke execute on all functions in schema private from public, anon;

grant select on public.households, public.pets, public.redemptions, public.heart_ledger,
  public.events, public.farm_state to authenticated;
grant select on public.profiles to authenticated;
grant update (display_name) on public.profiles to authenticated;
grant select, insert, update, delete on public.chores, public.tasks, public.rewards,
  public.push_tokens to authenticated;
grant select, insert, update on public.notification_prefs to authenticated;

grant execute on all functions in schema public to authenticated;
grant execute on function
  private.my_household(), private.my_role(),
  private.create_household(text, text, public.member_role, text),
  private.join_household(text, text),
  private.refresh_today(),
  private.complete_task(uuid),
  private.react_to_task(uuid, text, text, int),
  private.confirm_together(uuid),
  private.log_surprise_act(text, public.need_kind),
  private.award_surprise(uuid, int, text),
  private.redeem_reward(uuid),
  private.honor_redemption(uuid),
  private.send_love(text),
  private.set_equipped(jsonb)
to authenticated;

------------------------------------------------------------------------------
-- Row-level security
------------------------------------------------------------------------------

alter table public.households enable row level security;
alter table public.profiles enable row level security;
alter table public.chores enable row level security;
alter table public.tasks enable row level security;
alter table public.pets enable row level security;
alter table public.rewards enable row level security;
alter table public.redemptions enable row level security;
alter table public.heart_ledger enable row level security;
alter table public.events enable row level security;
alter table public.push_tokens enable row level security;
alter table public.notification_prefs enable row level security;

create policy "members read their household" on public.households
  for select to authenticated using (id = (select private.my_household()));

create policy "members read household profiles" on public.profiles
  for select to authenticated using (household_id = (select private.my_household()));
create policy "people rename themselves" on public.profiles
  for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

create policy "members read chores" on public.chores
  for select to authenticated using (household_id = (select private.my_household()));
create policy "keeper adds chores" on public.chores
  for insert to authenticated
  with check (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper');
create policy "keeper edits chores" on public.chores
  for update to authenticated
  using (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper')
  with check (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper');
create policy "keeper removes chores" on public.chores
  for delete to authenticated
  using (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper');

create policy "members read tasks" on public.tasks
  for select to authenticated using (household_id = (select private.my_household()));
-- The keeper may add special tasks and time-together quests, and edit or remove
-- anything that has not paid out yet. Completion always goes through functions.
create policy "keeper adds special tasks" on public.tasks
  for insert to authenticated
  with check (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper'
    and kind in ('special', 'together') and chore_id is null
    and status = 'open' and not rewarded and not hearted and bonus_points = 0
    and completed_at is null and completed_by is null
    and keeper_confirmed_at is null and caretaker_confirmed_at is null);
create policy "keeper edits open tasks" on public.tasks
  for update to authenticated
  using (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper'
    and status = 'open' and not rewarded)
  with check (household_id = (select private.my_household())
    and status = 'open' and not rewarded and not hearted and bonus_points = 0
    and completed_at is null and completed_by is null
    and keeper_confirmed_at is null and caretaker_confirmed_at is null);
create policy "keeper removes unpaid tasks" on public.tasks
  for delete to authenticated
  using (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper' and not rewarded);

create policy "members read the pet" on public.pets
  for select to authenticated using (household_id = (select private.my_household()));

create policy "members read rewards" on public.rewards
  for select to authenticated using (household_id = (select private.my_household()));
-- The keeper owns the catalog; the caretaker may only add unpriced suggestions.
create policy "keeper adds rewards, caretaker suggests" on public.rewards
  for insert to authenticated
  with check (household_id = (select private.my_household())
    and ((select private.my_role()) = 'keeper'
      or (cost is null and suggested_by = (select auth.uid()))));
create policy "keeper edits rewards" on public.rewards
  for update to authenticated
  using (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper')
  with check (household_id = (select private.my_household())
    and (select private.my_role()) = 'keeper');
create policy "keeper removes rewards, caretaker withdraws suggestions" on public.rewards
  for delete to authenticated
  using (household_id = (select private.my_household())
    and ((select private.my_role()) = 'keeper'
      or (cost is null and suggested_by = (select auth.uid()))));

create policy "members read redemptions" on public.redemptions
  for select to authenticated using (household_id = (select private.my_household()));
create policy "members read the ledger" on public.heart_ledger
  for select to authenticated using (household_id = (select private.my_household()));
create policy "members read the feed" on public.events
  for select to authenticated using (household_id = (select private.my_household()));

create policy "people manage their own push tokens" on public.push_tokens
  for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create policy "people read their own prefs" on public.notification_prefs
  for select to authenticated using (user_id = (select auth.uid()));
create policy "people create their own prefs" on public.notification_prefs
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy "people change their own prefs" on public.notification_prefs
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

------------------------------------------------------------------------------
-- Realtime: both phones stay in step.
------------------------------------------------------------------------------

alter publication supabase_realtime add table
  public.tasks, public.pets, public.events, public.rewards, public.redemptions,
  public.chores, public.profiles;
