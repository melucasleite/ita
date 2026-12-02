-- The caretaker can now remove a reward from the catalog, not only withdraw
-- his own unpriced wish.
--
-- Adding and pricing rewards stay with the keeper. She is told about each
-- reward he removes and can add it again. Coupons already redeemed keep their
-- own title and price, so removing a reward takes nothing back.

drop policy "keeper removes rewards, caretaker withdraws suggestions" on public.rewards;
create policy "members remove rewards" on public.rewards
  for delete to authenticated
  using (household_id = (select private.my_household()));

-- A diary line for the keeper when the caretaker removes something she had
-- priced. Withdrawing a wish that never had a price stays quiet, as before.
create function private.announce_reward_removed() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if old.cost is not null and private.my_role() = 'caretaker' then
    perform private.add_event(old.household_id, v_uid, 'keeper', 'reward_removed',
      format('%s removed a reward: %s', private.name_of(v_uid), old.title),
      format('It cost %s hearts. You can add it again under Rewards.', old.cost),
      jsonb_build_object('reward_id', old.id));
  end if;
  return old;
end $$;

create trigger rewards_announce_removed after delete on public.rewards
for each row execute function private.announce_reward_removed();

-- A keeper who switched off "surprises and rewards" keeps it off for this too;
-- the app shows them as one switch.
update public.notification_prefs n set
  muted_kinds = n.muted_kinds || 'reward_removed'::text
from public.profiles p
where p.id = n.user_id and p.role = 'keeper'
  and 'redeemed' = any (n.muted_kinds)
  and not 'reward_removed' = any (n.muted_kinds);
