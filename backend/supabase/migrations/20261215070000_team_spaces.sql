-- A Team Space has a single mutable draft. Each release is a copy of the
-- exact revision reviewed by the publisher. A Mac's selection never goes here.
create schema if not exists lens_team;
revoke all on schema lens_team from public, anon, authenticated;

create table lens_team.spaces (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.lens_accounts(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 100),
  revision bigint not null default 1,
  latest bigint not null default 0,
  draft jsonb not null check (octet_length(draft::text) <= 4194304)
);

create table lens_team.members (
  space_id uuid not null references lens_team.spaces(id) on delete cascade,
  account_id uuid not null references public.lens_accounts(id) on delete cascade,
  role text not null check (role in ('editor', 'viewer')),
  primary key (space_id, account_id)
);

create table lens_team.releases (
  space_id uuid not null references lens_team.spaces(id) on delete cascade,
  version bigint not null,
  revision bigint not null,
  published_at timestamptz not null default now(),
  document jsonb not null,
  primary key (space_id, version),
  unique (space_id, revision)
);

revoke all on all tables in schema lens_team from public, anon, authenticated;

-- Called only by the RPC below. Keep drafts editable while the JSON is
-- incomplete. Only a structurally sound document can become a release.
create function lens_team.validate_document(doc jsonb, publishing boolean)
returns void language plpgsql set search_path = '' as $$
declare
  item jsonb;
  seen uuid[] := '{}';
  item_id uuid;
  request jsonb;
  step jsonb;
  field record;
begin
  if (jsonb_typeof(doc) = 'object' and doc->'format' = '1'::jsonb
      and jsonb_typeof(doc->'mapLocal') = 'array'
      and jsonb_typeof(doc->'breakpoints') = 'array'
      and jsonb_typeof(doc->'rewrite') = 'array'
      and jsonb_typeof(doc->'collections') = 'array'
      and jsonb_typeof(doc->'folders') = 'object'
      and jsonb_typeof(doc->'schemas') = 'object'
      and octet_length(doc::text) <= 4194304
      and doc - array['format','mapLocal','breakpoints','rewrite','collections','schemas','folders'] = '{}'
  ) is not true then
    raise exception 'invalid_document' using errcode = '22023';
  end if;
  for item in select value from jsonb_array_elements(
    (doc->'mapLocal') || (doc->'breakpoints') || (doc->'rewrite') || (doc->'collections')
  ) loop
    item_id := (item->>'id')::uuid;
    if item_id is null or item_id = any(seen) or jsonb_typeof(item->'name') is distinct from 'string'
       or coalesce(item->'isEnabled','false'::jsonb) <> 'false'::jsonb
       or coalesce(item->>'localPath','') <> '' then
      raise exception 'invalid_item' using errcode = '22023';
    end if;
    seen := array_append(seen, item_id);
  end loop;
  for item in select value from jsonb_array_elements(
    (doc->'mapLocal') || (doc->'breakpoints') || (doc->'rewrite')
  ) loop
    if item->'isEnabled' is distinct from 'false'::jsonb
       or coalesce(item->>'matchMode','glob') not in ('glob','regex')
       or (item ? 'matchMethod' and jsonb_typeof(item->'matchMethod') <> 'string')
       or (item ? 'matchPattern' and jsonb_typeof(item->'matchPattern') <> 'string') then
      raise exception 'invalid_rule' using errcode = '22023';
    end if;
  end loop;
  for item in select value from jsonb_array_elements(doc->'breakpoints') loop
    if jsonb_typeof(item->'interceptRequest') is distinct from 'boolean'
       or jsonb_typeof(item->'interceptResponse') is distinct from 'boolean' then
      raise exception 'invalid_breakpoint' using errcode = '22023';
    end if;
  end loop;
  for item in select value from jsonb_array_elements(doc->'rewrite') loop
    if jsonb_typeof(item->'actions') is distinct from 'array' or item->>'matchMode' is null then
      raise exception 'invalid_rewrite' using errcode = '22023';
    end if;
    for step in select value from jsonb_array_elements(item->'actions') loop
      if ((step->>'id')::uuid is not null and step->>'phase' in ('request','response')
          and step->>'type' in ('addHeader','removeHeader','modifyHeader','replaceBody','modifyBody','modifyURL','setStatusCode')
          and jsonb_typeof(step->'headerName') = 'string' and jsonb_typeof(step->'headerValue') = 'string'
          and jsonb_typeof(step->'bodyContent') = 'string' and jsonb_typeof(step->'useRegex') = 'boolean'
          and jsonb_typeof(step->'findPattern') = 'string' and jsonb_typeof(step->'replaceString') = 'string'
          and jsonb_typeof(step->'statusCode') = 'number' and (step->>'statusCode')::bigint >= 0) is not true then
        raise exception 'invalid_rewrite_action' using errcode = '22023';
      end if;
    end loop;
  end loop;
  for item in select value from jsonb_array_elements(doc->'collections') loop
    if jsonb_typeof(item->'requests') is distinct from 'array' then
      raise exception 'invalid_collection' using errcode = '22023';
    end if;
    for request in select value from jsonb_array_elements(item->'requests') loop
      item_id := (request->>'id')::uuid;
      if item_id is null or item_id = any(seen)
        or jsonb_typeof(request->'method') is distinct from 'string'
        or jsonb_typeof(request->'url') is distinct from 'string'
        or jsonb_typeof(request->'name') is distinct from 'string'
        or jsonb_typeof(request->'headers') is distinct from 'array'
        or (request ? 'body' and jsonb_typeof(request->'body') <> 'string')
        or exists (select from jsonb_array_elements(request->'headers') h
             where jsonb_typeof(h->'name') is distinct from 'string' or jsonb_typeof(h->'value') is distinct from 'string')
        or request - array['id','method','url','name','headers','body'] <> '{}' then
        raise exception 'invalid_request' using errcode = '22023';
      end if;
      seen := array_append(seen, item_id);
    end loop;
  end loop;
  -- Only a variable reference may be used in a credential header.
  for field in
    select h->>'name' as name, h->>'value' as value
      from jsonb_array_elements(doc->'collections') c,
           jsonb_array_elements(c->'requests') r, jsonb_array_elements(r->'headers') h
    union all
    select h->>0, h->>1 from jsonb_array_elements(doc->'mapLocal') m,
           jsonb_array_elements(m->'responseHeaders') h
    union all
    select a->>'headerName',a->>'headerValue' from jsonb_array_elements(doc->'rewrite') r,
           jsonb_array_elements(r->'actions') a
  loop
    if lower(btrim(field.name)) ~ '(^((proxy-)?authorization|(set-)?cookie|apikey)|-(token|secret|key|credentials?|password|signature))$'
      and field.value <> '' and field.value !~ '^(Bearer )?[{][{][a-zA-Z0-9_.-]+[}][}]$' then
      raise exception 'credential_header' using errcode = '22023';
    end if;
  end loop;
  for item in select value from jsonb_array_elements(doc->'mapLocal') loop
    if (item->>'responseSource' = 'inlineBody' and (item->>'statusCode')::int between 100 and 599
        and jsonb_typeof(item->'statusCode') = 'number' and item->>'localPath' = ''
        and (not item ? 'responseBody' or jsonb_typeof(item->'responseBody') = 'string')
        and (not item ? 'responseContentType' or jsonb_typeof(item->'responseContentType') = 'string')
        and item->'isEnabled' = 'false'::jsonb) is not true then
      raise exception 'invalid_mock' using errcode = '22023';
    end if;
    if publishing and lower(item->>'responseContentType') like '%json%'
       and coalesce(item->>'responseBody','') <> '' then
      perform (item->>'responseBody')::json;
    end if;
  end loop;
