-- The farm girl is called Ita now (Mikaela's Hebrew name).
--
-- Her old name was written into the messages that the game functions produce
-- ("Mika reached level 4!"). Rather than restate every function, this rewrites
-- each one in place, swapping the whole word and nothing else. Grants, owners
-- and settings are untouched because the functions are replaced, not recreated.

do $$
declare
  fn record;
begin
  for fn in
    select pg_get_functiondef(p.oid) as definition
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'private')
      and p.prokind = 'f'
      and p.prosrc ~ '\mMika\M'
  loop
    execute regexp_replace(fn.definition, '\mMika\M', 'Ita', 'g');
  end loop;
end
$$;

alter table public.pets alter column name set default 'Ita';
update public.pets set name = 'Ita' where name = 'Mika';
