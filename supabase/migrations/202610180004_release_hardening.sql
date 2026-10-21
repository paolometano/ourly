-- =============================================================================
-- Ourly release hardening migration.
-- Apply AFTER 202610170002 and 202610170003. Safe to re-run (idempotent) and
-- transactional: any failure rolls everything back.
--
-- 1. Performance indexes for the hottest lookups (membership checks, chat
--    history, notification inbox). Each index is created only when the
--    table/columns exist, so a different pre-existing schema cannot break it.
-- 2. app_config: the single-row table read by the in-app update checker.
--    Created only if missing; RLS makes it read-only for app users.
-- =============================================================================
begin;

-- Creates an index only when every listed column exists on the table.
-- p_columns is the comma-separated column list used inside the index.
create or replace function pg_temp.ourly_safe_index(
  p_name text, p_table text, p_columns text, p_order text default ''
) returns void language plpgsql as $$
declare v_col text; v_missing boolean := false;
begin
  if to_regclass('public.' || p_table) is null then return; end if;
  foreach v_col in array string_to_array(replace(p_columns, ' ', ''), ',') loop
    if not exists (select 1 from information_schema.columns
                   where table_schema = 'public' and table_name = p_table
                     and column_name = v_col) then
      v_missing := true;
    end if;
  end loop;
  if v_missing then return; end if;
  execute format('create index if not exists %I on public.%I (%s)',
                 p_name, p_table, p_columns || p_order);
end;
$$;

-- Membership lookups run on every RLS policy check and every RPC call.
select pg_temp.ourly_safe_index('ourly_couple_members_user', 'couple_members', 'user_id, couple_id');
select pg_temp.ourly_safe_index('ourly_couple_members_couple', 'couple_members', 'couple_id, user_id');
-- Chat history: newest 100 messages of a couple (see ChatService.messageLimit).
select pg_temp.ourly_safe_index('ourly_messages_history', 'messages', 'couple_id, created_at', ' desc');
-- Receipts and reactions are always fetched by message id.
select pg_temp.ourly_safe_index('ourly_receipts_message', 'message_receipts', 'message_id');
select pg_temp.ourly_safe_index('ourly_reactions_message', 'message_reactions', 'message_id');
-- Push token cleanup/lookup by user.
select pg_temp.ourly_safe_index('ourly_push_tokens_user', 'ourly_push_tokens', 'user_id');
-- Unread badge count per recipient.
create index if not exists ourly_notifications_unread
  on public.ourly_notifications (recipient_id, created_at desc) where read_at is null;

-- ---------------------------------------------------------------------------
-- app_config: one row (id = 1) describing the newest and minimum app builds.
-- ---------------------------------------------------------------------------
create table if not exists public.app_config (
  id integer primary key check (id = 1),
  latest_build integer not null default 1 check (latest_build > 0),
  minimum_build integer not null default 1 check (minimum_build > 0),
  latest_version text not null default '1.0.0',
  update_url text check (update_url is null or update_url ~ '^https://'),
  updated_at timestamptz not null default now(),
  check (minimum_build <= latest_build)
);
alter table public.app_config enable row level security;
-- Read-only for every client (including signed-out users, so a required update
-- can be shown before login). Writes happen only in the SQL editor / service role.
revoke all on public.app_config from anon, authenticated;
grant select on public.app_config to anon, authenticated;
grant all on public.app_config to service_role;
drop policy if exists app_config_read on public.app_config;
create policy app_config_read on public.app_config for select to anon, authenticated using (true);

-- Seed the row without ever failing the migration if an older table differs.
do $$
begin
  insert into public.app_config (id) values (1) on conflict (id) do nothing;
exception when others then
  raise notice 'app_config seed skipped: %', sqlerrm;
end;
$$;

notify pgrst, 'reload schema';
commit;
