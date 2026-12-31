-- Lens is free (2026-11-05). Drops licenses, entitlements, web checkout and
-- billing; the Lens account, its installations and account deletion remain.
-- Deletion no longer releases a provider license or subscription, so a job
-- goes requested → auth_deleted → completed.

-- Triggers that tie accounts and deletion jobs to billing.
drop trigger account_deletion_subscription_release_fence on public.account_deletion_jobs;
drop trigger lens_accounts_close_web_billing on public.lens_accounts;
drop trigger entitlements_restore_web_after_license_precedence on public.entitlements;
drop trigger license_activation_checkout_fence on public.license_activation_operations;

drop function public.lens_require_subscription_release_before_provider_checkpoint();
drop function public.lens_close_web_billing_for_inactive_account();
drop function public.lens_restore_web_entitlement_after_license_precedence();
drop function public.lens_block_license_activation_during_checkout();

-- Every function whose arguments or results involve licenses or billing.
do $$
declare
  target regprocedure;
begin
  for target in
    select p.oid::regprocedure
    from pg_catalog.pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in (
        'lens_get_entitlement',
        'lens_begin_license_activation',
        'lens_prepare_license_activation',
        'lens_resume_license_activation',
        'lens_restore_license_release',
        'lens_complete_license_activation',
        'lens_fail_license_activation',
        'lens_claim_completed_activation_refresh',
        'lens_release_completed_activation_refresh',
        'lens_reserve_web_checkout',
        'lens_apply_web_checkout_event',
        'lens_restore_web_entitlement_for_account',
        'lens_begin_account_deletion_with_billing',
        'lens_claim_account_deletions_with_billing',
        'lens_mark_account_subscription_released',
        'lens_mark_account_provider_released',
        -- Recreated below with account-only results.
        'lens_bootstrap_account',
        'lens_begin_account_deletion',
        'lens_claim_account_deletions'
      )
  loop
    execute format('drop function %s', target);
  end loop;
end;
$$;

drop table public.account_deletion_subscription_releases;
drop table public.billing_webhook_events;
drop table public.billing_contracts;
drop table public.billing_checkout_sessions;
drop table public.account_activation_leases;
drop table public.license_activation_leases;
drop table public.license_activation_operations;
drop table public.entitlements;

-- Deletion jobs lose the provider-release step.
update public.account_deletion_jobs
set status = 'requested', updated_at = now()
where status = 'provider_released';

alter table public.account_deletion_jobs
  drop constraint account_deletion_jobs_status_check;
alter table public.account_deletion_jobs
  add constraint account_deletion_jobs_status_check
  check (status in ('requested', 'auth_delete_failed', 'auth_deleted', 'completed'));

