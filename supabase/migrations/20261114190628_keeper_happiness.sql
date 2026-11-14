-- The keeper's own happiness: a number she sets herself, from 1 to 5, with an
-- optional line about why. It sits beside Ita's mood but is not computed from
-- anything, and it is the one indicator on the farm that chores cannot move.
--
-- It lives on the household's pet row so it travels with the rest of the farm
-- state and reaches the other phone live.

alter table public.pets
  add column keeper_happiness smallint check (keeper_happiness between 1 and 5),
  add column keeper_happiness_note text check (char_length(keeper_happiness_note) <= 140),
  add column keeper_happiness_at timestamptz;

create function private.set_happiness(p_level int, p_note text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid := private.my_household();
  v_note text := nullif(left(trim(coalesce(p_note, '')), 140), '');
  v_old_level smallint;
  v_old_note text;
begin
  if private.my_role() is distinct from 'keeper' then
    raise exception 'Only the keeper can set this';
  end if;
  if p_level is null or p_level not between 1 and 5 then
    raise exception 'Happiness goes from 1 to 5';
  end if;

  select keeper_happiness, keeper_happiness_note into v_old_level, v_old_note
  from public.pets where household_id = v_household for update;

  update public.pets set
    keeper_happiness = p_level, keeper_happiness_note = v_note,
    keeper_happiness_at = now(), updated_at = now()
  where household_id = v_household;

  -- Saying the same thing again refreshes the time but tells nobody.
  if v_old_level is distinct from p_level or v_old_note is distinct from v_note then
    perform private.add_event(v_household, v_uid, 'caretaker', 'happiness',
      format('%s is %s', private.name_of(v_uid), (array[
        'having a hard day', 'feeling a bit low', 'doing okay', 'feeling happy', 'over the moon'
      ])[p_level]),
      coalesce(v_note, (array[
        'Be gentle today. A hug comes before a chore.',
        'A little extra care would go a long way.',
        'Nothing to fix. Just so you know.',
        'Things are good at home.',
        'Whatever you are doing, keep doing it.'
      ])[p_level]),
      jsonb_build_object('level', p_level));
  end if;
end $$;

create function public.set_happiness(p_level int, p_note text default null)
returns void language sql set search_path = '' as $$
  select private.set_happiness(p_level, p_note)
$$;

revoke execute on function public.set_happiness(int, text) from public, anon;
grant execute on function public.set_happiness(int, text) to authenticated;
revoke execute on all functions in schema private from public, anon;
grant execute on function private.set_happiness(int, text) to authenticated;

-- The farm screen's one row now carries it too. (New columns go at the end, so
-- the view is replaced in place and keeps its grants.)
create or replace view public.farm_state with (security_invoker = true) as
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
  ), 100)::int as health,
  p.keeper_happiness, p.keeper_happiness_note, p.keeper_happiness_at
from public.pets p
cross join lateral (
  select (now() at time zone hh.timezone)::date as today
  from public.households hh where hh.id = p.household_id
) h;

-- Notifications: she may move the dial a few times before settling, so the
-- caretaker's phone waits two minutes and then hears only where it ended up.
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
          when 'happiness' then new.title
          else format('%s new chores on the list', batch + 1)
        end,
        body = case new.kind
          when 'task_done' then format('Latest: %s', new.body)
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
