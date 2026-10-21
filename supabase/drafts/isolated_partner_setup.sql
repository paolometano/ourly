-- Isolated tables avoid assuming the schema of any existing prototype tables.
create table if not exists public.ourly_spaces (
  id uuid primary key default gen_random_uuid(),
  invite_code text not null unique default replace(gen_random_uuid()::text, '-', ''),
  anniversary date not null check (anniversary <= current_date)
);
create table if not exists public.ourly_members (
  user_id uuid primary key references auth.users(id) on delete cascade,
  space_id uuid not null references public.ourly_spaces(id) on delete cascade,
  display_name text not null check (length(trim(display_name)) between 1 and 100)
);
alter table public.ourly_spaces enable row level security;
alter table public.ourly_members enable row level security;
-- Access is exclusively through the authenticated RPC below.
revoke all on public.ourly_spaces, public.ourly_members from anon, authenticated;

create or replace function public.ourly_setup(
  p_action text default 'status', p_name text default null,
  p_code text default null, p_anniversary date default null
) returns jsonb language plpgsql security definer set search_path = public, extensions
as $$
declare
  v_user uuid := auth.uid();
  v_space public.ourly_spaces;
  v_me public.ourly_members;
  v_partner public.ourly_members;
begin
  if v_user is null then raise exception 'Sign in first.'; end if;
  -- Serialize concurrent setup requests from the same account.
  perform pg_advisory_xact_lock(hashtextextended(v_user::text, 0));
  select * into v_me from public.ourly_members where user_id = v_user;
  if p_action not in ('status', 'create', 'join') then raise exception 'Invalid action.'; end if;
  if p_action <> 'status' then
    if v_me.user_id is not null then raise exception 'You already have a shared space.'; end if;
    if p_name is null or length(trim(p_name)) not between 1 and 100 then raise exception 'Enter a display name (1–100 characters).'; end if;
    if p_action = 'create' then
      if p_anniversary is null or p_anniversary > current_date then raise exception 'Choose a valid anniversary.'; end if;
      insert into public.ourly_spaces(anniversary) values (p_anniversary) returning * into v_space;
    else
      select * into v_space from public.ourly_spaces where invite_code = lower(trim(p_code)) for update;
      if v_space.id is null then raise exception 'Pairing code not found.'; end if;
      if (select count(*) from public.ourly_members where space_id = v_space.id) >= 2 then raise exception 'This space already has two partners.'; end if;
    end if;
    insert into public.ourly_members values (v_user, v_space.id, trim(p_name)) returning * into v_me;
  end if;
  if v_me.user_id is null then return jsonb_build_object('paired', false); end if;
  select * into v_space from public.ourly_spaces where id = v_me.space_id;
  select * into v_partner from public.ourly_members where space_id = v_space.id and user_id <> v_user;
  return jsonb_build_object('paired', v_partner.user_id is not null,
    'name', v_me.display_name, 'partner_name', v_partner.display_name,
    'anniversary', v_space.anniversary,
    'code', case when v_partner.user_id is null then v_space.invite_code else null end);
end;
$$;
revoke all on function public.ourly_setup(text,text,text,date) from public, anon;
grant execute on function public.ourly_setup(text,text,text,date) to authenticated;

