-- Clear the `auth_users_exposed` security advisor on farm_member_profiles
--
-- The view was an owner-rights view in an API-exposed schema joining
-- auth.users directly. Its own `where` clause kept it scoped to the caller's
-- farms, but that predicate was the only thing between the API and auth data.
--
-- The auth.users read now lives in a security definer function in `private`,
-- a schema PostgREST doesn't expose, with the same membership scoping. The
-- public view is security_invoker and only selects from that function, so
-- its name and columns are unchanged for the app.

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated, service_role;

create or replace function private.farm_member_profiles()
returns table (
  farm_id uuid,
  user_id uuid,
  email text,
  display_name text,
  avatar_url text,
  role public.farm_role
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    fm.farm_id,
    u.id,
    u.email::text,
    coalesce(
      nullif(btrim(u.raw_user_meta_data ->> 'full_name'), ''),
      nullif(btrim(u.raw_user_meta_data ->> 'name'), '')
    ),
    coalesce(
      nullif(btrim(u.raw_user_meta_data ->> 'avatar_url'), ''),
      nullif(btrim(u.raw_user_meta_data ->> 'picture'), '')
    ),
    fm.role
  from public.farm_memberships fm
  join auth.users u on u.id = fm.user_id
  where fm.farm_id in (
    select own.farm_id from public.farm_memberships own
    where own.user_id = (select auth.uid())
  )
$$;

revoke all on function private.farm_member_profiles() from public, anon;
-- service_role has no auth.uid(), so it gets no rows rather than an error.
grant execute on function private.farm_member_profiles()
  to authenticated, service_role;

drop view if exists public.farm_member_profiles;

create view public.farm_member_profiles
with (security_invoker = true) as
select farm_id, user_id, email, display_name, avatar_url, role
from private.farm_member_profiles();

revoke all on public.farm_member_profiles from public, anon, authenticated;
grant select on public.farm_member_profiles to authenticated;
