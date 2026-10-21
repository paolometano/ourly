-- Purpose: Read-only production audit. Run in the Supabase SQL editor BEFORE release
-- and after every migration. Nothing here changes data. See docs/DATABASE.md.

-- 1) Tables the app does not use (candidates for removal after you confirm + back up).
--    Used by the app: profiles, couples, couple_members, notes, memories, plans,
--    messages, user_keys, message_receipts, message_reactions, ourly_notifications,
--    ourly_push_tokens, ourly_push_deliveries, app_config.
select c.relname as possibly_unused_table
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind = 'r'
  and c.relname not in ('profiles','couples','couple_members','notes','memories','plans',
    'messages','user_keys','message_receipts','message_reactions','ourly_notifications',
    'ourly_push_tokens','ourly_push_deliveries','app_config')
order by 1;

-- 2) CRITICAL: public tables WITHOUT Row Level Security (must return zero rows).
select c.relname as table_without_rls
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity
order by 1;

-- 3) Tables with RLS enabled but no policy (nobody can read them; usually a mistake).
select c.relname as rls_table_without_policy
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind = 'r' and c.relrowsecurity
  and not exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname)
order by 1;

-- 4) Tables without a primary key.
select c.relname as table_without_primary_key
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind = 'r'
  and not exists (select 1 from pg_constraint k where k.conrelid = c.oid and k.contype = 'p')
order by 1;

-- 5) Foreign keys whose referencing columns have no supporting index (slow deletes/joins).
select con.conrelid::regclass as table_name, con.conname as foreign_key,
       pg_get_constraintdef(con.oid) as definition
from pg_constraint con
where con.contype = 'f' and con.connamespace = 'public'::regnamespace
  and not exists (
    select 1 from pg_index i
    where i.indrelid = con.conrelid
      and (i.indkey::int2[])[0:cardinality(con.conkey) - 1] @> con.conkey::int2[]
      and con.conkey::int2[] @> (i.indkey::int2[])[0:cardinality(con.conkey) - 1])
order by 1, 2;

-- 6) Functions that run as their creator (SECURITY DEFINER) without a pinned search_path.
select p.oid::regprocedure as function_without_search_path
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.prosecdef
  and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%')
order by 1;

-- 7) Grants that let the anonymous (signed-out) role touch your tables. Review each row.
select table_name, privilege_type
from information_schema.role_table_grants
where table_schema = 'public' and grantee = 'anon'
order by 1, 2;
