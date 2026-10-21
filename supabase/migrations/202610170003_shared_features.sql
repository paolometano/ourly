-- Purpose: Shared features: content RPCs, private photo storage + policies, notifications, push tokens, Realtime.
-- Apply after 202610170002_existing_couple_setup.sql to the existing Ourly DB.
-- This migration is transactional and preserves existing content and chat keys.
begin;

alter table public.memories add column if not exists photo_path text;

create or replace function public.ourly_is_member(p_couple_id uuid)
returns boolean language sql stable security definer set search_path = pg_catalog
as $$
  select auth.uid() is not null and exists (
    select 1 from public.couple_members
    where couple_id = p_couple_id and user_id = auth.uid()
  );
$$;
revoke all on function public.ourly_is_member(uuid) from public, anon;
grant execute on function public.ourly_is_member(uuid) to authenticated;

create index if not exists ourly_notes_page on public.notes(couple_id, created_at desc, id desc);
create index if not exists ourly_memories_page on public.memories(couple_id, created_at desc, id desc);
create index if not exists ourly_plans_page on public.plans(couple_id, created_at desc, id desc);

create or replace function public.ourly_content_counts(p_couple_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.ourly_is_member(p_couple_id) then raise exception 'Not a member'; end if;
  return jsonb_build_object(
    'notes', (select count(*) from public.notes where couple_id = p_couple_id),
    'memories', (select count(*) from public.memories where couple_id = p_couple_id),
    'plans', (select count(*) from public.plans where couple_id = p_couple_id));
end;
$$;
revoke all on function public.ourly_content_counts(uuid) from public;
grant execute on function public.ourly_content_counts(uuid) to authenticated;

-- Bounded reads. The table name is selected from a fixed allowlist.
create or replace function public.ourly_content_page(
  p_kind text, p_couple_id uuid, p_offset integer default 0
) returns jsonb language plpgsql security definer set search_path = pg_catalog
as $$
declare v_rows jsonb; v_count bigint; v_author text;
begin
  if not public.ourly_is_member(p_couple_id) then
    raise exception 'This shared space is not available.' using errcode = '42501';
  end if;
  if p_kind not in ('notes', 'memories', 'plans') or p_kind is null
      or p_offset is null or p_offset < 0 then
    raise exception 'Invalid content request.' using errcode = '22023';
  end if;
  v_author := case when p_kind = 'plans' then 'created_by' else 'author_id' end;
  execute format('select count(*) from public.%I where couple_id = $1', p_kind)
    into v_count using p_couple_id;
  execute format(
    'select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc, r.id desc), ''[]''::jsonb)
     from (select c.*, coalesce(p.display_name, '''') as author_name
           from public.%I c left join public.profiles p on p.id = c.%I
           where c.couple_id = $1 order by c.created_at desc, c.id desc
           limit 30 offset $2) r', p_kind, v_author)
    into v_rows using p_couple_id, p_offset;
  return jsonb_build_object('rows', v_rows, 'total', v_count);
end;
$$;

-- Client supplies a UUID so retries update the same item instead of duplicating it.
create or replace function public.ourly_content_save(
  p_kind text, p_couple_id uuid, p_id uuid, p_data jsonb
) returns uuid language plpgsql security definer set search_path = pg_catalog
as $$
declare
  v_user uuid := auth.uid(); v_owner uuid; v_exists boolean;
  v_text text; v_photo text; v_when timestamptz; v_date date;
begin
  if not public.ourly_is_member(p_couple_id) then
    raise exception 'This shared space is not available.' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('notes', 'memories', 'plans') or p_id is null
      or p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'Invalid content request.' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('ourly_content:' || p_id::text, 0));
  execute format('select %I from public.%I where id = $1 and couple_id = $2',
    case when p_kind = 'plans' then 'created_by' else 'author_id' end, p_kind)
    into v_owner using p_id, p_couple_id;
  v_exists := v_owner is not null;
  if v_exists and v_owner <> v_user then
    raise exception 'Only the author can edit this item.' using errcode = '42501';
  end if;
  if p_kind = 'notes' then
    v_text := btrim(p_data->>'message');
    if v_text is null or length(v_text) not between 1 and 4000 then
      raise exception 'Write a note between 1 and 4000 characters.' using errcode = '22023';
    end if;
    if v_exists then
      update public.notes set message = v_text where id = p_id and couple_id = p_couple_id;
    else
      insert into public.notes (id, couple_id, author_id, message)
      values (p_id, p_couple_id, v_user, v_text);
    end if;
  elsif p_kind = 'memories' then
    v_text := btrim(coalesce(p_data->>'caption', ''));
    v_date := (p_data->>'memory_date')::date;
    v_photo := nullif(p_data->>'photo_path', '');
    if length(v_text) > 2000 or v_date is null or
        (v_text = '' and v_photo is null) then
      raise exception 'Add a caption or photo and choose a date.' using errcode = '22023';
    end if;
    if v_photo is not null and (
      split_part(v_photo, '/', 1) <> p_couple_id::text or
      split_part(v_photo, '/', 2) <> v_user::text or
      not exists (select 1 from storage.objects where bucket_id = 'ourly-memories' and name = v_photo)
    ) then
      raise exception 'Upload your photo to this shared space first.' using errcode = '42501';
    end if;
    if v_exists then
      update public.memories set caption = v_text, memory_date = v_date, photo_path = v_photo
      where id = p_id and couple_id = p_couple_id;
    else
      insert into public.memories (id, couple_id, author_id, caption, memory_date, photo_path)
      values (p_id, p_couple_id, v_user, v_text, v_date, v_photo);
    end if;
  else
    v_text := btrim(p_data->>'title');
    v_when := (p_data->>'plan_at')::timestamptz;
    if v_text is null or length(v_text) not between 1 and 160 or v_when is null
      or length(coalesce(p_data->>'details', '')) > 4000 then
      raise exception 'Add a title and date. Keep details under 4000 characters.' using errcode = '22023';
    end if;
    if v_exists then
      update public.plans set title = v_text, details = coalesce(p_data->>'details', ''), plan_at = v_when
      where id = p_id and couple_id = p_couple_id;
    else
      insert into public.plans (id, couple_id, created_by, title, details, plan_at, completed)
      values (p_id, p_couple_id, v_user, v_text, coalesce(p_data->>'details', ''), v_when, false);
    end if;
  end if;
  return p_id;
end;
$$;

create or replace function public.ourly_content_delete(p_kind text, p_couple_id uuid, p_id uuid)
returns void language plpgsql security definer set search_path = pg_catalog
as $$
declare v_owner uuid;
begin
  if not public.ourly_is_member(p_couple_id) then
    raise exception 'This shared space is not available.' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('notes', 'memories', 'plans') or p_id is null then
    raise exception 'Invalid content request.' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('ourly_content:' || p_id::text, 0));
  execute format('select %I from public.%I where id = $1 and couple_id = $2',
    case when p_kind = 'plans' then 'created_by' else 'author_id' end, p_kind)
    into v_owner using p_id, p_couple_id;
  if v_owner is null then return; end if;
  if v_owner <> auth.uid() then
    raise exception 'Only the author can delete this item.' using errcode = '42501';
  end if;
  execute format('delete from public.%I where id = $1 and couple_id = $2', p_kind)
    using p_id, p_couple_id;
end;
$$;

create or replace function public.ourly_complete_plan(p_couple_id uuid, p_id uuid, p_completed boolean)
returns void language plpgsql security definer set search_path = pg_catalog
as $$
begin
  if not public.ourly_is_member(p_couple_id) then
    raise exception 'This shared space is not available.' using errcode = '42501';
  end if;
  update public.plans set completed = coalesce(p_completed, false)
  where id = p_id and couple_id = p_couple_id;
  if not found then raise exception 'This plan is no longer available.' using errcode = '22023'; end if;
end;
$$;

revoke all on function public.ourly_content_page(text, uuid, integer) from public, anon;
revoke all on function public.ourly_content_save(text, uuid, uuid, jsonb) from public, anon;
revoke all on function public.ourly_content_delete(text, uuid, uuid) from public, anon;
revoke all on function public.ourly_complete_plan(uuid, uuid, boolean) from public, anon;
grant execute on function public.ourly_content_page(text, uuid, integer) to authenticated;
grant execute on function public.ourly_content_save(text, uuid, uuid, jsonb) to authenticated;
grant execute on function public.ourly_content_delete(text, uuid, uuid) to authenticated;
grant execute on function public.ourly_complete_plan(uuid, uuid, boolean) to authenticated;

-- Private images: selected photos only, maximum 8 MiB. No public bucket URLs.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ourly-memories', 'ourly-memories', false, 8388608, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = 8388608,
  allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.ourly_photo_member(p_path text)
returns boolean language sql stable security definer set search_path = pg_catalog
as $$
  select auth.uid() is not null and exists (
    select 1 from public.couple_members where user_id = auth.uid()
      and couple_id::text = split_part(p_path, '/', 1)
  );
$$;
revoke all on function public.ourly_photo_member(text) from public, anon;
grant execute on function public.ourly_photo_member(text) to authenticated;

drop policy if exists ourly_photos_read on storage.objects;
create policy ourly_photos_read on storage.objects for select to authenticated
using (bucket_id = 'ourly-memories' and public.ourly_photo_member(name));
drop policy if exists ourly_photos_insert on storage.objects;
create policy ourly_photos_insert on storage.objects for insert to authenticated
with check (bucket_id = 'ourly-memories' and public.ourly_photo_member(name)
  and split_part(name, '/', 2) = auth.uid()::text);
drop policy if exists ourly_photos_delete on storage.objects;
create policy ourly_photos_delete on storage.objects for delete to authenticated
using (bucket_id = 'ourly-memories' and public.ourly_photo_member(name)
  and split_part(name, '/', 2) = auth.uid()::text);
-- Also constrain this bucket if an older application installed broad policies.
drop policy if exists ourly_photos_scope on storage.objects;
create policy ourly_photos_scope on storage.objects as restrictive for all to authenticated
using (bucket_id <> 'ourly-memories' or public.ourly_photo_member(name))
with check (bucket_id <> 'ourly-memories' or
  (public.ourly_photo_member(name) and split_part(name, '/', 2) = auth.uid()::text));

drop policy if exists ourly_photos_delete_owner on storage.objects;
create policy ourly_photos_delete_owner on storage.objects as restrictive for delete to authenticated
using (bucket_id <> 'ourly-memories' or split_part(name, '/', 2) = auth.uid()::text);
drop policy if exists ourly_photos_update_owner on storage.objects;
create policy ourly_photos_update_owner on storage.objects as restrictive for update to authenticated
using (bucket_id <> 'ourly-memories' or split_part(name, '/', 2) = auth.uid()::text)
with check (bucket_id <> 'ourly-memories' or split_part(name, '/', 2) = auth.uid()::text);
drop policy if exists ourly_photos_no_anon on storage.objects;
create policy ourly_photos_no_anon on storage.objects as restrictive for all to anon
using (bucket_id <> 'ourly-memories') with check (bucket_id <> 'ourly-memories');

create table if not exists public.ourly_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references auth.users(id) on delete cascade,
  actor_id uuid not null references auth.users(id) on delete cascade,
  couple_id uuid not null references public.couples(id) on delete cascade,
  kind text not null check (kind in ('messages','notes','plans','memories')),
  source_id uuid not null,
  created_at timestamptz not null default now(),
  read_at timestamptz,
  pushed_at timestamptz,
  unique (recipient_id, kind, source_id)
);
create index if not exists ourly_notifications_recipient_date on public.ourly_notifications(recipient_id, created_at desc);
alter table public.ourly_notifications enable row level security;
revoke all on public.ourly_notifications from anon, authenticated;
grant select on public.ourly_notifications to authenticated;
grant update(read_at) on public.ourly_notifications to authenticated;
drop policy if exists ourly_notifications_read on public.ourly_notifications;
create policy ourly_notifications_read on public.ourly_notifications for select to authenticated
using (recipient_id = auth.uid() and public.ourly_is_member(couple_id));
drop policy if exists ourly_notifications_update on public.ourly_notifications;
create policy ourly_notifications_update on public.ourly_notifications for update to authenticated
using (recipient_id = auth.uid() and public.ourly_is_member(couple_id))
with check (recipient_id = auth.uid() and public.ourly_is_member(couple_id));
grant all on public.ourly_notifications to service_role;

create table if not exists public.ourly_push_tokens (
  token text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  updated_at timestamptz not null default now()
);
alter table public.ourly_push_tokens enable row level security;
revoke all on public.ourly_push_tokens from anon, authenticated;
grant select, insert, update, delete on public.ourly_push_tokens to authenticated;
grant all on public.ourly_push_tokens to service_role;
drop policy if exists ourly_own_push_tokens on public.ourly_push_tokens;
create policy ourly_own_push_tokens on public.ourly_push_tokens for all to authenticated
using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Service-only receipt ledger avoids resending successful device deliveries on retry.
create table if not exists public.ourly_push_deliveries (
  notification_id uuid not null references public.ourly_notifications(id) on delete cascade,
  token text not null references public.ourly_push_tokens(token) on delete cascade,
  delivered_at timestamptz not null default now(),
  primary key (notification_id, token)
);
alter table public.ourly_push_deliveries enable row level security;
revoke all on public.ourly_push_deliveries from anon, authenticated;
grant all on public.ourly_push_deliveries to service_role;

create or replace function public.ourly_notify_partner()
returns trigger language plpgsql security definer set search_path = pg_catalog
as $$
declare v_row jsonb := to_jsonb(new); v_actor uuid; v_couple uuid;
begin
  v_couple := (v_row->>'couple_id')::uuid;
  v_actor := (v_row->>case tg_table_name when 'messages' then 'sender_id'
    when 'plans' then 'created_by' else 'author_id' end)::uuid;
  if not exists (select 1 from public.couple_members where couple_id = v_couple and user_id = v_actor)
  then return new; end if;
  insert into public.ourly_notifications(recipient_id, actor_id, couple_id, kind, source_id)
  select user_id, v_actor, v_couple, tg_table_name, (v_row->>'id')::uuid
  from public.couple_members where couple_id = v_couple and user_id <> v_actor
  on conflict (recipient_id, kind, source_id) do nothing;
  return new;
end;
$$;
revoke all on function public.ourly_notify_partner() from public, anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array['notes','memories','plans','messages'] loop
    execute format('drop trigger if exists ourly_notify_insert on public.%I', t);
    execute format('create trigger ourly_notify_insert after insert on public.%I for each row execute function public.ourly_notify_partner()', t);
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'ourly_notifications') then
    alter publication supabase_realtime add table public.ourly_notifications;
  end if;
end;
$$;
notify pgrst, 'reload schema';
commit;
