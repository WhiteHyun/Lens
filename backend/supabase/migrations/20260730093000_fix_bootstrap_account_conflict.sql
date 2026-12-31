-- PL/pgSQL exposes RETURNS TABLE column names as variables. The original
-- conflict target referenced account_id directly, which collided with the
-- account_id output variable at runtime (SQLSTATE 42702).

create or replace function public.lens_bootstrap_account(
  p_user_id uuid,
  p_session_id uuid,
  p_installation_id uuid,
  p_secret_digest text,
  p_secret_digest_version text,
  p_previous_secret_digest text,
  p_previous_secret_digest_version text,
  p_instance_name text,
  p_app_version text,
  p_request_id text
)
returns table (
  account_id uuid,
  account_state text,
  entitlement_tier text,
  entitlement_source text,
  entitlement_status text,
  entitlement_email text,
  entitlement_valid_until timestamptz,
  entitlement_grace_until timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  resolved_account public.lens_accounts%rowtype;
  resolved_installation public.lens_installations%rowtype;
begin
  insert into public.lens_accounts (supabase_user_id)
  values (p_user_id)
  on conflict (supabase_user_id) do update
    set updated_at = now()
  returning * into resolved_account;

  if resolved_account.lifecycle_state <> 'active' then
    raise exception using errcode = 'P0001', message = 'lens_account_inactive';
  end if;

  insert into public.lens_installations (
    id, account_id, secret_digest, secret_digest_version, instance_name, app_version
  ) values (
    p_installation_id,
    resolved_account.id,
    p_secret_digest,
    p_secret_digest_version,
    p_instance_name,
    p_app_version
  )
  on conflict (id) do update
  set account_id = excluded.account_id,
      secret_digest = excluded.secret_digest,
      secret_digest_version = excluded.secret_digest_version,
      instance_name = excluded.instance_name,
      app_version = excluded.app_version,
      status = 'active',
      last_seen_at = now(),
      updated_at = now()
  where (
      public.lens_installations.secret_digest_version = excluded.secret_digest_version
      and public.lens_installations.secret_digest = excluded.secret_digest
    ) or (
      p_previous_secret_digest is not null
      and p_previous_secret_digest_version is not null
      and public.lens_installations.secret_digest_version = p_previous_secret_digest_version
      and public.lens_installations.secret_digest = p_previous_secret_digest
    )
  returning * into resolved_installation;

  if not found then
    raise exception using errcode = 'P0001', message = 'lens_installation_conflict';
  end if;

  insert into public.account_lifecycle_events (
    account_id, installation_id, session_id, event_type, request_id
  ) values (
    resolved_account.id, p_installation_id, p_session_id, 'account_bootstrapped', p_request_id
  ) on conflict do nothing;

  return query
  select
    resolved_account.id,
    resolved_account.lifecycle_state,
    coalesce(e.tier, 'free'),
    coalesce(e.source, 'none'),
    coalesce(e.status, 'active'),
    e.provider_email,
    e.valid_until,
    e.grace_until
  from (select 1) as singleton
  left join public.entitlements e on e.account_id = resolved_account.id;
end;
$$;
