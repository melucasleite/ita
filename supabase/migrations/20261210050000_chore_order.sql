-- Either person can put the routine chores in the order they like, by holding
-- and dragging them under Routine. Today's to-do list follows the same order
-- within each need.

alter table public.chores add column position int not null default 0;

-- Start from the order the list has always shown: oldest first.
update public.chores c set position = o.n
from (
  select id, row_number() over (partition by household_id order by created_at, id) - 1 as n
  from public.chores
) o
where o.id = c.id;

-- A new chore goes to the bottom of the list.
create function private.chore_at_end() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  select coalesce(max(position) + 1, 0) into new.position
  from public.chores where household_id = new.household_id;
  return new;
end $$;

create trigger chores_at_end before insert on public.chores
for each row execute function private.chore_at_end();

-- Moving a chore changes nothing about what it is, so it neither touches open
-- tasks nor tells the keeper that a chore changed. Only the columns that do
-- matter fire the sync.
drop trigger chores_sync on public.chores;
create trigger chores_sync
after insert or update of title, category, points, recurrence, weekdays, due_date, due_time, active
on public.chores
for each row execute function private.sync_chore();

-- Saves a new order. Chores missing from the list keep their relative order
-- after the ones that are in it.
create function private.reorder_chores(p_chores uuid[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_household uuid := private.my_household();
begin
  if v_household is null then raise exception 'Join a farm first'; end if;

  update public.chores c set position = r.n - 1
  from (
    select c2.id, row_number() over (order by o.n nulls last, c2.position, c2.created_at, c2.id) as n
    from public.chores c2
    left join unnest(p_chores) with ordinality as o (id, n) on o.id = c2.id
    where c2.household_id = v_household
  ) r
  where c.id = r.id and c.position is distinct from r.n - 1;
end $$;

create function public.reorder_chores(p_chores uuid[]) returns void language sql set search_path = '' as $$
  select private.reorder_chores(p_chores)
$$;

revoke execute on function public.reorder_chores(uuid[]) from public, anon;
grant execute on function public.reorder_chores(uuid[]) to authenticated;
revoke execute on all functions in schema private from public, anon;
grant execute on function private.reorder_chores(uuid[]) to authenticated;