end;
$$;

-- PostgREST authenticates the JWT. User IDs supplied by a client never
-- determine the caller. Re-check the lifecycle and role on every request.
create function public.lens_team_space(
  action text, team uuid default null, payload jsonb default '{}',
  expected_revision bigint default null, release_number bigint default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid;
  target uuid;
  current_space lens_team.spaces%rowtype;
  membership text;
  snapshot jsonb;
begin
  select id into actor from public.lens_accounts
    where supabase_user_id = auth.uid() and lifecycle_state = 'active' for share;
  if actor is null then
    raise exception 'active_account_required' using errcode = '42501';
  end if;

  if action = 'list' then
    return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name,
        'revision', s.revision, 'latest', s.latest, 'role',
        case when s.owner_id = actor then 'owner' else m.role end) order by s.name, s.id)
      from lens_team.spaces s
      left join lens_team.members m on m.space_id = s.id and m.account_id = actor
      where s.owner_id = actor or m.account_id is not null), '[]');
  elsif action = 'create' then
    perform lens_team.validate_document(payload->'document', false);
    insert into lens_team.spaces(owner_id, name, draft)
      values (actor, btrim(payload->>'name'), payload->'document') returning * into current_space;
  else
    -- Serialize edits, publishes and role changes for just this team.
    select s.* into current_space from lens_team.spaces s
      where s.id = team and (s.owner_id = actor or exists (
        select from lens_team.members where space_id = team and account_id = actor
      )) for update;
  end if;

  if current_space.owner_id = actor then
    membership := 'owner';
  else
    select role into membership from lens_team.members where space_id = team and account_id = actor;
  end if;
  if membership is null then
    raise exception 'no_access' using errcode = '42501';
  end if;

  if action = 'release' then
    select document into strict snapshot from lens_team.releases
      where space_id = team and version = release_number;
    return snapshot;
  elsif action in ('grant', 'revoke') then
    if membership <> 'owner' then
      raise exception 'owner_required' using errcode = '42501';
    end if;
    select id into target from public.lens_accounts where id <> actor
      and supabase_user_id = (payload->>'userID')::uuid and lifecycle_state = 'active' for share;
    if target is null then
      raise exception 'invalid_member' using errcode = '22023';
    end if;
    if action = 'grant' then
      insert into lens_team.members(space_id, account_id, role) values (team,target,payload->>'role')
        on conflict (space_id, account_id) do update set role = excluded.role;
    else
      delete from lens_team.members where space_id = team and account_id = target;
    end if;
  elsif action in ('save', 'publish') then
    if membership = 'viewer' or (action = 'publish' and membership <> 'owner') then
      raise exception 'insufficient_role' using errcode = '42501';
    end if;
    if expected_revision is distinct from current_space.revision then
      raise exception 'stale_draft' using errcode = '40001';
    end if;
    if action = 'save' then
      perform lens_team.validate_document(payload, false);
      if payload is distinct from current_space.draft then
        update lens_team.spaces set draft = payload, revision = revision + 1
          where id = team returning * into current_space;
      end if;
    else
      perform lens_team.validate_document(current_space.draft, true);
      -- A retry after a lost response returns the same release.
      if not exists (select from lens_team.releases where space_id = team and revision = expected_revision) then
        update lens_team.spaces set latest = latest + 1 where id = team returning * into current_space;
        insert into lens_team.releases(space_id,version,revision,document)
          values(team,current_space.latest,current_space.revision,current_space.draft);
      end if;
    end if;
  elsif action is null or action not in ('get','create','head') then
    raise exception 'invalid_action' using errcode = '22023';
  end if;
  return jsonb_build_object('id', current_space.id, 'name', current_space.name,
    'role', membership, 'revision', current_space.revision, 'latest', current_space.latest,
    'members', case when membership = 'owner' and action <> 'head' then coalesce((
      select jsonb_agg(jsonb_build_object('id', a.supabase_user_id, 'role', m.role) order by a.supabase_user_id)
        from lens_team.members m join public.lens_accounts a on a.id = m.account_id
        where m.space_id = current_space.id and a.lifecycle_state = 'active'
    ), '[]'::jsonb) end,
    'document', case when action <> 'head' then current_space.draft end);
