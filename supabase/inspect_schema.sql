-- Purpose: Read-only schema inspection (columns, functions, policies, constraints) for support/debugging.
-- Read-only: run in the Supabase SQL editor and share the results.
select table_name, ordinal_position, column_name, data_type, is_nullable, column_default
from information_schema.columns
where table_schema = 'public'
  and table_name in ('profiles', 'couples', 'couple_members', 'notes', 'memories', 'plans')
order by table_name, ordinal_position;

select p.proname as function_name, pg_get_functiondef(p.oid) as definition
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.prokind = 'f'
  and (p.proname like '%couple%' or p.proname like '%pair%' or p.proname = 'ourly_setup');

select tablename, policyname, cmd, roles, qual, with_check
from pg_policies
where schemaname = 'public'
  and tablename in ('profiles', 'couples', 'couple_members', 'notes', 'memories', 'plans');

select c.relname as table_name, con.conname, pg_get_constraintdef(con.oid) as definition
from pg_constraint con join pg_class c on c.oid = con.conrelid
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relname in ('profiles', 'couples', 'couple_members')
order by c.relname, con.conname;
