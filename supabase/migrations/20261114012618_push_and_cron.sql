-- Push notifications and the scheduled jobs that feed them.
--
-- Every row in `events` fans out to `push_queue`, one row per person who should
-- hear about it. The `send-push` edge function claims due rows and delivers them
-- to APNs. Chatty kinds are batched into a digest, and nothing is delivered
-- during a person's quiet hours.

create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;

create table public.push_queue (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null,
  title text not null,
  body text,
  payload jsonb not null default '{}'::jsonb,
  -- How many events this one notification stands for.
  batch int not null default 1,
  send_after timestamptz not null default now(),
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  error text
);
create index push_queue_pending_idx on public.push_queue (send_after) where sent_at is null;
create index push_queue_user_idx on public.push_queue (user_id);

-- Only the service role (the edge function) touches the queue.
alter table public.push_queue enable row level security;
revoke all on public.push_queue from anon, authenticated;

------------------------------------------------------------------------------
-- Events -> queue
------------------------------------------------------------------------------

create function private.enqueue_push() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_wait interval;
begin
  -- Kinds that tend to arrive in bursts wait a little and are sent as one digest.
  v_wait := case new.kind
    when 'task_done' then interval '10 minutes'
    when 'new_chore' then interval '2 minutes'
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
          else format('%s new chores on the list', batch + 1)
        end,
        body = case new.kind
          when 'task_done' then format('Latest: %s', new.body)
          else 'Have a look when you get a moment.'
        end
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

create trigger events_enqueue_push after insert on public.events
for each row execute function private.enqueue_push();

------------------------------------------------------------------------------
-- Queue -> edge function
------------------------------------------------------------------------------

-- Ask the edge function to deliver whatever is due. Does nothing until the
-- function's URL and shared secret have been stored in Vault:
--   select vault.create_secret('https://<ref>.supabase.co/functions/v1/send-push', 'push_hook_url');
--   select vault.create_secret('<same value as the PUSH_HOOK_SECRET function secret>', 'push_hook_secret');
create function private.kick_push() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_url text;
  v_secret text;
begin
  if not exists (
    select 1 from public.push_queue where sent_at is null and send_after <= now()
  ) then
    return;
  end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'push_hook_url';
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'push_hook_secret';
  if v_url is null or v_secret is null then return; end if;

  perform net.http_post(
    url := v_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_secret),
    body := '{}'::jsonb);
end $$;

create function private.kick_push_trigger() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.kick_push();
  return null;
end $$;

create trigger push_queue_kick after insert on public.push_queue
for each statement execute function private.kick_push_trigger();

create function private.in_quiet_hours(p_now time, p_start time, p_end time) returns boolean
language sql immutable set search_path = '' as $$
  select case
    when p_start = p_end then false
    when p_start < p_end then p_now >= p_start and p_now < p_end
    else p_now >= p_start or p_now < p_end
  end
$$;

-- Hands the edge function everything that is due, one row per device, and marks
-- it sent. Notifications for muted kinds are dropped; ones that fall in quiet
-- hours simply wait until morning.
create function public.claim_pushes(p_limit int default 100)
returns table (
  queue_id bigint, device_token text, apns_environment text,
  push_title text, push_body text, push_kind text, push_payload jsonb
)
language plpgsql security definer set search_path = '' as $$
begin
  update public.push_queue q set sent_at = now(), error = 'muted'
  from public.notification_prefs n
  where q.sent_at is null and n.user_id = q.user_id and q.kind = any (n.muted_kinds);

  return query
  with due as (
    select q.id
    from public.push_queue q
    join public.profiles p on p.id = q.user_id
    join public.households h on h.id = p.household_id
    left join public.notification_prefs n on n.user_id = q.user_id
    where q.sent_at is null
      and q.send_after <= now()
      and not private.in_quiet_hours(
        (now() at time zone h.timezone)::time,
        coalesce(n.quiet_start, '22:00'), coalesce(n.quiet_end, '07:00'))
    order by q.id
    limit p_limit
    for update of q skip locked
  ),
  claimed as (
    update public.push_queue q set sent_at = now()
    from due where q.id = due.id
    returning q.id, q.user_id, q.title, q.body, q.kind, q.payload
  )
  select c.id, t.token, t.environment, c.title, c.body, c.kind, c.payload
  from claimed c
  join public.push_tokens t on t.user_id = c.user_id;
end $$;

revoke execute on function public.claim_pushes(int) from public, anon, authenticated;
grant execute on function public.claim_pushes(int) to service_role;