create function public.lens_bootstrap_account(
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
  account_state text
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

  -- The conflict target names the columns of the unique constraint, so it
  -- cannot collide with the account_id output variable (SQLSTATE 42702).
  insert into public.account_lifecycle_events (
    account_id, installation_id, session_id, event_type, request_id
  ) values (
    resolved_account.id, p_installation_id, p_session_id, 'account_bootstrapped', p_request_id
  ) on conflict do nothing;

  return query select resolved_account.id, resolved_account.lifecycle_state;
end;
$$;

create function public.lens_begin_account_deletion(
  p_user_id uuid,
  p_session_id uuid,
  p_installation_id uuid,
  p_secret_digest text,
  p_secret_digest_version text,
  p_previous_secret_digest text,
  p_previous_secret_digest_version text,
  p_request_id text
)
returns table (
  job_id uuid,
  account_id uuid,
  job_status text
)
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  resolved_account public.lens_accounts%rowtype;
  job public.account_deletion_jobs%rowtype;
begin
  select * into resolved_account
  from public.lens_accounts
  where supabase_user_id = p_user_id
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_account_missing';
  end if;

  select * into job
  from public.account_deletion_jobs
  where public.account_deletion_jobs.account_id = resolved_account.id
  for update;

  if job.id is not null and job.status = 'completed' then
    return query select job.id, resolved_account.id, job.status;
    return;
  end if;

  if not exists (
    select 1 from public.lens_installations i
    where i.id = p_installation_id
      and i.account_id = resolved_account.id
      and (
        (i.secret_digest_version = p_secret_digest_version and i.secret_digest = p_secret_digest)
        or (
          p_previous_secret_digest is not null
          and p_previous_secret_digest_version is not null
          and i.secret_digest_version = p_previous_secret_digest_version
          and i.secret_digest = p_previous_secret_digest
        )
      )
      and i.status = 'active'
  ) then
    raise exception using errcode = 'P0001', message = 'lens_installation_invalid';
  end if;

  if job.id is not null and job.status in ('auth_delete_failed', 'auth_deleted') then
    return query select job.id, resolved_account.id, job.status;
    return;
  end if;

  if resolved_account.lifecycle_state = 'suspended' then
    raise exception using errcode = 'P0001', message = 'lens_account_inactive';
  end if;

  update public.lens_installations
  set secret_digest = p_secret_digest,
      secret_digest_version = p_secret_digest_version,
      updated_at = now()
  where id = p_installation_id;

  update public.lens_accounts
  set lifecycle_state = 'deleting', updated_at = now()
  where id = resolved_account.id;

  insert into public.account_deletion_jobs (
    account_id, supabase_user_id, status, attempt_count
  ) values (
    resolved_account.id, p_user_id, 'requested', 1
  )
  on conflict on constraint account_deletion_jobs_account_id_key do update
  set attempt_count = public.account_deletion_jobs.attempt_count + 1,
      last_error_code = null,
      next_attempt_at = null,
      updated_at = now()
  returning * into job;

  insert into public.account_lifecycle_events (
    account_id, session_id, event_type, request_id
  ) values (
    resolved_account.id, p_session_id, 'account_deletion_requested', p_request_id
  ) on conflict do nothing;

  return query select job.id, resolved_account.id, job.status;
end;
$$;

create or replace function public.lens_mark_account_auth_deleted(p_job_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  update public.account_deletion_jobs
  set status = 'auth_deleted',
      last_error_code = null,
      next_attempt_at = null,
      updated_at = now()
  where id = p_job_id and status in ('requested', 'auth_delete_failed', 'auth_deleted');
end;
$$;

create or replace function public.lens_mark_account_deletion_failure(
  p_job_id uuid,
  p_error_code text,
  p_retry_after_seconds integer
)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  update public.account_deletion_jobs
  set status = case when status = 'auth_deleted' then 'auth_deleted' else 'auth_delete_failed' end,
      last_error_code = p_error_code,
      next_attempt_at = now() + make_interval(secs => greatest(p_retry_after_seconds, 1)),
      updated_at = now()
  where id = p_job_id
    and status in ('requested', 'auth_delete_failed', 'auth_deleted');
end;
$$;

create or replace function public.lens_complete_account_deletion(
  p_job_id uuid,
  p_request_id text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  job public.account_deletion_jobs%rowtype;
begin
  select * into job
  from public.account_deletion_jobs
  where id = p_job_id
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_deletion_job_missing';
  end if;
  if job.status = 'completed' then
    return;
  end if;
  if job.status <> 'auth_deleted' then
    raise exception using errcode = 'P0001', message = 'lens_auth_deletion_incomplete';
  end if;

  update public.lens_installations
  set account_id = null, status = 'revoked', updated_at = now()
  where account_id = job.account_id;

  update public.lens_accounts
  set lifecycle_state = 'deleted', deleted_at = now(), updated_at = now()
  where id = job.account_id;

  update public.account_deletion_jobs
  set status = 'completed',
      last_error_code = null,
      next_attempt_at = null,
      completed_at = now(),
      updated_at = now()
  where id = job.id;

  insert into public.account_lifecycle_events (
    account_id, event_type, request_id
  ) values (
    job.account_id, 'account_deletion_completed', p_request_id
  ) on conflict (account_id, event_type, request_id) do nothing;
end;
$$;

create function public.lens_claim_account_deletions(p_limit integer)
returns table (
  job_id uuid,
  supabase_user_id uuid,
  job_status text
)
language sql
security definer
set search_path = pg_catalog
as $$
  with candidates as (
    select id
    from public.account_deletion_jobs
    where p_limit between 1 and 100
      and status in ('requested', 'auth_delete_failed', 'auth_deleted')
      and (next_attempt_at is null or next_attempt_at <= now())
    order by updated_at
    for update skip locked
    limit p_limit
  )
  update public.account_deletion_jobs as jobs
  set attempt_count = jobs.attempt_count + 1,
      next_attempt_at = now() + interval '5 minutes',
      updated_at = now()
  from candidates
  where jobs.id = candidates.id
  returning jobs.id, jobs.supabase_user_id, jobs.status;
$$;

revoke execute on function public.lens_bootstrap_account(uuid, uuid, uuid, text, text, text, text, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_begin_account_deletion(uuid, uuid, uuid, text, text, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_claim_account_deletions(integer)
  from public, anon, authenticated;

grant execute on function public.lens_bootstrap_account(uuid, uuid, uuid, text, text, text, text, text, text, text)
  to service_role;
grant execute on function public.lens_begin_account_deletion(uuid, uuid, uuid, text, text, text, text, text)
  to service_role;
grant execute on function public.lens_claim_account_deletions(integer)
  to service_role;
