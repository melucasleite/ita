-- End-to-end checks for the game rules and row-level security.
-- Runs in one transaction and rolls back, so the database is left untouched.
--   psql "$DB_URL" -f supabase/tests/game.sql
\set ON_ERROR_STOP on
\set QUIET on
\set mika  '11111111-1111-1111-1111-111111111111'
\set lucas '22222222-2222-2222-2222-222222222222'
\set other '33333333-3333-3333-3333-333333333333'

begin;

-- Start from an empty farm so existing local data cannot affect the counts.
-- (Rolled back with everything else.)
delete from public.households;

insert into auth.users (id, email) values
  (:'mika', 'mika@test.local'), (:'lucas', 'lucas@test.local'), (:'other', 'other@test.local');

create function pg_temp.login(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  select set_config('role', 'authenticated', true);
$$;

create function pg_temp.ok(p_condition boolean, p_what text) returns void language plpgsql as $$
begin
  if coalesce(p_condition, false) then
    raise notice 'ok - %', p_what;
  else
    raise exception 'FAILED - %', p_what;
  end if;
end $$;

-- Runs a statement as the current role and insists that it fails.
create function public.test_must_fail(p_sql text, p_what text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    raise notice 'ok - % (refused: %)', p_what, sqlerrm;
    return;
  end;
  raise exception 'FAILED - % (it was allowed)', p_what;
end $$;
grant execute on function public.test_must_fail(text, text) to authenticated, anon;

------------------------------------------------------------------------------
-- Pairing
------------------------------------------------------------------------------
select pg_temp.login(:'mika');
select public.create_household('Home', 'Mikaela', 'keeper', 'America/New_York') as hid \gset
select public.test_must_fail(
  $$select public.create_household('Second', 'Mikaela', 'keeper', 'UTC')$$,
  'one household per person');
reset role;
select invite_code as code, private.today_in(:'hid') as today
from public.households where id = :'hid' \gset

select pg_temp.login(:'lucas');
select public.test_must_fail($$select public.join_household('NOPE0000', 'Lucas')$$, 'bad invite code');
select public.join_household(lower(:'code'), 'Lucas') as joined \gset
reset role;
select pg_temp.ok(:'joined' = :'hid', 'caretaker joins with the invite code');
select pg_temp.ok(
  (select role from public.profiles where id = :'lucas') = 'caretaker',
  'the second person gets the remaining role');

select pg_temp.login(:'other');
select public.test_must_fail(
  format('select public.join_household(%L, %L)', :'code', 'Intruder'),
  'a third person cannot join');
select public.create_household('Elsewhere', 'Stranger', 'caretaker', 'Not/AZone') as other_hid \gset
reset role;
select pg_temp.ok(
  (select timezone from public.households where id = :'other_hid') = 'UTC',
  'unknown timezone falls back to UTC');

------------------------------------------------------------------------------
-- Chores and who may touch what
------------------------------------------------------------------------------
select pg_temp.login(:'mika');
insert into public.chores (household_id, title, category, points)
values (:'hid', 'Do the dishes', 'fed', 10) returning id as chore \gset
reset role;
select id as task from public.tasks where chore_id = :'chore' \gset
select pg_temp.ok(
  (select count(*) from public.tasks where chore_id = :'chore' and due_day = :'today') = 1,
  'a daily chore creates today''s task');
select pg_temp.ok(
  (select count(*) from public.events where kind = 'new_chore' and recipient = 'caretaker') = 1,
  'the caretaker is told about a new chore');

select pg_temp.login(:'lucas');
insert into public.chores (household_id, title, category) values (:'hid', 'Water the plants', 'garden');
select public.test_must_fail(
  format($$insert into public.chores (household_id, title, category) values (%L, 'Nap', 'cozy')$$, :'other_hid'),
  'caretaker cannot add chores to another household');
delete from public.chores;
select public.test_must_fail($$update public.pets set hearts = 9999$$, 'caretaker cannot write hearts');
select public.test_must_fail(
  $$insert into public.heart_ledger (household_id, delta, reason) select household_id, 500, 'gift' from public.pets$$,
  'caretaker cannot write the ledger');
update public.tasks set points = 500;
update public.chores set points = 100;
select public.test_must_fail(
  format($$insert into public.tasks (household_id, kind, title, category, points, due_day, due_at)
           values (%L, 'special', 'Free points', 'cozy', 500, current_date, now())$$, :'hid'),
  'caretaker cannot create tasks');
select public.test_must_fail($$select private.award(private.my_household(), 500, 'cozy', null, 'cheat')$$,
  'internal award function is not callable');
reset role;
select pg_temp.ok(
  (select count(*) from public.tasks where title = 'Water the plants' and due_day = :'today') = 1,
  'the caretaker can add a chore, and it lands on today''s list');
select pg_temp.ok(
  (select count(*) from public.events where kind = 'new_chore' and recipient = 'keeper'
     and title = 'Lucas added a chore: Water the plants') = 1,
  'the keeper is told about a chore the caretaker adds');
select pg_temp.ok(
  (select points from public.tasks where id = :'task') = 10
  and (select points from public.chores where id = :'chore') = 10
  and (select points from public.chores where title = 'Water the plants') = 10,
  'caretaker edits to points are silently ignored, even on his own chore');
select pg_temp.ok(
  (select count(*) from public.chores where household_id = :'hid') = 2,
  'caretaker cannot remove chores');

select pg_temp.login(:'mika');
update public.chores set points = 20 where title = 'Water the plants';
reset role;
select pg_temp.ok(
  (select points from public.tasks where title = 'Water the plants') = 20,
  'the keeper decides what the caretaker''s chore is worth');

select pg_temp.login(:'other');
select count(*) as seen_tasks from public.tasks \gset
select count(*) as seen_households from public.households \gset
select count(*) as seen_profiles from public.profiles \gset
select public.test_must_fail(
  format('select public.complete_task(%L)', :'task'), 'a stranger cannot complete our task');
reset role;
select pg_temp.ok(:seen_tasks = 0 and :seen_households = 1 and :seen_profiles = 1,
  'another household sees none of our rows');

set local role anon;
select public.test_must_fail($$select count(*) from public.households$$, 'signed-out reads are refused');
select public.test_must_fail($$select public.refresh_today()$$, 'signed-out calls are refused');
reset role;

------------------------------------------------------------------------------
-- Completing, hearts, touch-ups
------------------------------------------------------------------------------
select pg_temp.login(:'mika');
select public.test_must_fail(
  format('select public.complete_task(%L)', :'task'), 'keeper cannot complete tasks');
select public.test_must_fail(
  format($$select public.react_to_task(%L, 'heart')$$, :'task'), 'cannot heart an unfinished task');

select pg_temp.login(:'lucas');
select public.complete_task(:'task');
select public.test_must_fail(
  format('select public.complete_task(%L)', :'task'), 'cannot complete twice');
select public.test_must_fail(
  format($$select public.react_to_task(%L, 'heart')$$, :'task'), 'caretaker cannot heart his own work');
select xp, hearts, fed, streak, health, level from public.farm_state \gset s_
reset role;
select pg_temp.ok(:s_xp = 10 and :s_hearts = 10, 'completing pays hearts and XP');
select pg_temp.ok(:s_fed = 100, 'the matching need fills (70 + 30, capped at 100)');
select pg_temp.ok(:s_streak = 1 and :s_health = 100 and :s_level = 1, 'streak starts, health is perfect');
select pg_temp.ok(
  (select on_time and rewarded from public.tasks where id = :'task'), 'task marked on time and paid');

select pg_temp.login(:'mika');
select public.react_to_task(:'task', 'heart', 'Sparkling!', 5);
select public.test_must_fail(
  format($$select public.react_to_task(%L, 'heart')$$, :'task'), 'only one heart per task');
select public.react_to_task(:'task', 'touch_up', 'Missed a pan');
select pg_temp.login(:'lucas');
select public.complete_task(:'task');
reset role;
select pg_temp.ok(
  (select hearts = 15 and xp = 15 from public.pets where household_id = :'hid'),
  'a heart adds a bonus; redoing a touch-up does not pay twice');
select pg_temp.ok(
  (select count(*) from public.heart_ledger where household_id = :'hid') = 2
  and (select sum(delta) from public.heart_ledger where household_id = :'hid') = 15,
  'the ledger matches the balance');

------------------------------------------------------------------------------
-- Photo proof
------------------------------------------------------------------------------
select pg_temp.login(:'lucas');
select public.attach_photo(:'task', :'hid' || '/dishes.jpg');
select public.test_must_fail(
  format('select public.attach_photo(%L, %L)', :'task', :'other_hid' || '/sneaky.jpg'),
  'a photo must live in your own household folder');
insert into storage.objects (bucket_id, name) values ('proofs', :'hid' || '/dishes.jpg');
select public.test_must_fail(
  format($$insert into storage.objects (bucket_id, name) values ('proofs', %L)$$, :'other_hid' || '/sneaky.jpg'),
  'caretaker cannot upload into another household');
select pg_temp.login(:'mika');
select public.test_must_fail(
  format('select public.attach_photo(%L, %L)', :'task', :'hid' || '/mine.jpg'), 'keeper cannot attach photos');
select public.test_must_fail(
  format($$insert into storage.objects (bucket_id, name) values ('proofs', %L)$$, :'hid' || '/mine.jpg'),
  'keeper cannot upload photos');
select count(*) as keeper_sees from storage.objects where bucket_id = 'proofs' \gset
select pg_temp.login(:'other');
select count(*) as stranger_sees from storage.objects where bucket_id = 'proofs' \gset
reset role;
select pg_temp.ok(
  (select photo_path from public.tasks where id = :'task') = :'hid' || '/dishes.jpg',
  'caretaker attaches a photo to a finished task');
select pg_temp.ok(:keeper_sees = 1 and :stranger_sees = 0, 'the photo is visible to the household only');

------------------------------------------------------------------------------
-- Special tasks and evolution
------------------------------------------------------------------------------
select pg_temp.login(:'mika');
insert into public.tasks (household_id, kind, title, category, points, due_day, due_at)
select :'hid', 'special', 'Special ' || n, 'garden', 100, :'today', now() from generate_series(1, 3) n;
select public.test_must_fail(
  format($$insert into public.tasks (household_id, kind, title, category, points, due_day, due_at, rewarded)
           values (%L, 'special', 'Prepaid', 'cozy', 5, current_date, now(), true)$$, :'hid'),
  'tasks cannot be created already paid');
select pg_temp.login(:'lucas');
select public.complete_task(id) from public.tasks where kind = 'special';
reset role;
select pg_temp.ok(
  (select specials_done = 3 and stage = 1 and xp = 315 from public.pets where household_id = :'hid'),
  'three specials at level 4 evolve Ita to Bloom');
select pg_temp.ok(
  (select count(*) from public.redemptions where household_id = :'hid' and cost = 0) = 1,
  'evolution grants one free wish');
select pg_temp.ok(
  (select count(*) from public.events where household_id = :'hid' and kind = 'evolution') = 1
  and (select count(*) from public.events where household_id = :'hid' and kind = 'level_up') = 3,
  'evolution and level-ups are announced');

------------------------------------------------------------------------------
-- Time together is a chore like any other
------------------------------------------------------------------------------
select pg_temp.login(:'mika');
insert into public.chores (household_id, title, category, points)
values (:'hid', 'Evening walk', 'together', 20);
select public.test_must_fail(
  format($$insert into public.tasks (household_id, kind, title, category, points, due_day, due_at)
           values (%L, 'together', 'Old quest', 'together', 20, current_date, now())$$, :'hid'),
  'the both-phones quest can no longer be created');
select pg_temp.login(:'lucas');
select public.complete_task(id) from public.tasks where title = 'Evening walk';
reset role;
select pg_temp.ok(
  (select status = 'done' and kind = 'chore' from public.tasks where title = 'Evening walk')
  and (select hearts = 335 and together = 100 from public.pets where household_id = :'hid'),
  'the caretaker ticks off time together on his own, and it fills Together');

------------------------------------------------------------------------------
-- Surprise acts
------------------------------------------------------------------------------
select pg_temp.login(:'lucas');
select public.log_surprise_act('Fixed the squeaky door', 'garden') as surprise \gset
select public.test_must_fail(
  format('select public.award_surprise(%L, 100)', :'surprise'), 'caretaker cannot price his own surprise');
select pg_temp.login(:'mika');
select public.award_surprise(:'surprise', 15, 'My hero');
select public.test_must_fail(
  format('select public.award_surprise(%L, 15)', :'surprise'), 'a surprise is awarded once');
reset role;
select pg_temp.ok(
  (select hearts = 350 from public.pets where household_id = :'hid'), 'the keeper decides what a surprise is worth');

------------------------------------------------------------------------------
-- Rewards
------------------------------------------------------------------------------
select pg_temp.login(:'mika');
insert into public.rewards (household_id, title, cost) values (:'hid', 'Pick the movie', 50) returning id as movie \gset
insert into public.rewards (household_id, title, cost) values (:'hid', 'Weekend away', 5000) returning id as trip \gset
select pg_temp.login(:'lucas');
insert into public.rewards (household_id, title, suggested_by) values (:'hid', 'Game night', :'lucas') returning id as wish \gset
select public.test_must_fail(
  format($$insert into public.rewards (household_id, title, cost, suggested_by) values (%L, 'Cheap trip', 1, %L)$$, :'hid', :'lucas'),
  'caretaker cannot set a price');
update public.rewards set cost = 1;
select public.test_must_fail(format('select public.redeem_reward(%L)', :'wish'), 'unpriced wishes cannot be redeemed');
select public.test_must_fail(format('select public.redeem_reward(%L)', :'trip'), 'cannot redeem without enough hearts');
select public.redeem_reward(:'movie') as coupon \gset
select public.test_must_fail(format('select public.honor_redemption(%L)', :'coupon'), 'caretaker cannot honor his own coupon');
select pg_temp.login(:'mika');
select public.test_must_fail(format('select public.redeem_reward(%L)', :'movie'), 'keeper cannot redeem');
select public.honor_redemption(:'coupon');
select public.test_must_fail(format('select public.honor_redemption(%L)', :'coupon'), 'a coupon is honored once');
reset role;
select pg_temp.ok(
  (select hearts = 300 and xp = 350 from public.pets where household_id = :'hid'),
  'redeeming spends hearts but never XP');
select pg_temp.ok(
  (select cost from public.rewards where id = :'movie') = 50, 'caretaker price edits are ignored');
select pg_temp.ok(
  (select sum(delta) from public.heart_ledger where household_id = :'hid') = 300, 'ledger still matches');

------------------------------------------------------------------------------
-- Time travel: decay, streaks, health
------------------------------------------------------------------------------
update public.pets set fed = 100, needs_updated_at = now() - interval '18 hours' where household_id = :'hid';
select pg_temp.login(:'mika');
insert into public.chores (household_id, title, category, points) values
  (:'hid', 'Cook dinner', 'fed', 5), (:'hid', 'Take out trash', 'fresh', 5), (:'hid', 'Tidy desk', 'cozy', 5);
reset role;
update public.pets set streak = 5, streak_last_day = :'today'::date - 2, rainy_week = null
where household_id = :'hid';
select pg_temp.login(:'lucas');
select public.complete_task(id) from public.tasks where title = 'Cook dinner';
reset role;
select pg_temp.ok(
  (select abs(fed - 70) < 0.01 from public.pets where household_id = :'hid'),
  'Fed drains by half in 18 hours, then a 5-point chore adds 20');
select pg_temp.ok(
  (select streak = 6 and rainy_week is not null from public.pets where household_id = :'hid'),
  'one missed day is forgiven by the weekly rainy day');

update public.pets set streak_last_day = :'today'::date - 2 where household_id = :'hid';
select pg_temp.login(:'lucas');
select public.complete_task(id) from public.tasks where title = 'Take out trash';
reset role;
select pg_temp.ok(
  (select streak = 1 from public.pets where household_id = :'hid'),
  'a second miss in the same week resets the streak');

-- Yesterday's "Tidy desk" was missed; today's is still open and must not count yet.
insert into public.tasks (household_id, kind, title, category, points, due_day, due_at)
values (:'hid', 'chore', 'Tidy desk (yesterday)', 'cozy', 5, :'today'::date - 1, now() - interval '1 day');
select pg_temp.ok(
  (select health from public.farm_state where household_id = :'hid') = 80,
  'health is on-time chores over chores due (4 of 5)');

update public.chores set active = false where title = 'Tidy desk';
select pg_temp.ok(
  (select count(*) from public.tasks where title = 'Tidy desk') = 0,
  'pausing a chore removes its open task');
update public.chores set title = 'Do ALL the dishes' where id = :'chore';
select pg_temp.ok(
  (select title from public.tasks where id = :'task') = 'Do the dishes',
  'renaming a chore leaves finished tasks alone');

------------------------------------------------------------------------------
-- Maths parity with GameCore
------------------------------------------------------------------------------
select pg_temp.ok(
  public.level_for_xp(0) = 1 and public.level_for_xp(49) = 1 and public.level_for_xp(50) = 2
  and public.level_for_xp(125) = 3 and public.level_for_xp(11599) = 29
  and public.level_for_xp(11600) = 30 and public.level_for_xp(1000000) = 30,
  'level thresholds match GameCore');
select pg_temp.ok(
  public.stage_for(3, 3) = 0 and public.stage_for(3, 4) = 1 and public.stage_for(8, 9) = 2
  and public.stage_for(15, 16) = 3 and public.stage_for(25, 24) = 4 and public.stage_for(99, 10) = 2,
  'stage thresholds match GameCore');
select pg_temp.ok(
  private.need_fill(5) = 20 and private.need_fill(10) = 30 and private.need_fill(100) = 60,
  'need fill matches GameCore');

------------------------------------------------------------------------------
-- Push queue: digests, quiet hours, muting, reminders
------------------------------------------------------------------------------
select pg_temp.ok(
  (select count(*) from public.push_queue q where q.user_id = :'mika' and q.kind = 'task_done') = 1
  and (select batch from public.push_queue q where q.user_id = :'mika' and q.kind = 'task_done') = 8,
  'eight finished tasks reach the keeper as one digest');
select pg_temp.ok(
  (select title from public.push_queue q where q.user_id = :'mika' and q.kind = 'task_done')
    = 'Lucas finished 8 things',
  'the digest says how many');
select pg_temp.ok(
  (select count(*) from public.push_queue q where q.user_id = :'lucas' and q.kind = 'new_chore') = 1
  and (select batch from public.push_queue q where q.user_id = :'lucas' and q.kind = 'new_chore') = 5,
  'five new chores reach the caretaker as one notification');
select pg_temp.ok(
  (select count(*) from public.push_queue q where q.user_id = :'mika' and q.kind = 'new_chore') = 1,
  'and the one the caretaker added reaches the keeper');
select pg_temp.ok(
  not exists (
    select 1 from public.push_queue q join public.events e on e.title = q.title and e.kind = q.kind
    where q.user_id = e.actor_id),
  'nobody is notified about their own actions');
select pg_temp.ok(
  private.in_quiet_hours('23:30', '22:00', '07:00') and private.in_quiet_hours('06:59', '22:00', '07:00')
  and not private.in_quiet_hours('07:00', '22:00', '07:00') and not private.in_quiet_hours('12:00', '22:00', '07:00')
  and private.in_quiet_hours('13:00', '12:00', '14:00') and not private.in_quiet_hours('13:00', '09:00', '09:00'),
  'quiet hours wrap around midnight');

select pg_temp.login(:'lucas');
select public.register_push_token(repeat('ab', 32), 'sandbox');
select public.test_must_fail($$select public.register_push_token('not hex', 'sandbox')$$, 'bad device tokens are refused');
select public.test_must_fail($$select * from public.claim_pushes()$$, 'people cannot claim the push queue');
select public.test_must_fail($$select count(*) from public.push_queue$$, 'people cannot read the push queue');
select pg_temp.login(:'mika');
select public.register_push_token(repeat('cd', 32), 'sandbox');
reset role;

-- Make it the middle of the day for everyone, and mute one kind for Lucas.
update public.notification_prefs set quiet_start = '00:00', quiet_end = '00:00';
update public.notification_prefs set muted_kinds = '{heart}' where user_id = :'lucas';
select count(*) as claimed_now from public.claim_pushes() \gset
select pg_temp.ok(
  (select count(*) from public.push_queue where user_id = :'lucas' and kind = 'heart' and error = 'muted') = 1,
  'muted kinds are dropped');
select pg_temp.ok(
  (select count(*) from public.push_queue where kind = 'task_done' and sent_at is null) = 1,
  'the digest waits for its delay');
select pg_temp.ok(:claimed_now > 5, 'due notifications are handed over, one row per device');
select pg_temp.ok((select count(*) from public.claim_pushes()) = 0, 'and only once');

update public.notification_prefs set quiet_start = '00:00', quiet_end = '23:59:59';
update public.push_queue set send_after = now() - interval '1 minute' where sent_at is null;
select pg_temp.ok((select count(*) from public.claim_pushes()) = 0, 'nothing is delivered during quiet hours');
update public.notification_prefs set quiet_start = '00:00', quiet_end = '00:00';
select pg_temp.ok((select count(*) from public.claim_pushes()) = 3, 'all three waiting digests go out once quiet hours end');

-- Reminders
select count(*) as events_before from public.events where household_id = :'hid' \gset
update public.tasks set due_at = now() + interval '30 minutes', nudged_at = null
where household_id = :'hid' and status = 'open' and kind = 'chore';
update public.pets set fed = 5, needs_updated_at = now(), streak = 4, streak_last_day = :'today'::date - 1
where household_id = :'hid';
select private.cron_nudges();
select private.cron_nudges();
select pg_temp.ok(
  (select count(*) from public.events where household_id = :'hid' and kind = 'due_soon') = 1,
  'one due-soon reminder, not one per run');
select pg_temp.ok(
  (select title from public.events where household_id = :'hid' and kind = 'need_low') = 'Ita''s tummy is rumbling…',
  'a low need speaks in Ita''s voice, once');
select pg_temp.ok(
  (select count(*) from public.events where household_id = :'hid' and kind = 'streak_risk')
    = case when extract(hour from now() at time zone 'America/New_York') >= 19 then 1 else 0 end,
  'the streak reminder only comes in the evening');
select pg_temp.ok(
  (select count(*) from public.events where household_id = :'hid' and recipient = 'keeper' and id > 0
     and kind in ('due_soon', 'need_low', 'streak_risk')) = 0,
  'reminders never go to the keeper');

------------------------------------------------------------------------------
-- The keeper's own happiness
------------------------------------------------------------------------------
select pg_temp.login(:'lucas');
select public.test_must_fail(
  $$select public.set_happiness(5)$$, 'the caretaker cannot set the keeper''s happiness');
select public.test_must_fail(
  $$update public.pets set keeper_happiness = 5$$, 'nor write it straight into the table');
select pg_temp.login(:'mika');
select public.test_must_fail($$select public.set_happiness(6)$$, 'happiness stops at 5');
select public.test_must_fail($$select public.set_happiness(0)$$, 'and starts at 1');
select public.set_happiness(2, '  Long day at work  ');
select public.set_happiness(2, 'Long day at work');
select pg_temp.login(:'lucas');
select pg_temp.ok(
  (select keeper_happiness = 2 and keeper_happiness_note = 'Long day at work'
     and keeper_happiness_at is not null from public.farm_state),
  'the caretaker sees how the keeper feels, and why');
select pg_temp.login(:'mika');
select public.set_happiness(4);
reset role;
select pg_temp.ok(
  (select count(*) from public.events where household_id = :'hid' and kind = 'happiness') = 2,
  'saying the same thing twice tells nobody twice');
select pg_temp.ok(
  (select array_agg(title || ' / ' || body || ' / ' || batch) from public.push_queue
   where kind = 'happiness' and sent_at is null)
    = array['Mikaela is feeling happy / Things are good at home. / 2'],
  'the caretaker gets one notification, saying where the dial ended up');
select pg_temp.ok(
  (select user_id from public.push_queue where kind = 'happiness') = :'lucas',
  'and the keeper is not notified about herself');

rollback;
\echo ALL CHECKS PASSED