-- A phone registers its device token. A token belongs to whoever used it last.
create function private.register_push_token(p_token text, p_environment text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if not exists (select 1 from public.profiles where id = v_uid) then
    raise exception 'No household';
  end if;
  if p_token !~ '^[0-9a-f]{32,200}$' then raise exception 'Invalid device token'; end if;
  insert into public.push_tokens (token, user_id, environment)
  values (p_token, v_uid, p_environment)
  on conflict (token) do update
    set user_id = excluded.user_id, environment = excluded.environment, updated_at = now();
end $$;

create function public.register_push_token(p_token text, p_environment text)
returns void language sql set search_path = '' as $$
  select private.register_push_token(p_token, p_environment)
$$;

revoke execute on function public.register_push_token(text, text) from public, anon;
grant execute on function public.register_push_token(text, text) to authenticated;
grant execute on function private.register_push_token(text, text) to authenticated;

------------------------------------------------------------------------------
-- Scheduled jobs
------------------------------------------------------------------------------

create function private.cron_generate() returns void
language plpgsql security definer set search_path = '' as $$
declare
  r record;
begin
  for r in select id from public.households loop
    perform private.generate_tasks(r.id);
  end loop;
end $$;

-- Gentle reminders for the caretaker, always in Mika's voice and never more
-- than a few a day.
create function private.cron_nudges() returns void
language plpgsql security definer set search_path = '' as $$
declare
  r record;
begin
  -- Something is due within the hour: one reminder, however many chores.
  for r in
    select t.household_id, count(*) as n, min(t.title) as first_title, array_agg(t.id) as ids
    from public.tasks t
    where t.status <> 'done' and t.kind in ('chore', 'special') and t.nudged_at is null
      and t.due_at > now() and t.due_at <= now() + interval '60 minutes'
    group by t.household_id
  loop
    perform private.add_event(r.household_id, null, 'caretaker', 'due_soon',
      case when r.n = 1 then format('"%s" is due within the hour', r.first_title)
           else format('%s chores are due within the hour', r.n) end,
      'Mika is cheering you on.',
      jsonb_build_object('count', r.n));
    update public.tasks set nudged_at = now() where id = any (r.ids);
  end loop;

  -- Mika's lowest need has dropped under 20%: at most one of these every 20 hours.
  for r in
    select p.household_id, p.name, n.kind
    from public.pets p
    cross join lateral (
      select v.kind, v.value
      from (values
        ('cozy'::public.need_kind, private.decayed(p.cozy, 'cozy', p.needs_updated_at)),
        ('fed', private.decayed(p.fed, 'fed', p.needs_updated_at)),
        ('fresh', private.decayed(p.fresh, 'fresh', p.needs_updated_at)),
        ('garden', private.decayed(p.garden, 'garden', p.needs_updated_at)),
        ('together', private.decayed(p.together, 'together', p.needs_updated_at))
      ) as v (kind, value)
      order by v.value
      limit 1
    ) n
    where n.value < 20
      and exists (
        select 1 from public.profiles pr
        where pr.household_id = p.household_id and pr.role = 'caretaker')
      and not exists (
        select 1 from public.events e
        where e.household_id = p.household_id and e.kind = 'need_low'
          and e.created_at > now() - interval '20 hours')
  loop
    perform private.add_event(r.household_id, null, 'caretaker', 'need_low',
      case r.kind
        when 'fed' then format('%s''s tummy is rumbling…', r.name)
        when 'cozy' then format('%s keeps tripping over things', r.name)
        when 'fresh' then format('%s is running out of clean socks', r.name)
        when 'garden' then 'The garden is looking a bit wild'
        else format('%s misses you two spending time together', r.name)
      end,
      case r.kind
        when 'fed' then 'A kitchen chore would fix that.'
        when 'cozy' then 'A little tidying goes a long way.'
        when 'fresh' then 'Laundry or trash day, perhaps?'
        when 'garden' then 'Any repair or errand will perk it up.'
        else 'Plan a little time together.'
      end,
      jsonb_build_object('need', r.kind));
  end loop;

  -- A streak worth keeping, nothing done yet today, and it is evening.
  for r in
    select p.household_id, p.streak
    from public.pets p
    join public.households h on h.id = p.household_id
    where p.streak >= 2
      and p.streak_last_day = (now() at time zone h.timezone)::date - 1
      and extract(hour from now() at time zone h.timezone) >= 19
      and not exists (
        select 1 from public.events e
        where e.household_id = p.household_id and e.kind = 'streak_risk'
          and (e.created_at at time zone h.timezone)::date = (now() at time zone h.timezone)::date)
  loop
    perform private.add_event(r.household_id, null, 'caretaker', 'streak_risk',
      format('Keep your %s-day streak going', r.streak),
      'One small thing today is all it takes.',
      jsonb_build_object('streak', r.streak));
  end loop;
end $$;

select cron.schedule('mika-generate-tasks', '5 * * * *', $$select private.cron_generate()$$);
select cron.schedule('mika-nudges', '*/15 * * * *', $$select private.cron_nudges()$$);
select cron.schedule('mika-deliver-push', '* * * * *', $$select private.kick_push()$$);

revoke execute on all functions in schema private from public, anon;
