-- PS-173: Lens account, installation, entitlement, and deletion lifecycle.
-- CloudKit workspace data and local captures deliberately do not cross this boundary.

create table public.lens_accounts (
  id uuid primary key default gen_random_uuid(),
  supabase_user_id uuid not null unique,
  lifecycle_state text not null default 'active'
    check (lifecycle_state in ('active', 'deleting', 'deleted', 'suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create table public.lens_installations (
  id uuid primary key,
  account_id uuid references public.lens_accounts(id) on delete set null,
  secret_digest text not null check (secret_digest ~ '^[0-9a-f]{64}$'),
  secret_digest_version text not null check (secret_digest_version ~ '^[A-Za-z0-9._-]{1,32}$'),
  instance_name text not null check (char_length(instance_name) between 1 and 128),
  app_version text not null check (char_length(app_version) between 1 and 64),
  status text not null default 'active' check (status in ('active', 'revoked')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now()
);

create index lens_installations_account_id_idx
  on public.lens_installations(account_id);

create table public.entitlements (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null unique references public.lens_accounts(id) on delete cascade,
  tier text not null default 'free' check (tier in ('free', 'pro')),
  source text not null default 'none' check (source in ('none', 'web_checkout', 'license_key')),
  status text not null default 'active'
    check (status in ('active', 'expired', 'grace', 'revoked')),
  provider text check (provider is null or provider = 'lemon_squeezy'),
  provider_customer_id text,
  provider_license_id text,
  provider_instance_id text,
  provider_email text,
  license_key_digest text check (license_key_digest is null or license_key_digest ~ '^[0-9a-f]{64}$'),
  license_key_digest_version text check (
    license_key_digest_version is null or license_key_digest_version ~ '^[A-Za-z0-9._-]{1,32}$'
  ),
  valid_until timestamptz,
  grace_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (tier = 'free' or provider is not null),
  check ((license_key_digest is null) = (license_key_digest_version is null)),
  check (status <> 'grace' or grace_until is not null)
);

create unique index entitlements_provider_license_id_idx
  on public.entitlements(provider, provider_license_id)
  where provider_license_id is not null;

create table public.license_activation_operations (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.lens_accounts(id) on delete cascade,
  installation_id uuid not null references public.lens_installations(id) on delete cascade,
  license_key_digest text not null check (license_key_digest ~ '^[0-9a-f]{64}$'),
  license_key_digest_version text not null
    check (license_key_digest_version ~ '^[A-Za-z0-9._-]{1,32}$'),
  status text not null default 'pending'
    check (status in ('pending', 'completed', 'failed', 'reconciliation_required')),
  provider_license_id text,
  provider_instance_id text,
  provider_instance_name text check (
    provider_instance_name is null or char_length(provider_instance_name) between 1 and 128
  ),
  error_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (account_id, installation_id, license_key_digest_version, license_key_digest)
);

create table public.license_activation_leases (
  license_key_digest text not null check (license_key_digest ~ '^[0-9a-f]{64}$'),
  license_key_digest_version text not null
    check (license_key_digest_version ~ '^[A-Za-z0-9._-]{1,32}$'),
  operation_id uuid not null
    references public.license_activation_operations(id) on delete cascade,
  lease_owner uuid not null,
  leased_until timestamptz not null,
  updated_at timestamptz not null default now(),
  primary key (license_key_digest_version, license_key_digest)
);

create table public.account_activation_leases (
  account_id uuid primary key references public.lens_accounts(id) on delete cascade,
  operation_id uuid not null unique
    references public.license_activation_operations(id) on delete cascade,
  lease_owner uuid not null,
  leased_until timestamptz not null,
  updated_at timestamptz not null default now()
);

create table public.account_deletion_jobs (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null unique references public.lens_accounts(id) on delete cascade,
  supabase_user_id uuid not null,
  status text not null default 'requested'
    check (status in ('requested', 'provider_released', 'auth_delete_failed', 'auth_deleted', 'completed')),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  last_error_code text,
  next_attempt_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz
);

create table public.account_lifecycle_events (
  id bigint generated always as identity primary key,
  account_id uuid references public.lens_accounts(id) on delete set null,
  installation_id uuid references public.lens_installations(id) on delete set null,
  session_id uuid,
  event_type text not null check (char_length(event_type) between 1 and 64),
  request_id text not null check (char_length(request_id) between 1 and 128),
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique (account_id, event_type, request_id)
);

alter table public.lens_accounts enable row level security;
alter table public.lens_accounts force row level security;
alter table public.lens_installations enable row level security;
alter table public.lens_installations force row level security;
alter table public.entitlements enable row level security;
alter table public.entitlements force row level security;
alter table public.license_activation_operations enable row level security;
alter table public.license_activation_operations force row level security;
alter table public.license_activation_leases enable row level security;
alter table public.license_activation_leases force row level security;
alter table public.account_activation_leases enable row level security;
alter table public.account_activation_leases force row level security;
alter table public.account_deletion_jobs enable row level security;
alter table public.account_deletion_jobs force row level security;
alter table public.account_lifecycle_events enable row level security;
alter table public.account_lifecycle_events force row level security;

revoke all on table public.lens_accounts from anon, authenticated;
revoke all on table public.lens_installations from anon, authenticated;
revoke all on table public.entitlements from anon, authenticated;
revoke all on table public.license_activation_operations from anon, authenticated;
revoke all on table public.license_activation_leases from anon, authenticated;
revoke all on table public.account_activation_leases from anon, authenticated;
revoke all on table public.account_deletion_jobs from anon, authenticated;
revoke all on table public.account_lifecycle_events from anon, authenticated;
revoke all on sequence public.account_lifecycle_events_id_seq from anon, authenticated;

grant select, insert, update, delete on table public.lens_accounts to service_role;
grant select, insert, update, delete on table public.lens_installations to service_role;
grant select, insert, update, delete on table public.entitlements to service_role;
grant select, insert, update, delete on table public.license_activation_operations to service_role;
grant select, insert, update, delete on table public.license_activation_leases to service_role;
grant select, insert, update, delete on table public.account_activation_leases to service_role;
grant select, insert, update, delete on table public.account_deletion_jobs to service_role;
grant select, insert on table public.account_lifecycle_events to service_role;
grant usage, select on sequence public.account_lifecycle_events_id_seq to service_role;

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
  ) on conflict (account_id, event_type, request_id) do nothing;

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

create or replace function public.lens_get_entitlement(
  p_user_id uuid,
  p_installation_id uuid,
  p_secret_digest text,
  p_secret_digest_version text,
  p_previous_secret_digest text,
  p_previous_secret_digest_version text
)
returns table (
  account_id uuid,
  entitlement_tier text,
  entitlement_source text,
  entitlement_status text,
  entitlement_email text,
  entitlement_valid_until timestamptz,
  entitlement_grace_until timestamptz,
  activation_id uuid,
  entitlement_provider text,
  provider_license_id text,
  provider_instance_id text
)
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  resolved_account public.lens_accounts%rowtype;
begin
  select * into resolved_account
  from public.lens_accounts
  where supabase_user_id = p_user_id;

  if not found or resolved_account.lifecycle_state <> 'active' then
    raise exception using errcode = 'P0001', message = 'lens_account_inactive';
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

  update public.lens_installations
  set secret_digest = p_secret_digest,
      secret_digest_version = p_secret_digest_version,
      last_seen_at = now(),
      updated_at = now()
  where id = p_installation_id;

  return query
  select
    resolved_account.id,
    coalesce(e.tier, 'free'),
    coalesce(e.source, 'none'),
    coalesce(e.status, 'active'),
    e.provider_email,
    e.valid_until,
    e.grace_until,
    (
      select o.id
      from public.license_activation_operations o
      where o.account_id = resolved_account.id
        and o.status = 'completed'
        and o.license_key_digest_version = e.license_key_digest_version
        and o.license_key_digest = e.license_key_digest
      order by o.updated_at desc
      limit 1
    ),
    e.provider,
    e.provider_license_id,
    e.provider_instance_id
  from (select 1) as singleton
  left join public.entitlements e on e.account_id = resolved_account.id;
end;
$$;

create or replace function public.lens_begin_license_activation(
  p_user_id uuid,
  p_session_id uuid,
  p_installation_id uuid,
  p_secret_digest text,
  p_secret_digest_version text,
  p_previous_secret_digest text,
  p_previous_secret_digest_version text,
  p_license_key_digest text,
  p_license_key_digest_version text,
  p_previous_license_key_digest text,
  p_previous_license_key_digest_version text,
  p_request_id text
)
returns table (
  activation_id uuid,
  activation_status text,
  activation_acquired boolean,
  activation_lease_owner uuid,
  provider_license_id text,
  provider_instance_id text,
  provider_instance_name text,
  release_provider_license_ids text[],
  release_provider_instance_ids text[],
  release_provider_instance_names text[]
)
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  resolved_account public.lens_accounts%rowtype;
  operation public.license_activation_operations%rowtype;
  execution_lease_owner uuid := gen_random_uuid();
  acquired boolean := false;
begin
  select * into resolved_account
  from public.lens_accounts
  where supabase_user_id = p_user_id and lifecycle_state = 'active'
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_account_inactive';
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

  update public.lens_installations
  set secret_digest = p_secret_digest,
      secret_digest_version = p_secret_digest_version,
      last_seen_at = now(),
      updated_at = now()
  where id = p_installation_id;

  select * into operation
  from public.license_activation_operations
  where account_id = resolved_account.id
    and installation_id = p_installation_id
    and (
      (license_key_digest_version = p_license_key_digest_version and license_key_digest = p_license_key_digest)
      or (
        p_previous_license_key_digest is not null
        and p_previous_license_key_digest_version is not null
        and license_key_digest_version = p_previous_license_key_digest_version
        and license_key_digest = p_previous_license_key_digest
      )
    )
  order by updated_at desc
  limit 1
  for update;

  if found then
    update public.license_activation_operations
    set license_key_digest = p_license_key_digest,
        license_key_digest_version = p_license_key_digest_version
    where id = operation.id
    returning * into operation;

    update public.entitlements
    set license_key_digest = p_license_key_digest,
        license_key_digest_version = p_license_key_digest_version,
        updated_at = now()
    where account_id = operation.account_id
      and license_key_digest = p_previous_license_key_digest
      and license_key_digest_version = p_previous_license_key_digest_version;
  else
    insert into public.license_activation_operations (
      account_id, installation_id, license_key_digest, license_key_digest_version
    ) values (
      resolved_account.id, p_installation_id, p_license_key_digest, p_license_key_digest_version
    )
    on conflict (account_id, installation_id, license_key_digest_version, license_key_digest)
    do update set license_key_digest = excluded.license_key_digest
    returning * into operation;
  end if;

  if operation.status = 'failed' then
    update public.license_activation_operations
    set status = 'pending', error_code = null, updated_at = now()
    where id = operation.id
    returning * into operation;
  elsif operation.status = 'pending' and operation.updated_at < now() - interval '5 minutes' then
    update public.license_activation_operations
    set status = 'reconciliation_required',
        error_code = 'stale_provider_operation',
        updated_at = now()
    where id = operation.id
    returning * into operation;
  end if;

  if operation.status <> 'completed' then
    delete from public.account_activation_leases lease
    where lease.account_id = operation.account_id
      and lease.leased_until <= now();

    insert into public.account_activation_leases (
      account_id, operation_id, lease_owner, leased_until
    ) values (
      operation.account_id, operation.id, execution_lease_owner, now() + interval '5 minutes'
    ) on conflict (account_id) do nothing;

    delete from public.license_activation_leases lease
    where lease.leased_until <= now()
      and (
        (
          lease.license_key_digest_version = p_license_key_digest_version
          and lease.license_key_digest = p_license_key_digest
        ) or (
          p_previous_license_key_digest is not null
          and p_previous_license_key_digest_version is not null
          and lease.license_key_digest_version = p_previous_license_key_digest_version
          and lease.license_key_digest = p_previous_license_key_digest
        )
      );

    insert into public.license_activation_leases (
      license_key_digest, license_key_digest_version, operation_id, lease_owner, leased_until
    ) values (
      p_license_key_digest,
      p_license_key_digest_version,
      operation.id,
      execution_lease_owner,
      now() + interval '5 minutes'
    ) on conflict (license_key_digest_version, license_key_digest) do nothing;

    if p_previous_license_key_digest is not null
      and p_previous_license_key_digest_version is not null then
      insert into public.license_activation_leases (
        license_key_digest, license_key_digest_version, operation_id, lease_owner, leased_until
      ) values (
        p_previous_license_key_digest,
        p_previous_license_key_digest_version,
        operation.id,
        execution_lease_owner,
        now() + interval '5 minutes'
      ) on conflict (license_key_digest_version, license_key_digest) do nothing;
    end if;

    acquired := exists (
      select 1
      from public.account_activation_leases lease
      where lease.account_id = operation.account_id
        and lease.operation_id = operation.id
        and lease.lease_owner = execution_lease_owner
        and lease.leased_until > now()
    ) and exists (
      select 1
      from public.license_activation_leases lease
      where lease.license_key_digest_version = p_license_key_digest_version
        and lease.license_key_digest = p_license_key_digest
        and lease.operation_id = operation.id
        and lease.lease_owner = execution_lease_owner
        and lease.leased_until > now()
    ) and (
      p_previous_license_key_digest is null
      or exists (
        select 1
        from public.license_activation_leases lease
        where lease.license_key_digest_version = p_previous_license_key_digest_version
          and lease.license_key_digest = p_previous_license_key_digest
          and lease.operation_id = operation.id
          and lease.lease_owner = execution_lease_owner
          and lease.leased_until > now()
      )
    );

    if not acquired then
      delete from public.license_activation_leases where lease_owner = execution_lease_owner;
      delete from public.account_activation_leases where lease_owner = execution_lease_owner;
    end if;
  end if;

  insert into public.account_lifecycle_events (
    account_id, installation_id, session_id, event_type, request_id
  ) values (
    resolved_account.id, p_installation_id, p_session_id, 'license_activation_started', p_request_id
  ) on conflict (account_id, event_type, request_id) do nothing;

  return query
  with release_rows as (
    select
      e.account_id,
      e.provider_license_id,
      e.provider_instance_id,
      (
        select prior.provider_instance_name
        from public.license_activation_operations prior
        where prior.account_id = e.account_id
          and prior.provider_license_id = e.provider_license_id
          and prior.provider_instance_id = e.provider_instance_id
          and prior.status = 'completed'
        order by prior.updated_at desc
        limit 1
      ) as provider_instance_name
    from public.entitlements e
    where e.provider = 'lemon_squeezy'
      and (
        (
          e.account_id = operation.account_id
          and (
            (
              e.license_key_digest_version,
              e.license_key_digest
            ) is distinct from (
              operation.license_key_digest_version,
              operation.license_key_digest
            )
            or e.provider_instance_id is distinct from operation.provider_instance_id
          )
        )
        or (
          e.account_id <> operation.account_id
          and (
            (
              e.license_key_digest_version = operation.license_key_digest_version
              and e.license_key_digest = operation.license_key_digest
            )
            or (
              p_previous_license_key_digest is not null
              and p_previous_license_key_digest_version is not null
              and e.license_key_digest_version = p_previous_license_key_digest_version
              and e.license_key_digest = p_previous_license_key_digest
            )
          )
        )
      )
      and e.provider_license_id is not null
      and e.provider_instance_id is not null
      and (
        select prior.provider_instance_name
        from public.license_activation_operations prior
        where prior.account_id = e.account_id
          and prior.provider_license_id = e.provider_license_id
          and prior.provider_instance_id = e.provider_instance_id
          and prior.status = 'completed'
        order by prior.updated_at desc
        limit 1
      ) is not null
  )
  select
    operation.id,
    operation.status,
    acquired,
    case when acquired then execution_lease_owner else null end,
    operation.provider_license_id,
    operation.provider_instance_id,
    operation.provider_instance_name,
    array(
      select release.provider_license_id
      from release_rows release
      order by (release.account_id = operation.account_id) desc
    ),
    array(
      select release.provider_instance_id
      from release_rows release
      order by (release.account_id = operation.account_id) desc
    ),
    array(
      select release.provider_instance_name
      from release_rows release
      order by (release.account_id = operation.account_id) desc
    );
end;
$$;

create or replace function public.lens_prepare_license_activation(
  p_activation_id uuid,
  p_lease_owner uuid,
  p_provider_license_id text,
  p_provider_instance_name text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  if char_length(p_provider_license_id) < 1
    or char_length(p_provider_instance_name) not between 1 and 128 then
    raise exception using errcode = 'P0001', message = 'lens_activation_provider_identity_invalid';
  end if;

  update public.license_activation_operations
  set provider_license_id = p_provider_license_id,
      provider_instance_name = p_provider_instance_name,
      updated_at = now()
  where id = p_activation_id
    and status = 'pending'
    and exists (
      select 1 from public.account_activation_leases lease
      where lease.operation_id = p_activation_id
        and lease.lease_owner = p_lease_owner
        and lease.leased_until > now()
    )
    and exists (
      select 1 from public.license_activation_leases lease
      where lease.operation_id = p_activation_id
        and lease.lease_owner = p_lease_owner
        and lease.leased_until > now()
    )
    and (provider_license_id is null or provider_license_id = p_provider_license_id)
    and (provider_instance_name is null or provider_instance_name = p_provider_instance_name);
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_activation_prepare_conflict';
  end if;
end;
$$;

create or replace function public.lens_resume_license_activation(
  p_activation_id uuid,
  p_lease_owner uuid
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  resumed boolean;
begin
  update public.license_activation_operations
  set status = 'pending', error_code = null, updated_at = now()
  where id = p_activation_id
    and status = 'reconciliation_required'
    and exists (
      select 1
      from public.license_activation_leases lease
      where lease.operation_id = p_activation_id
        and lease.lease_owner = p_lease_owner
        and lease.leased_until > now()
    )
    and exists (
      select 1
      from public.account_activation_leases lease
      where lease.operation_id = p_activation_id
        and lease.lease_owner = p_lease_owner
        and lease.leased_until > now()
    );
  resumed := found;
  return resumed;
end;
$$;

create or replace function public.lens_restore_license_release(
  p_activation_id uuid,
  p_lease_owner uuid,
  p_provider_license_id text,
  p_previous_instance_id text,
  p_restored_instance_id text,
  p_request_id text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  source_account_id uuid;
  source_account public.lens_accounts%rowtype;
  operation public.license_activation_operations%rowtype;
  previous_entitlement public.entitlements%rowtype;
begin
  select account_id into source_account_id
  from public.entitlements
  where provider = 'lemon_squeezy'
    and provider_license_id = p_provider_license_id
    and provider_instance_id in (p_previous_instance_id, p_restored_instance_id);
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_activation_release_binding_missing';
  end if;

  select * into source_account
  from public.lens_accounts
  where id = source_account_id
  for update;
  if not found or source_account.lifecycle_state <> 'active' then
    raise exception using errcode = 'P0001', message = 'lens_activation_release_binding_missing';
  end if;

  select * into operation
  from public.license_activation_operations
  where id = p_activation_id
  for update;
  if not found or operation.status <> 'pending' or not exists (
    select 1 from public.account_activation_leases lease
    where lease.operation_id = operation.id
      and lease.lease_owner = p_lease_owner
      and lease.leased_until > now()
  ) or not exists (
    select 1 from public.license_activation_leases lease
    where lease.operation_id = operation.id
      and lease.lease_owner = p_lease_owner
      and lease.leased_until > now()
  ) then
    raise exception using errcode = 'P0001', message = 'lens_activation_release_checkpoint_invalid';
  end if;

  select * into previous_entitlement
  from public.entitlements
  where account_id = source_account.id
    and provider = 'lemon_squeezy'
    and provider_license_id = p_provider_license_id
    and provider_instance_id in (p_previous_instance_id, p_restored_instance_id)
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_activation_release_binding_missing';
  end if;

  update public.entitlements
  set provider_instance_id = p_restored_instance_id,
      updated_at = now()
  where id = previous_entitlement.id;

  update public.license_activation_operations
  set provider_instance_id = p_restored_instance_id,
      updated_at = now()
  where account_id = previous_entitlement.account_id
    and provider_license_id = previous_entitlement.provider_license_id
    and provider_instance_id in (p_previous_instance_id, p_restored_instance_id)
    and status = 'completed';

  insert into public.account_lifecycle_events (
    account_id, event_type, request_id
  ) values (
    previous_entitlement.account_id,
    'license_release_compensated',
    p_request_id
  ) on conflict (account_id, event_type, request_id) do nothing;
end;
$$;

create or replace function public.lens_complete_license_activation(
  p_activation_id uuid,
  p_lease_owner uuid,
  p_provider_license_id text,
  p_provider_instance_id text,
  p_provider_customer_id text,
  p_provider_email text,
  p_status text,
  p_valid_until timestamptz,
  p_grace_until timestamptz,
  p_license_key_digest text,
  p_license_key_digest_version text,
  p_request_id text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  operation_account_id uuid;
  resolved_account public.lens_accounts%rowtype;
  operation public.license_activation_operations%rowtype;
  released_entitlement public.entitlements%rowtype;
begin
  select account_id into operation_account_id
  from public.license_activation_operations
  where id = p_activation_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_activation_missing';
  end if;

  select * into resolved_account
  from public.lens_accounts
  where id = operation_account_id
  for update;
  if not found or resolved_account.lifecycle_state <> 'active' then
    raise exception using errcode = 'P0001', message = 'lens_account_inactive';
  end if;

  select * into operation
  from public.license_activation_operations
  where id = p_activation_id and account_id = resolved_account.id
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_activation_missing';
  end if;
  if (p_license_key_digest is null) <> (p_license_key_digest_version is null)
    or (p_license_key_digest is not null and p_license_key_digest !~ '^[0-9a-f]{64}$')
    or (
      p_license_key_digest_version is not null
      and p_license_key_digest_version !~ '^[A-Za-z0-9._-]{1,32}$'
    ) then
    raise exception using errcode = 'P0001', message = 'lens_activation_digest_invalid';
  end if;
  if p_license_key_digest is not null then
    if operation.status <> 'completed' then
      raise exception using errcode = 'P0001', message = 'lens_activation_digest_migration_invalid';
    end if;
    update public.license_activation_operations
    set license_key_digest = p_license_key_digest,
        license_key_digest_version = p_license_key_digest_version
    where id = operation.id
    returning * into operation;
  end if;
  if operation.status not in ('pending', 'completed', 'reconciliation_required') then
    raise exception using errcode = 'P0001', message = 'lens_activation_reconciliation_required';
  end if;
  if operation.status <> 'completed' and not exists (
    select 1
    from public.license_activation_leases lease
    where lease.operation_id = operation.id
      and lease.license_key_digest_version = operation.license_key_digest_version
      and lease.license_key_digest = operation.license_key_digest
      and lease.lease_owner = p_lease_owner
      and lease.leased_until > now()
  ) then
    raise exception using errcode = 'P0001', message = 'lens_activation_lease_lost';
  end if;
  if operation.status <> 'completed' and not exists (
    select 1
    from public.account_activation_leases lease
    where lease.account_id = operation.account_id
      and lease.operation_id = operation.id
      and lease.lease_owner = p_lease_owner
      and lease.leased_until > now()
  ) then
    raise exception using errcode = 'P0001', message = 'lens_activation_account_lease_lost';
  end if;

  if operation.provider_license_id is distinct from p_provider_license_id then
    raise exception using errcode = 'P0001', message = 'lens_activation_provider_identity_conflict';
  end if;
  if operation.status = 'completed'
    and operation.provider_instance_id is distinct from p_provider_instance_id then
    raise exception using errcode = 'P0001', message = 'lens_activation_provider_instance_conflict';
  end if;
  for released_entitlement in
    select *
    from public.entitlements e
    where e.provider = 'lemon_squeezy'
      and (
        (
          e.account_id = operation.account_id
          and (
            e.provider_license_id is distinct from p_provider_license_id
            or e.provider_instance_id is distinct from p_provider_instance_id
          )
        )
        or (e.account_id <> operation.account_id and e.provider_license_id = p_provider_license_id)
      )
    for update
  loop
    update public.entitlements
    set tier = 'free',
        source = 'none',
        status = 'revoked',
        provider = null,
        provider_customer_id = null,
        provider_license_id = null,
        provider_instance_id = null,
        provider_email = null,
        license_key_digest = null,
        license_key_digest_version = null,
        valid_until = null,
        grace_until = null,
        updated_at = now()
    where id = released_entitlement.id;

    update public.license_activation_operations
    set status = 'failed',
        error_code = 'license_transferred_out',
        updated_at = now()
    where account_id = released_entitlement.account_id
      and provider_license_id = released_entitlement.provider_license_id
      and provider_instance_id = released_entitlement.provider_instance_id
      and status = 'completed';

    insert into public.account_lifecycle_events (
      account_id, event_type, request_id
    ) values (
      released_entitlement.account_id,
      case
        when released_entitlement.account_id = operation.account_id then 'license_replaced'
        else 'license_transferred_out'
      end,
      p_request_id
    ) on conflict (account_id, event_type, request_id) do nothing;
  end loop;

  insert into public.entitlements (
    account_id,
    tier,
    source,
    status,
    provider,
    provider_customer_id,
    provider_license_id,
    provider_instance_id,
    provider_email,
    license_key_digest,
    license_key_digest_version,
    valid_until,
    grace_until
  ) values (
    operation.account_id,
    case when p_status in ('active', 'grace') then 'pro' else 'free' end,
    'license_key',
    p_status,
    'lemon_squeezy',
    p_provider_customer_id,
    p_provider_license_id,
    p_provider_instance_id,
    p_provider_email,
    operation.license_key_digest,
    operation.license_key_digest_version,
    p_valid_until,
    p_grace_until
  )
  on conflict (account_id) do update
  set tier = excluded.tier,
      source = excluded.source,
      status = excluded.status,
      provider = excluded.provider,
      provider_customer_id = excluded.provider_customer_id,
      provider_license_id = excluded.provider_license_id,
      provider_instance_id = excluded.provider_instance_id,
      provider_email = excluded.provider_email,
      license_key_digest = excluded.license_key_digest,
      license_key_digest_version = excluded.license_key_digest_version,
      valid_until = excluded.valid_until,
      grace_until = excluded.grace_until,
      updated_at = now();

  update public.license_activation_operations
  set status = 'completed',
      provider_license_id = p_provider_license_id,
      provider_instance_id = p_provider_instance_id,
      error_code = null,
      updated_at = now()
  where id = operation.id;

  delete from public.license_activation_leases where operation_id = operation.id;
  delete from public.account_activation_leases where operation_id = operation.id;

  insert into public.account_lifecycle_events (
    account_id, installation_id, event_type, request_id
  ) values (
    operation.account_id, operation.installation_id, 'license_activation_completed', p_request_id
  ) on conflict (account_id, event_type, request_id) do nothing;
end;
$$;

create or replace function public.lens_fail_license_activation(
  p_activation_id uuid,
  p_lease_owner uuid,
  p_status text,
  p_error_code text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  if p_status not in ('failed', 'reconciliation_required') then
    raise exception using errcode = 'P0001', message = 'lens_activation_invalid_failure_state';
  end if;
  update public.license_activation_operations
  set status = p_status, error_code = p_error_code, updated_at = now()
  where id = p_activation_id
    and status = 'pending'
    and exists (
      select 1 from public.account_activation_leases lease
      where lease.operation_id = p_activation_id
        and lease.lease_owner = p_lease_owner
        and lease.leased_until > now()
    )
    and exists (
      select 1 from public.license_activation_leases lease
      where lease.operation_id = p_activation_id
        and lease.lease_owner = p_lease_owner
        and lease.leased_until > now()
    );
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_activation_lease_lost';
  end if;
  if p_status = 'failed' then
    delete from public.license_activation_leases
    where operation_id = p_activation_id and lease_owner = p_lease_owner;
    delete from public.account_activation_leases
    where operation_id = p_activation_id and lease_owner = p_lease_owner;
  else
    update public.license_activation_leases
    set leased_until = now() + interval '5 minutes', updated_at = now()
    where operation_id = p_activation_id and lease_owner = p_lease_owner;
    update public.account_activation_leases
    set leased_until = now() + interval '5 minutes', updated_at = now()
    where operation_id = p_activation_id and lease_owner = p_lease_owner;
  end if;
end;
$$;

create or replace function public.lens_begin_account_deletion(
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
  job_status text,
  provider_license_id text,
  provider_instance_id text,
  entitlement_source text
)
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  resolved_account public.lens_accounts%rowtype;
  job public.account_deletion_jobs%rowtype;
  bound_entitlement public.entitlements%rowtype;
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
  where account_id = resolved_account.id
  for update;

  if job.id is not null and job.status = 'completed' then
    select * into bound_entitlement
    from public.entitlements
    where account_id = resolved_account.id;
    return query select
      job.id,
      resolved_account.id,
      job.status,
      bound_entitlement.provider_license_id,
      bound_entitlement.provider_instance_id,
      coalesce(bound_entitlement.source, 'none');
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

  if job.id is not null and job.status in ('provider_released', 'auth_delete_failed', 'auth_deleted') then
    select * into bound_entitlement
    from public.entitlements
    where account_id = resolved_account.id;
    return query select
      job.id,
      resolved_account.id,
      job.status,
      bound_entitlement.provider_license_id,
      bound_entitlement.provider_instance_id,
      coalesce(bound_entitlement.source, 'none');
    return;
  end if;

  if resolved_account.lifecycle_state = 'suspended' then
    raise exception using errcode = 'P0001', message = 'lens_account_inactive';
  end if;

  if exists (
    select 1
    from public.license_activation_operations operation
    where operation.account_id = resolved_account.id
      and operation.status in ('pending', 'reconciliation_required')
  ) then
    raise exception using errcode = 'P0001', message = 'lens_activation_in_progress';
  end if;

  if exists (
    select 1
    from public.account_activation_leases lease
    where lease.account_id = resolved_account.id and lease.leased_until > now()
  ) then
    raise exception using errcode = 'P0001', message = 'lens_activation_in_progress';
  end if;

  select * into bound_entitlement
  from public.entitlements
  where account_id = resolved_account.id
  for update;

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
  on conflict (account_id) do update
  set attempt_count = public.account_deletion_jobs.attempt_count + 1,
      last_error_code = null,
      next_attempt_at = null,
      updated_at = now()
  returning * into job;

  insert into public.account_lifecycle_events (
    account_id, session_id, event_type, request_id
  ) values (
    resolved_account.id, p_session_id, 'account_deletion_requested', p_request_id
  ) on conflict (account_id, event_type, request_id) do nothing;

  return query select
    job.id,
    resolved_account.id,
    job.status,
    bound_entitlement.provider_license_id,
    bound_entitlement.provider_instance_id,
    coalesce(bound_entitlement.source, 'none');
end;
$$;

create or replace function public.lens_mark_account_provider_released(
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
  if not found or job.status not in ('requested', 'provider_released') then
    raise exception using errcode = 'P0001', message = 'lens_provider_release_checkpoint_invalid';
  end if;

  update public.entitlements
  set tier = 'free',
      source = 'none',
      status = 'revoked',
      provider = null,
      provider_customer_id = null,
      provider_license_id = null,
      provider_instance_id = null,
      provider_email = null,
      license_key_digest = null,
      license_key_digest_version = null,
      valid_until = null,
      grace_until = null,
      updated_at = now()
  where account_id = job.account_id;

  update public.account_deletion_jobs
  set status = 'provider_released',
      last_error_code = null,
      next_attempt_at = null,
      updated_at = now()
  where id = job.id;

  insert into public.account_lifecycle_events (
    account_id, event_type, request_id
  ) values (
    job.account_id, 'account_license_released', p_request_id
  ) on conflict (account_id, event_type, request_id) do nothing;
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
  where id = p_job_id and status in ('provider_released', 'auth_delete_failed', 'auth_deleted');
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
  set status = case
        when status = 'auth_deleted' then 'auth_deleted'
        when status in ('provider_released', 'auth_delete_failed') then 'auth_delete_failed'
        else 'requested'
      end,
      last_error_code = p_error_code,
      next_attempt_at = now() + make_interval(secs => greatest(p_retry_after_seconds, 1)),
      updated_at = now()
  where id = p_job_id
    and status in ('requested', 'provider_released', 'auth_delete_failed', 'auth_deleted');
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

  delete from public.license_activation_leases lease
  using public.license_activation_operations operation
  where lease.operation_id = operation.id and operation.account_id = job.account_id;

  delete from public.account_activation_leases where account_id = job.account_id;

  update public.lens_installations
  set account_id = null, status = 'revoked', updated_at = now()
  where account_id = job.account_id;

  update public.entitlements
  set tier = 'free', status = 'revoked', updated_at = now()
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

create or replace function public.lens_claim_account_deletions(p_limit integer)
returns table (
  job_id uuid,
  supabase_user_id uuid,
  job_status text,
  provider_license_id text,
  provider_instance_id text,
  entitlement_source text
)
language sql
security definer
set search_path = pg_catalog
as $$
  with candidates as (
    select id
    from public.account_deletion_jobs
    where p_limit between 1 and 100
      and status in ('requested', 'provider_released', 'auth_delete_failed', 'auth_deleted')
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
  returning
    jobs.id,
    jobs.supabase_user_id,
    jobs.status,
    (
      select e.provider_license_id
      from public.entitlements e
      where e.account_id = jobs.account_id
    ),
    (
      select e.provider_instance_id
      from public.entitlements e
      where e.account_id = jobs.account_id
    ),
    coalesce((
      select e.source
      from public.entitlements e
      where e.account_id = jobs.account_id
    ), 'none');
$$;

revoke execute on function public.lens_bootstrap_account(uuid, uuid, uuid, text, text, text, text, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_get_entitlement(uuid, uuid, text, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_begin_license_activation(uuid, uuid, uuid, text, text, text, text, text, text, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_prepare_license_activation(uuid, uuid, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_resume_license_activation(uuid, uuid)
  from public, anon, authenticated;
revoke execute on function public.lens_restore_license_release(uuid, uuid, text, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_complete_license_activation(uuid, uuid, text, text, text, text, text, timestamptz, timestamptz, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_fail_license_activation(uuid, uuid, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_begin_account_deletion(uuid, uuid, uuid, text, text, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.lens_mark_account_provider_released(uuid, text)
  from public, anon, authenticated;
revoke execute on function public.lens_mark_account_auth_deleted(uuid)
  from public, anon, authenticated;
revoke execute on function public.lens_mark_account_deletion_failure(uuid, text, integer)
  from public, anon, authenticated;
revoke execute on function public.lens_complete_account_deletion(uuid, text)
  from public, anon, authenticated;
revoke execute on function public.lens_claim_account_deletions(integer)
  from public, anon, authenticated;

grant execute on function public.lens_bootstrap_account(uuid, uuid, uuid, text, text, text, text, text, text, text)
  to service_role;
grant execute on function public.lens_get_entitlement(uuid, uuid, text, text, text, text)
  to service_role;
grant execute on function public.lens_begin_license_activation(uuid, uuid, uuid, text, text, text, text, text, text, text, text, text)
  to service_role;
grant execute on function public.lens_prepare_license_activation(uuid, uuid, text, text)
  to service_role;
grant execute on function public.lens_resume_license_activation(uuid, uuid)
  to service_role;
grant execute on function public.lens_restore_license_release(uuid, uuid, text, text, text, text)
  to service_role;
grant execute on function public.lens_complete_license_activation(uuid, uuid, text, text, text, text, text, timestamptz, timestamptz, text, text, text)
  to service_role;
grant execute on function public.lens_fail_license_activation(uuid, uuid, text, text)
  to service_role;
grant execute on function public.lens_begin_account_deletion(uuid, uuid, uuid, text, text, text, text, text)
  to service_role;
grant execute on function public.lens_mark_account_provider_released(uuid, text)
  to service_role;
grant execute on function public.lens_mark_account_auth_deleted(uuid)
  to service_role;
grant execute on function public.lens_mark_account_deletion_failure(uuid, text, integer)
  to service_role;
grant execute on function public.lens_complete_account_deletion(uuid, text)
  to service_role;
grant execute on function public.lens_claim_account_deletions(integer)
  to service_role;
