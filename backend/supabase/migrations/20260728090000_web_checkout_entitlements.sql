-- PS-199: account-bound Lemon Squeezy checkout and webhook entitlement sync.

alter table public.entitlements
  add column provider_order_id text check (
    provider_order_id is null or provider_order_id ~ '^[1-9][0-9]{0,18}$'
  ),
  add column provider_subscription_id text check (
    provider_subscription_id is null or provider_subscription_id ~ '^[1-9][0-9]{0,18}$'
  ),
  add column provider_event_at timestamptz,
  add column provider_event_key text;

create unique index entitlements_provider_order_id_idx
  on public.entitlements(provider, provider_order_id)
  where provider_order_id is not null;

create unique index entitlements_provider_subscription_id_idx
  on public.entitlements(provider, provider_subscription_id)
  where provider_subscription_id is not null;

create table public.billing_checkout_sessions (
  id uuid primary key,
  account_id uuid not null references public.lens_accounts(id) on delete cascade,
  plan_id text not null check (plan_id ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  provider_variant_id text not null check (provider_variant_id ~ '^[1-9][0-9]{0,18}$'),
  provider_checkout_id text unique check (
    provider_checkout_id is null or char_length(provider_checkout_id) between 1 and 128
  ),
  provider_checkout_url text check (
    provider_checkout_url is null or char_length(provider_checkout_url) between 1 and 2048
  ),
  status text not null default 'pending'
    check (status in ('pending', 'created', 'ordered', 'completed', 'failed', 'expired')),
  request_id text not null check (char_length(request_id) between 1 and 128),
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index billing_checkout_sessions_account_id_idx
  on public.billing_checkout_sessions(account_id, created_at desc);

create table public.billing_contracts (
  checkout_session_id uuid primary key
    references public.billing_checkout_sessions(id) on delete cascade,
  account_id uuid not null references public.lens_accounts(id) on delete cascade,
  provider text not null check (provider = 'lemon_squeezy'),
  provider_customer_id text,
  provider_email text,
  provider_order_id text unique check (
    provider_order_id is null or provider_order_id ~ '^[1-9][0-9]{0,18}$'
  ),
  provider_subscription_id text unique check (
    provider_subscription_id is null or provider_subscription_id ~ '^[1-9][0-9]{0,18}$'
  ),
  status text not null check (status in ('active', 'expired', 'grace', 'revoked')),
  valid_until timestamptz,
  grace_until timestamptz,
  provider_event_at timestamptz not null,
  provider_event_precedence smallint not null check (
    provider_event_precedence between 10 and 40
  ),
  provider_event_key text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (status <> 'grace' or grace_until is not null)
);

create index billing_contracts_account_id_idx
  on public.billing_contracts(account_id, provider_event_at desc);

create table public.billing_webhook_events (
  event_key text primary key check (char_length(event_key) between 1 and 160),
  checkout_session_id uuid not null references public.billing_checkout_sessions(id) on delete cascade,
  account_id uuid not null references public.lens_accounts(id) on delete cascade,
  event_name text not null check (char_length(event_name) between 1 and 64),
  provider_event_at timestamptz not null,
  provider_resource_id text not null,
  payload_digest text not null check (payload_digest ~ '^[0-9a-f]{64}$'),
  request_id text not null check (char_length(request_id) between 1 and 128),
  result text not null default 'processing'
    check (result in ('processing', 'applied', 'ignored')),
  created_at timestamptz not null default now(),
  processed_at timestamptz
);

create index billing_webhook_events_account_id_idx
  on public.billing_webhook_events(account_id, provider_event_at desc);

create table public.account_deletion_subscription_releases (
  job_id uuid not null references public.account_deletion_jobs(id) on delete cascade,
  provider_subscription_id text not null
    check (provider_subscription_id ~ '^[1-9][0-9]{0,18}$'),
  status text not null default 'pending' check (status in ('pending', 'released')),
  created_at timestamptz not null default now(),
  released_at timestamptz,
  primary key (job_id, provider_subscription_id)
);

insert into public.account_deletion_subscription_releases (
  job_id,
  provider_subscription_id
)
select job.id, contract.provider_subscription_id
from public.account_deletion_jobs job
join public.billing_contracts contract on contract.account_id = job.account_id
where job.status = 'requested'
  and contract.provider_subscription_id is not null
on conflict (job_id, provider_subscription_id) do nothing;

alter table public.billing_checkout_sessions enable row level security;
alter table public.billing_checkout_sessions force row level security;
alter table public.billing_contracts enable row level security;
alter table public.billing_contracts force row level security;
alter table public.billing_webhook_events enable row level security;
alter table public.billing_webhook_events force row level security;
alter table public.account_deletion_subscription_releases enable row level security;
alter table public.account_deletion_subscription_releases force row level security;

revoke all on table public.billing_checkout_sessions from public, anon, authenticated;
revoke all on table public.billing_contracts from public, anon, authenticated;
revoke all on table public.billing_webhook_events from public, anon, authenticated;
revoke all on table public.account_deletion_subscription_releases from public, anon, authenticated;
grant select, insert, update, delete on table public.billing_checkout_sessions to service_role;
grant select, insert, update, delete on table public.billing_contracts to service_role;
grant select, insert, update, delete on table public.billing_webhook_events to service_role;
grant select, insert, update, delete
on table public.account_deletion_subscription_releases to service_role;

create or replace function public.lens_reserve_web_checkout(
  p_checkout_session_id uuid,
  p_account_id uuid,
  p_plan_id text,
  p_provider_variant_id text,
  p_expires_at timestamptz,
  p_request_id text
)
returns table (
  checkout_url text,
  checkout_expires_at timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  account_state text;
  active_entitlement public.entitlements%rowtype;
  reusable_checkout public.billing_checkout_sessions%rowtype;
begin
  select lifecycle_state into account_state
  from public.lens_accounts
  where id = p_account_id
  for update;

  if not found or account_state <> 'active' then
    raise exception using errcode = 'P0001', message = 'lens_account_inactive';
  end if;

  select * into active_entitlement
  from public.entitlements
  where account_id = p_account_id
  for update;

  if found
    and active_entitlement.source = 'license_key'
    and (
      (
        active_entitlement.status = 'active'
        and (
          active_entitlement.valid_until is null
          or active_entitlement.valid_until > now()
        )
      )
      or (
        active_entitlement.status = 'grace'
        and active_entitlement.grace_until > now()
      )
    )
  then
    raise exception using errcode = 'P0001', message = 'lens_license_entitlement_conflict';
  end if;

  if exists (
    select 1
    from public.license_activation_operations operation
    where operation.account_id = p_account_id
      and operation.status in ('pending', 'reconciliation_required')
  ) then
    raise exception using errcode = 'P0001', message = 'lens_activation_in_progress';
  end if;

  select * into reusable_checkout
  from public.billing_checkout_sessions checkout
  where checkout.account_id = p_account_id
    and checkout.plan_id = p_plan_id
    and checkout.provider_variant_id = p_provider_variant_id
    and checkout.status = 'created'
    and checkout.expires_at > now()
    and checkout.provider_checkout_url is not null
  order by checkout.created_at desc
  limit 1;

  if found then
    return query select
      reusable_checkout.provider_checkout_url,
      reusable_checkout.expires_at;
    return;
  end if;

  if exists (
    select 1
    from public.account_activation_leases lease
    where lease.account_id = p_account_id
      and lease.leased_until > now()
  ) then
    raise exception using errcode = 'P0001', message = 'lens_activation_in_progress';
  end if;

  if exists (
    select 1
    from public.billing_checkout_sessions checkout
    where checkout.account_id = p_account_id
      and (
        (
          checkout.status in ('pending', 'created')
          and checkout.expires_at > now()
        )
        or checkout.status = 'ordered'
      )
  ) then
    raise exception using errcode = 'P0001', message = 'lens_checkout_in_progress';
  end if;

  insert into public.billing_checkout_sessions (
    id,
    account_id,
    plan_id,
    provider_variant_id,
    expires_at,
    request_id
  ) values (
    p_checkout_session_id,
    p_account_id,
    p_plan_id,
    p_provider_variant_id,
    p_expires_at,
    p_request_id
  );

  return query select null::text, null::timestamptz;
end;
$$;

create or replace function public.lens_block_license_activation_during_checkout()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  perform 1
  from public.lens_accounts
  where id = new.account_id
  for update;

  if exists (
    select 1
    from public.billing_checkout_sessions checkout
    where checkout.account_id = new.account_id
      and (
        (
          checkout.status in ('pending', 'created')
          and checkout.expires_at > now()
        )
        or checkout.status = 'ordered'
      )
  ) then
    raise exception using errcode = 'P0001', message = 'lens_checkout_in_progress';
  end if;

  return new;
end;
$$;

create trigger license_activation_checkout_fence
before insert or update on public.license_activation_operations
for each row execute function public.lens_block_license_activation_during_checkout();

create or replace function public.lens_claim_completed_activation_refresh(
  p_activation_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  operation_account_id uuid;
  operation_status text;
  account_state text;
  refresh_lease_owner uuid := gen_random_uuid();
begin
  select account_id into operation_account_id
  from public.license_activation_operations
  where id = p_activation_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_activation_missing';
  end if;

  select lifecycle_state into account_state
  from public.lens_accounts
  where id = operation_account_id
  for update;
  if not found or account_state <> 'active' then
    raise exception using errcode = 'P0001', message = 'lens_account_inactive';
  end if;

  select status into operation_status
  from public.license_activation_operations
  where id = p_activation_id
    and account_id = operation_account_id
  for update;
  if not found or operation_status <> 'completed' then
    raise exception using errcode = 'P0001', message = 'lens_activation_reconciliation_required';
  end if;

  if exists (
    select 1
    from public.billing_checkout_sessions checkout
    where checkout.account_id = operation_account_id
      and (
        (
          checkout.status in ('pending', 'created')
          and checkout.expires_at > now()
        )
        or checkout.status = 'ordered'
      )
  ) then
    raise exception using errcode = 'P0001', message = 'lens_checkout_in_progress';
  end if;

  delete from public.account_activation_leases lease
  where lease.account_id = operation_account_id
    and lease.leased_until <= now();

  insert into public.account_activation_leases (
    account_id,
    operation_id,
    lease_owner,
    leased_until
  ) values (
    operation_account_id,
    p_activation_id,
    refresh_lease_owner,
    now() + interval '5 minutes'
  ) on conflict (account_id) do nothing;
  if not found then
    raise exception using errcode = 'P0001', message = 'lens_activation_in_progress';
  end if;

  return refresh_lease_owner;
end;
$$;

create or replace function public.lens_release_completed_activation_refresh(
  p_activation_id uuid,
  p_lease_owner uuid
)
returns void
language sql
security definer
set search_path = pg_catalog
as $$
  delete from public.account_activation_leases
  where operation_id = p_activation_id
    and lease_owner = p_lease_owner;
$$;

create or replace function public.lens_apply_web_checkout_event(
  p_event_key text,
  p_event_name text,
  p_checkout_session_id uuid,
  p_reference_expires_at timestamptz,
  p_provider_event_at timestamptz,
  p_provider_resource_id text,
  p_provider_customer_id text,
  p_provider_order_id text,
  p_provider_subscription_id text,
  p_provider_variant_id text,
  p_provider_email text,
  p_status text,
  p_valid_until timestamptz,
  p_grace_until timestamptz,
  p_payload_digest text,
  p_request_id text
)
returns table (event_result text)
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  checkout public.billing_checkout_sessions%rowtype;
  account_state text;
  current_entitlement public.entitlements%rowtype;
  incoming_contract public.billing_contracts%rowtype;
  selected_contract public.billing_contracts%rowtype;
begin
  if p_checkout_session_id is not null then
    select * into checkout
    from public.billing_checkout_sessions
    where id = p_checkout_session_id
      and expires_at = p_reference_expires_at;
  elsif p_event_name in (
    'subscription_created',
    'subscription_updated',
    'subscription_paused',
    'subscription_unpaused',
    'subscription_cancelled',
    'subscription_resumed',
    'subscription_expired',
    'subscription_payment_refunded'
  )
    and p_provider_subscription_id is not null
  then
    select s.* into checkout
    from public.billing_checkout_sessions s
    join public.billing_contracts c on c.checkout_session_id = s.id
    where c.provider = 'lemon_squeezy'
      and c.provider_subscription_id = p_provider_subscription_id;
  elsif p_event_name = 'order_refunded'
    and p_provider_order_id is not null
  then
    select s.* into checkout
    from public.billing_checkout_sessions s
    join public.billing_contracts c on c.checkout_session_id = s.id
    where c.provider = 'lemon_squeezy'
      and c.provider_order_id = p_provider_order_id;
  end if;

  if not found then
    return query select 'ignored'::text;
    return;
  end if;

  select lifecycle_state into account_state
  from public.lens_accounts
  where id = checkout.account_id
  for update;

  if not found or account_state <> 'active' then
    return query select 'ignored'::text;
    return;
  end if;

  select * into checkout
  from public.billing_checkout_sessions
  where id = checkout.id
  for update;

  if not found or checkout.status in ('failed', 'expired') then
    return query select 'ignored'::text;
    return;
  end if;

  insert into public.billing_webhook_events (
    event_key,
    checkout_session_id,
    account_id,
    event_name,
    provider_event_at,
    provider_resource_id,
    payload_digest,
    request_id
  ) values (
    p_event_key,
    checkout.id,
    checkout.account_id,
    p_event_name,
    p_provider_event_at,
    p_provider_resource_id,
    p_payload_digest,
    p_request_id
  ) on conflict (event_key) do nothing;

  if not found then
    return query select 'duplicate'::text;
    return;
  end if;

  if p_provider_variant_id is not null
    and checkout.provider_variant_id <> p_provider_variant_id
    and not exists (
      select 1
      from public.billing_contracts c
      where c.checkout_session_id = checkout.id
        and c.provider_subscription_id = p_provider_subscription_id
    )
    and not exists (
      select 1
      from public.billing_contracts c
      where c.checkout_session_id = checkout.id
        and c.provider_order_id = p_provider_order_id
    )
  then
    update public.billing_webhook_events
    set result = 'ignored', processed_at = now()
    where event_key = p_event_key;
    return query select 'ignored'::text;
    return;
  end if;

  if p_provider_order_id is not null and exists (
    select 1
    from public.billing_contracts c
    where c.provider = 'lemon_squeezy'
      and c.provider_order_id = p_provider_order_id
      and c.account_id <> checkout.account_id
  ) then
    update public.billing_webhook_events
    set result = 'ignored', processed_at = now()
    where event_key = p_event_key;
    return query select 'ignored'::text;
    return;
  end if;

  if p_provider_order_id is not null and exists (
    select 1
    from public.billing_contracts c
    where c.checkout_session_id = checkout.id
      and c.provider_order_id is not null
      and c.provider_order_id <> p_provider_order_id
  ) then
    update public.billing_webhook_events
    set result = 'ignored', processed_at = now()
    where event_key = p_event_key;
    return query select 'ignored'::text;
    return;
  end if;

  if p_provider_subscription_id is not null and exists (
    select 1
    from public.billing_contracts c
    where c.provider = 'lemon_squeezy'
      and c.provider_subscription_id = p_provider_subscription_id
      and c.checkout_session_id <> checkout.id
  ) then
    update public.billing_webhook_events
    set result = 'ignored', processed_at = now()
    where event_key = p_event_key;
    return query select 'ignored'::text;
    return;
  end if;

  if p_provider_subscription_id is not null and exists (
    select 1
    from public.billing_contracts c
    where c.checkout_session_id = checkout.id
      and c.provider_subscription_id is not null
      and c.provider_subscription_id <> p_provider_subscription_id
  ) then
    update public.billing_webhook_events
    set result = 'ignored', processed_at = now()
    where event_key = p_event_key;
    return query select 'ignored'::text;
    return;
  end if;

  if p_provider_subscription_id is not null then
    update public.billing_contracts
    set provider_subscription_id = p_provider_subscription_id,
        updated_at = now()
    where checkout_session_id = checkout.id
      and (
        provider_subscription_id is null
        or provider_subscription_id = p_provider_subscription_id
      );

    if found then
      update public.billing_checkout_sessions
      set status = 'completed', updated_at = now()
      where id = checkout.id;
    end if;
  end if;

  insert into public.billing_contracts (
    checkout_session_id,
    account_id,
    provider,
    provider_customer_id,
    provider_email,
    provider_order_id,
    provider_subscription_id,
    status,
    valid_until,
    grace_until,
    provider_event_at,
    provider_event_precedence,
    provider_event_key
  ) values (
    checkout.id,
    checkout.account_id,
    'lemon_squeezy',
    p_provider_customer_id,
    p_provider_email,
    p_provider_order_id,
    p_provider_subscription_id,
    p_status,
    p_valid_until,
    p_grace_until,
    p_provider_event_at,
    case p_status
      when 'revoked' then 40
      when 'expired' then 30
      when 'grace' then 20
      else 10
    end,
    p_event_key
  )
  on conflict (checkout_session_id) do update
  set provider_customer_id = coalesce(
        excluded.provider_customer_id,
        public.billing_contracts.provider_customer_id
      ),
      provider_email = coalesce(excluded.provider_email, public.billing_contracts.provider_email),
      provider_order_id = coalesce(
        excluded.provider_order_id,
        public.billing_contracts.provider_order_id
      ),
      provider_subscription_id = coalesce(
        excluded.provider_subscription_id,
        public.billing_contracts.provider_subscription_id
      ),
      status = excluded.status,
      valid_until = excluded.valid_until,
      grace_until = excluded.grace_until,
      provider_event_at = excluded.provider_event_at,
      provider_event_precedence = excluded.provider_event_precedence,
      provider_event_key = excluded.provider_event_key,
      updated_at = now()
  where public.billing_contracts.provider_event_at < excluded.provider_event_at
    or (
      public.billing_contracts.provider_event_at = excluded.provider_event_at
      and (
        public.billing_contracts.provider_event_precedence <
          excluded.provider_event_precedence
        or (
          public.billing_contracts.provider_event_precedence =
            excluded.provider_event_precedence
          and public.billing_contracts.provider_event_key <
            excluded.provider_event_key
        )
      )
    )
  returning * into incoming_contract;

  if not found then
    update public.billing_webhook_events
    set result = 'ignored', processed_at = now()
    where event_key = p_event_key;
    return query select 'ignored'::text;
    return;
  end if;

  select * into current_entitlement
  from public.entitlements
  where account_id = checkout.account_id
  for update;

  if found
    and current_entitlement.source = 'license_key'
    and (
      (
        current_entitlement.status = 'active'
        and (
          current_entitlement.valid_until is null
          or current_entitlement.valid_until > now()
        )
      )
      or (
        current_entitlement.status = 'grace'
        and current_entitlement.grace_until > now()
      )
    )
  then
    update public.billing_webhook_events
    set result = 'ignored', processed_at = now()
    where event_key = p_event_key;
    return query select 'ignored'::text;
    return;
  end if;

  select * into selected_contract
  from public.billing_contracts
  where account_id = checkout.account_id
    and (
      (
        status = 'active'
        and (valid_until is null or valid_until > now())
      )
      or (
        status = 'grace'
        and grace_until > now()
      )
    )
  order by
    case status when 'active' then 0 else 1 end,
    case when status = 'grace' then grace_until end desc nulls last,
    provider_event_at desc,
    provider_event_precedence desc,
    provider_event_key desc
  limit 1;

  if not found then
    select * into selected_contract
    from public.billing_contracts
    where account_id = checkout.account_id
    order by provider_event_at desc, provider_event_key desc
    limit 1;
  end if;

  insert into public.entitlements (
    account_id,
    tier,
    source,
    status,
    provider,
    provider_customer_id,
    provider_email,
    provider_order_id,
    provider_subscription_id,
    provider_event_at,
    provider_event_key,
    valid_until,
    grace_until
  ) values (
    checkout.account_id,
    case when selected_contract.status in ('active', 'grace') then 'pro' else 'free' end,
    'web_checkout',
    selected_contract.status,
    'lemon_squeezy',
    selected_contract.provider_customer_id,
    selected_contract.provider_email,
    selected_contract.provider_order_id,
    selected_contract.provider_subscription_id,
    selected_contract.provider_event_at,
    selected_contract.provider_event_key,
    selected_contract.valid_until,
    selected_contract.grace_until
  )
  on conflict (account_id) do update
  set tier = excluded.tier,
      source = excluded.source,
      status = excluded.status,
      provider = excluded.provider,
      provider_customer_id = excluded.provider_customer_id,
      provider_license_id = null,
      provider_instance_id = null,
      provider_email = excluded.provider_email,
      provider_order_id = excluded.provider_order_id,
      provider_subscription_id = excluded.provider_subscription_id,
      provider_event_at = excluded.provider_event_at,
      provider_event_key = excluded.provider_event_key,
      license_key_digest = null,
      license_key_digest_version = null,
      valid_until = excluded.valid_until,
      grace_until = excluded.grace_until,
      updated_at = now();

  update public.billing_checkout_sessions
  set status = case
        when incoming_contract.provider_subscription_id is null then 'ordered'
        else 'completed'
      end,
      updated_at = now()
  where id = checkout.id;

  update public.billing_webhook_events
  set result = 'applied', processed_at = now()
  where event_key = p_event_key;

  insert into public.account_lifecycle_events (
    account_id, event_type, request_id
  ) values (
    checkout.account_id, 'web_checkout_entitlement_updated', p_request_id
  ) on conflict (account_id, event_type, request_id) do nothing;

  return query select 'applied'::text;
end;
$$;

create or replace function public.lens_restore_web_entitlement_for_account(
  p_account_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  current_entitlement public.entitlements%rowtype;
  selected_contract public.billing_contracts%rowtype;
begin
  select * into current_entitlement
  from public.entitlements
  where account_id = p_account_id
  for update;

  if not found
    or current_entitlement.source <> 'license_key'
    or (
      current_entitlement.status = 'active'
      and (
        current_entitlement.valid_until is null
        or current_entitlement.valid_until > now()
      )
    )
    or (
      current_entitlement.status = 'grace'
      and current_entitlement.grace_until > now()
    )
  then
    return false;
  end if;

  select * into selected_contract
  from public.billing_contracts
  where account_id = p_account_id
    and (
      (
        status = 'active'
        and (valid_until is null or valid_until > now())
      )
      or (
        status = 'grace'
        and grace_until > now()
      )
    )
  order by
    case status when 'active' then 0 else 1 end,
    case when status = 'grace' then grace_until end desc nulls last,
    provider_event_at desc,
    provider_event_precedence desc,
    provider_event_key desc
  limit 1;

  if not found then
    return false;
  end if;

  update public.entitlements
  set tier = 'pro',
      source = 'web_checkout',
      status = selected_contract.status,
      provider = 'lemon_squeezy',
      provider_customer_id = selected_contract.provider_customer_id,
      provider_license_id = null,
      provider_instance_id = null,
      provider_email = selected_contract.provider_email,
      provider_order_id = selected_contract.provider_order_id,
      provider_subscription_id = selected_contract.provider_subscription_id,
      provider_event_at = selected_contract.provider_event_at,
      provider_event_key = selected_contract.provider_event_key,
      license_key_digest = null,
      license_key_digest_version = null,
      valid_until = selected_contract.valid_until,
      grace_until = selected_contract.grace_until,
      updated_at = now()
  where id = current_entitlement.id
    and source = 'license_key';

  return found;
end;
$$;

create or replace function public.lens_restore_web_entitlement_after_license_precedence()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  perform public.lens_restore_web_entitlement_for_account(new.account_id);
  return new;
end;
$$;

create trigger entitlements_restore_web_after_license_precedence
after insert or update on public.entitlements
for each row execute function
  public.lens_restore_web_entitlement_after_license_precedence();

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

  perform public.lens_restore_web_entitlement_for_account(resolved_account.id);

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

create or replace function public.lens_close_web_billing_for_inactive_account()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  if old.lifecycle_state = 'active'
    and new.lifecycle_state in ('deleting', 'deleted')
  then
    update public.billing_checkout_sessions
    set status = 'expired', updated_at = now()
    where account_id = new.id
      and status in ('pending', 'created', 'ordered', 'completed');

    update public.billing_contracts
    set status = 'revoked',
        valid_until = null,
        grace_until = null,
        updated_at = now()
    where account_id = new.id
      and status <> 'revoked';
  end if;

  if old.lifecycle_state <> 'deleted'
    and new.lifecycle_state = 'deleted'
  then
    delete from public.billing_webhook_events
    where account_id = new.id;

    delete from public.billing_contracts
    where account_id = new.id;

    delete from public.billing_checkout_sessions
    where account_id = new.id;

    delete from public.account_deletion_subscription_releases release
    using public.account_deletion_jobs job
    where release.job_id = job.id
      and job.account_id = new.id;

    update public.entitlements
    set provider_customer_id = null,
        provider_email = null,
        provider_order_id = null,
        provider_subscription_id = null,
        provider_event_at = null,
        provider_event_key = null,
        updated_at = now()
    where account_id = new.id;
  end if;
  return new;
end;
$$;

create trigger lens_accounts_close_web_billing
after update of lifecycle_state on public.lens_accounts
for each row execute function public.lens_close_web_billing_for_inactive_account();

create or replace function public.lens_begin_account_deletion_with_billing(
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
  provider_subscription_ids text[],
  entitlement_source text
)
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  resolved_account_id uuid;
  deletion record;
begin
  select id into resolved_account_id
  from public.lens_accounts
  where supabase_user_id = p_user_id
  for update;

  if exists (
    select 1
    from public.billing_checkout_sessions checkout
    where checkout.account_id = resolved_account_id
      and (
        (
          checkout.status in ('pending', 'created')
          and checkout.expires_at + interval '24 hours' > now()
        )
        or checkout.status = 'ordered'
      )
  ) then
    raise exception using errcode = 'P0001', message = 'lens_checkout_in_progress';
  end if;

  select * into deletion
  from public.lens_begin_account_deletion(
    p_user_id,
    p_session_id,
    p_installation_id,
    p_secret_digest,
    p_secret_digest_version,
    p_previous_secret_digest,
    p_previous_secret_digest_version,
    p_request_id
  );

  if deletion.job_status = 'requested' then
    insert into public.account_deletion_subscription_releases (
      job_id,
      provider_subscription_id
    )
    select deletion.job_id, contract.provider_subscription_id
    from public.billing_contracts contract
    where contract.account_id = deletion.account_id
      and contract.provider_subscription_id is not null
    on conflict (job_id, provider_subscription_id) do nothing;
  end if;

  return query select
    deletion.job_id,
    deletion.account_id,
    deletion.job_status,
    deletion.provider_license_id,
    deletion.provider_instance_id,
    coalesce((
      select array_agg(pending.provider_subscription_id order by pending.provider_subscription_id)
      from (
        select release.provider_subscription_id
        from public.account_deletion_subscription_releases release
        where release.job_id = deletion.job_id
          and release.status = 'pending'
        order by release.provider_subscription_id
        limit 4
      ) pending
    ), '{}'::text[]),
    deletion.entitlement_source;
end;
$$;

create or replace function public.lens_claim_account_deletions_with_billing(p_limit integer)
returns table (
  job_id uuid,
  supabase_user_id uuid,
  job_status text,
  provider_license_id text,
  provider_instance_id text,
  provider_subscription_ids text[],
  entitlement_source text
)
language sql
security definer
set search_path = pg_catalog
as $$
  select
    deletion.job_id,
    deletion.supabase_user_id,
    deletion.job_status,
    deletion.provider_license_id,
    deletion.provider_instance_id,
    coalesce((
      select array_agg(pending.provider_subscription_id order by pending.provider_subscription_id)
      from (
        select release.provider_subscription_id
        from public.account_deletion_subscription_releases release
        where release.job_id = deletion.job_id
          and release.status = 'pending'
        order by release.provider_subscription_id
        limit 4
      ) pending
    ), '{}'::text[]),
    deletion.entitlement_source
  from public.lens_claim_account_deletions(p_limit) deletion;
$$;

create or replace function public.lens_mark_account_subscription_released(
  p_job_id uuid,
  p_provider_subscription_id text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  update public.account_deletion_subscription_releases
  set status = 'released',
      released_at = coalesce(released_at, now())
  where job_id = p_job_id
    and provider_subscription_id = p_provider_subscription_id
    and status = 'pending';

  if not found and not exists (
    select 1
    from public.account_deletion_subscription_releases release
    where release.job_id = p_job_id
      and release.provider_subscription_id = p_provider_subscription_id
      and release.status = 'released'
  ) then
    raise exception using
      errcode = 'P0001',
      message = 'lens_subscription_release_checkpoint_invalid';
  end if;
end;
$$;

create or replace function public.lens_require_subscription_release_before_provider_checkpoint()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  if new.status = 'provider_released' and exists (
    select 1
    from public.account_deletion_subscription_releases release
    where release.job_id = new.id
      and release.status = 'pending'
  ) then
    raise exception using errcode = 'P0001', message = 'lens_subscription_release_pending';
  end if;
  return new;
end;
$$;

create trigger account_deletion_subscription_release_fence
before update of status on public.account_deletion_jobs
for each row execute function
  public.lens_require_subscription_release_before_provider_checkpoint();

revoke execute on function public.lens_apply_web_checkout_event(
  text, text, uuid, timestamptz, timestamptz, text, text, text, text, text, text,
  text, timestamptz, timestamptz, text, text
) from public, anon, authenticated;

revoke execute on function public.lens_reserve_web_checkout(
  uuid, uuid, text, text, timestamptz, text
) from public, anon, authenticated;

revoke execute on function public.lens_block_license_activation_during_checkout()
from public, anon, authenticated;

revoke execute on function public.lens_restore_web_entitlement_after_license_precedence()
from public, anon, authenticated;

revoke execute on function public.lens_restore_web_entitlement_for_account(uuid)
from public, anon, authenticated;

revoke execute on function public.lens_claim_completed_activation_refresh(uuid)
from public, anon, authenticated;

revoke execute on function public.lens_release_completed_activation_refresh(uuid, uuid)
from public, anon, authenticated;

revoke execute on function public.lens_begin_account_deletion_with_billing(
  uuid, uuid, uuid, text, text, text, text, text
) from public, anon, authenticated;

revoke execute on function public.lens_claim_account_deletions_with_billing(integer)
from public, anon, authenticated;

revoke execute on function public.lens_mark_account_subscription_released(uuid, text)
from public, anon, authenticated;

revoke execute on function public.lens_require_subscription_release_before_provider_checkpoint()
from public, anon, authenticated;

grant execute on function public.lens_apply_web_checkout_event(
  text, text, uuid, timestamptz, timestamptz, text, text, text, text, text, text,
  text, timestamptz, timestamptz, text, text
) to service_role;

grant execute on function public.lens_reserve_web_checkout(
  uuid, uuid, text, text, timestamptz, text
) to service_role;

grant execute on function public.lens_claim_completed_activation_refresh(uuid)
to service_role;

grant execute on function public.lens_release_completed_activation_refresh(uuid, uuid)
to service_role;

grant execute on function public.lens_begin_account_deletion_with_billing(
  uuid, uuid, uuid, text, text, text, text, text
) to service_role;

grant execute on function public.lens_claim_account_deletions_with_billing(integer)
to service_role;

grant execute on function public.lens_mark_account_subscription_released(uuid, text)
to service_role;
