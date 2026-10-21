-- Purpose: Adds the ourly_setup RPC used by the app for transactional profile + pairing setup.
-- Adapter for the existing profiles, couples, couple_members, notes, memories
-- and plans tables. It does not create, replace or alter those tables/policies.
-- Requires the existing create_couple(date) and join_couple(text) functions.
-- Apply this reviewed migration in the Supabase SQL editor; it is not applied
-- to a live project by adding the file to this repository.
begin;

-- The supplied helper uses gen_random_bytes. Supabase commonly installs
-- pgcrypto in extensions; retain the helper body and make that schema visible.
-- Explicit pg_temp last prevents temporary objects from shadowing table names.
alter function public.create_couple(date)
  set search_path = pg_catalog, public, extensions, pg_temp;

create or replace function public.ourly_setup(
  p_action text default 'status',
  p_name text default null,
  p_code text default null,
  p_anniversary date default null
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  v_user uuid := auth.uid();
  v_action text := lower(btrim(coalesce(p_action, 'status')));
  v_name text;
  v_partner_name text;
  v_couple_id uuid;
  v_pair_code text;
  v_anniversary date;
  v_member_count integer := 0;
  v_paired boolean := false;
  v_requires_details boolean := false;
  v_partner_requires_details boolean := false;
  v_notes jsonb := '[]'::jsonb;
  v_memories jsonb := '[]'::jsonb;
  v_plans jsonb := '[]'::jsonb;
  v_notes_count bigint := 0;
  v_memories_count bigint := 0;
  v_plans_count bigint := 0;
begin
  if v_user is null then
    raise exception 'Sign in before setting up your shared space.'
      using errcode = '42501';
  end if;

  if v_action not in ('status', 'create', 'join', 'update') then
    raise exception 'Unknown setup action.' using errcode = '22023';
  end if;

  -- Serialize setup calls for one account before checking its membership.
  -- join_couple separately locks its destination couple to enforce two members.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('ourly_setup:' || v_user::text, 0)
  );

  select member.couple_id into v_couple_id
  from public.couple_members as member
  where member.user_id = v_user;

  if v_action <> 'status' then
    v_name := nullif(btrim(p_name), '');
    if v_name is null or length(v_name) > 100 then
      raise exception 'Enter a display name between 1 and 100 characters.' using errcode = '22023';
    end if;

    if v_action in ('create', 'join') and v_couple_id is not null then
      raise exception 'You already belong to a shared space.'
        using errcode = '22023';
    end if;

    if v_action = 'create' and p_anniversary is null then
      raise exception 'Choose your anniversary first.' using errcode = '22023';
    end if;

    if v_action = 'create' and
       (p_anniversary > current_date or p_anniversary < date '1900-01-01') then
      raise exception 'Choose an anniversary between 1900 and today.'
        using errcode = '22023';
    end if;

    if v_action = 'join' and nullif(btrim(p_code), '') is null then
      raise exception 'Enter your partner''s pairing code.'
        using errcode = '22023';
    end if;

    if v_action = 'update' then
      if v_couple_id is null then
        raise exception 'Create or join a shared space first.'
          using errcode = '22023';
      end if;
      select couple.anniversary_date into v_anniversary
      from public.couples as couple
      where couple.id = v_couple_id
      for update;

      if v_anniversary is null and p_anniversary is null then
        raise exception 'Choose your anniversary first.'
          using errcode = '22023';
      end if;

      -- Validate only a new date being saved. An existing date is preserved,
      -- even if an older app allowed a date outside the current picker range.
      if v_anniversary is null and
         (p_anniversary > current_date or p_anniversary < date '1900-01-01') then
        raise exception 'Choose an anniversary between 1900 and today.'
          using errcode = '22023';
      end if;
    end if;

    -- Only change the caller's name: keep existing avatar_url and created_at.
    -- Any failure from create_couple/join_couple rolls this name write back
    -- with the rest of this RPC; no partial pairing/profile state is committed.
    insert into public.profiles (id, display_name)
    values (v_user, v_name)
    on conflict (id) do update
      set display_name = excluded.display_name;

    if v_action = 'create' then
      perform public.create_couple(p_anniversary_date => p_anniversary);
    elsif v_action = 'join' then
      perform public.join_couple(p_pair_code => p_code);
    elsif v_action = 'update' then
      -- Either partner can fill a missing anniversary. Keep a saved date intact.
      update public.couples
      set anniversary_date = p_anniversary
      where id = v_couple_id and anniversary_date is null;
    end if;

    select member.couple_id into v_couple_id
    from public.couple_members as member
    where member.user_id = v_user;
  end if;

  select coalesce(btrim(profile.display_name), '') into v_name
  from public.profiles as profile
  where profile.id = v_user;
  v_name := coalesce(v_name, '');

  if v_couple_id is not null then
    select couple.pair_code, couple.anniversary_date
    into v_pair_code, v_anniversary
    from public.couples as couple
    where couple.id = v_couple_id;

    select count(*) into v_member_count
    from public.couple_members as member
    where member.couple_id = v_couple_id;

    v_paired := v_member_count = 2;
    v_requires_details := v_name = '' or v_anniversary is null;

    if v_paired then
      select nullif(btrim(profile.display_name), '') into v_partner_name
      from public.couple_members as member
      left join public.profiles as profile on profile.id = member.user_id
      where member.couple_id = v_couple_id and member.user_id <> v_user;
      v_partner_requires_details := v_partner_name is null;
    end if;

    -- Definer access is restricted by the caller's actual membership above.
    -- Never return another couple's rows, or shared content before both
    -- partners and their required setup details are present.
    if v_paired and not v_requires_details and not v_partner_requires_details then
      select count(*) into v_notes_count
      from public.notes where couple_id = v_couple_id;
      select count(*) into v_memories_count
      from public.memories where couple_id = v_couple_id;
      select count(*) into v_plans_count
      from public.plans where couple_id = v_couple_id;

      select coalesce(
        jsonb_agg(to_jsonb(entry) order by entry.created_at desc, entry.id desc),
        '[]'::jsonb
      ) into v_notes
      from (
        select note.*, coalesce(profile.display_name, '') as author_name
        from public.notes as note
        left join public.profiles as profile on profile.id = note.author_id
        where note.couple_id = v_couple_id
        order by note.created_at desc, note.id desc
        limit 50
      ) as entry;

      select coalesce(
        jsonb_agg(to_jsonb(entry) order by entry.created_at desc, entry.id desc),
        '[]'::jsonb
      ) into v_memories
      from (
        select memory.*, coalesce(profile.display_name, '') as author_name
        from public.memories as memory
        left join public.profiles as profile on profile.id = memory.author_id
        where memory.couple_id = v_couple_id
        order by memory.created_at desc, memory.id desc
        limit 50
      ) as entry;

      select coalesce(
        jsonb_agg(to_jsonb(entry) order by entry.created_at desc, entry.id desc),
        '[]'::jsonb
      ) into v_plans
      from (
        select plan.*, coalesce(profile.display_name, '') as author_name
        from public.plans as plan
        left join public.profiles as profile on profile.id = plan.created_by
        where plan.couple_id = v_couple_id
        order by plan.created_at desc, plan.id desc
        limit 50
      ) as entry;
    end if;
  end if;

  return jsonb_build_object(
    'paired', v_paired,
    'name', v_name,
    'partner_name', coalesce(v_partner_name, ''),
    'anniversary', v_anniversary,
    'code', case when v_member_count = 1 then v_pair_code else null end,
    'couple_id', v_couple_id,
    'requires_details', v_requires_details,
    'partner_requires_details', v_partner_requires_details,
    'notes_count', v_notes_count,
    'memories_count', v_memories_count,
    'plans_count', v_plans_count,
    'notes', v_notes,
    'memories', v_memories,
    'plans', v_plans
  );
end;
$$;

revoke all on function public.ourly_setup(text, text, text, date) from public;
revoke all on function public.ourly_setup(text, text, text, date) from anon;
grant execute on function public.ourly_setup(text, text, text, date) to authenticated;

notify pgrst, 'reload schema';
commit;

-- Adapter-only rollback (retains every profile, couple and shared record):
-- drop function public.ourly_setup(text, text, text, date);