end;
$$;

revoke all on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) from public, anon, authenticated;
grant execute on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) to authenticated;

-- The account lifecycle retains a tombstone instead of deleting the row.
create function lens_team.cleanup_account() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from lens_team.members where account_id = new.id;
  delete from lens_team.spaces where owner_id = new.id;
  return new;
end;
$$;
create trigger lens_team_cleanup after update of lifecycle_state on public.lens_accounts
  for each row when (new.lifecycle_state = 'deleted' and old.lifecycle_state <> 'deleted')
  execute function lens_team.cleanup_account();

-- Only revision hints go to Realtime. Clients always reauthorize through
-- the RPC to read content, including after dropped or reordered messages.
create table public.lens_team_changes (
  team uuid primary key references lens_team.spaces(id) on delete cascade,
  revision bigint not null,
  latest bigint not null
);
alter table public.lens_team_changes enable row level security;
revoke all on public.lens_team_changes from public, anon, authenticated;
grant select on public.lens_team_changes to authenticated;
create function lens_team.can_read(team uuid) returns boolean
  language sql stable security definer set search_path = '' as $$
  select exists (
    select from lens_team.spaces s join public.lens_accounts a
      on a.supabase_user_id = auth.uid() and a.lifecycle_state = 'active'
    where s.id = team and (s.owner_id = a.id or exists (
      select from lens_team.members m where m.space_id = s.id and m.account_id = a.id
    ))
  );
$$;
create policy read_team_hints on public.lens_team_changes for select to authenticated
  using (lens_team.can_read(team));
create function lens_team.notify() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.lens_team_changes(team,revision,latest) values(new.id,new.revision,new.latest)
    on conflict (team) do update set revision = excluded.revision, latest = excluded.latest;
  return new;
end;
$$;
create trigger team_version_changed after insert or update on lens_team.spaces
  for each row execute function lens_team.notify();
do $$ begin
  if exists (select from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.lens_team_changes;
  end if;
end $$;
