-- Each team has at most one outstanding, single-use invitation. The bearer
-- secret is returned once. Store only its digest, outside the exposed schema.
create table lens_team.invitations (
  space_id uuid primary key references lens_team.spaces on delete cascade,
  digest bytea not null unique,
  role text not null check (role in ('viewer','editor')),
  expires_at timestamptz not null
);
revoke all on lens_team.invitations from public, anon, authenticated;

-- Keep the last five replaced drafts. Snapshot authorship belongs to the
-- original revision, not the user whose next save displaced it.
alter table lens_team.spaces add column edited_by uuid, add column edited_at timestamptz;
create table lens_team.drafts (
  space_id uuid not null references lens_team.spaces on delete cascade,
  revision bigint not null,
  author uuid,
  saved_at timestamptz,
  document jsonb not null,
  primary key (space_id,revision)
);
revoke all on lens_team.drafts from public, anon, authenticated;

create function lens_team.record_draft() returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    if old.revision = new.revision then return new; end if;
    insert into lens_team.drafts values (old.id,old.revision,old.edited_by,old.edited_at,old.draft);
    delete from lens_team.drafts where space_id = old.id and revision < new.revision - 5;
  end if;
  new.edited_by := auth.uid();
  new.edited_at := clock_timestamp();
  return new;
end;
$$;
revoke all on function lens_team.record_draft() from public, anon, authenticated;
create trigger team_draft_history before insert or update of revision on lens_team.spaces
  for each row execute function lens_team.record_draft();

create function lens_team.manage(
  action text, team uuid, payload jsonb, expected_revision bigint, release_number bigint
) returns jsonb language plpgsql set search_path = '' as $$
declare
  actor uuid;
  target uuid;
  owner uuid;
  current_revision bigint;
  team_name text;
  invitation lens_team.invitations%rowtype;
  secret text;
  fingerprint bytea;
  requested_role text := payload->>'role';
  result jsonb;
begin
  select id into actor from public.lens_accounts
    where supabase_user_id = auth.uid() and lifecycle_state = 'active' for share;
  if actor is null then raise exception 'active_account_required' using errcode = '42501'; end if;

  if action in ('invite_preview','invite_accept') then
    secret := payload->>'token';
    if secret is null or secret !~ '^[0-9a-f]{64}$' then
      raise exception 'invalid_invite' using errcode = '22023';
    end if;
    fingerprint := sha256(convert_to(secret,'UTF8'));
    -- Discover the team, then always lock the space before its invitation.
    -- Recheck the digest and wall clock after waiting for a concurrent user.
    select space_id into team from lens_team.invitations where digest = fingerprint;
    select name,owner_id into team_name,owner from lens_team.spaces where id = team for update;
    select * into invitation from lens_team.invitations
      where space_id = team and digest = fingerprint for update;
    if not found or invitation.expires_at <= clock_timestamp() then
      raise exception 'invalid_invite' using errcode = '22023';
    end if;
    if actor = owner or exists (select from lens_team.members where space_id = team and account_id = actor) then
      raise exception 'already_member' using errcode = '22023';
    end if;
    if action = 'invite_preview' then
      return jsonb_build_object('id',team,'name',team_name,'role',invitation.role,'expires',extract(epoch from invitation.expires_at));
    end if;
    insert into lens_team.members values (team,actor,invitation.role);
    delete from lens_team.invitations where space_id = team;
    return jsonb_build_object('id',team);
  end if;

  select owner_id,revision,name into owner,current_revision,team_name from lens_team.spaces
    where id = team for update;
  if owner is null then raise exception 'no_access' using errcode = '42501'; end if;
  if action = 'leave' then
    delete from lens_team.members where space_id = team and account_id = actor;
    if not found then raise exception 'member_required' using errcode = '42501'; end if;
    return jsonb_build_object('id',team);
  end if;

  if action in ('history','past_draft') then
    if actor <> owner and not exists (
      select from lens_team.members where space_id = team and account_id = actor and role = 'editor'
    ) then raise exception 'editor_required' using errcode = '42501'; end if;
    if action = 'history' then
      return (select coalesce(jsonb_agg(jsonb_build_object(
        'revision',revision,'author',author,'saved',extract(epoch from saved_at)
      ) order by revision desc),'[]') from lens_team.drafts where space_id = team);
    end if;
    select document into result from lens_team.drafts where space_id = team and revision = release_number;
    if not found then raise exception 'draft_expired' using errcode = '22023'; end if;
    return result;
  end if;

  if actor <> owner then raise exception 'owner_required' using errcode = '42501'; end if;
  if action = 'invite_create' then
    if requested_role is null or requested_role not in ('viewer','editor') then
      raise exception 'invalid_role' using errcode = '22023';
    end if;
    secret := replace(gen_random_uuid()::text || gen_random_uuid()::text,'-','');
    insert into lens_team.invitations values
      (team,sha256(convert_to(secret,'UTF8')),requested_role,clock_timestamp()+interval '24 hours')
      on conflict (space_id) do update set digest=excluded.digest,role=excluded.role,expires_at=excluded.expires_at;
    return jsonb_build_object('token',secret);
  elsif action = 'invite_revoke' then
    delete from lens_team.invitations where space_id = team;
  elsif action = 'transfer' then
    select a.id into target from public.lens_accounts a join lens_team.members m on m.account_id=a.id
      where m.space_id=team and a.supabase_user_id=(payload->>'userID')::uuid and a.lifecycle_state='active'
      for share of a;
    if target is null then raise exception 'invalid_member' using errcode = '22023'; end if;
    delete from lens_team.invitations where space_id=team;
    delete from lens_team.members where space_id=team and account_id=target;
    update lens_team.spaces set owner_id=target where id=team;
    insert into lens_team.members values (team,actor,'editor');
  elsif action = 'delete' then
    if current_revision is distinct from expected_revision then
      raise exception 'stale_draft' using errcode = '40001';
    end if;
    if payload->>'name' is distinct from team_name then
      raise exception 'confirmation_required' using errcode = '22023';
    end if;
    delete from lens_team.spaces where id=team;
  else
    raise exception 'invalid_action' using errcode = '22023';
  end if;
  return jsonb_build_object('id',team);
end;
$$;
revoke all on function lens_team.manage(text,uuid,jsonb,bigint,bigint) from public, anon, authenticated;

create or replace function public.lens_team_space(
  action text, team uuid default null, payload jsonb default '{}',
  expected_revision bigint default null, release_number bigint default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if action in ('invite_create','invite_revoke','invite_preview','invite_accept',
                'transfer','leave','delete','history','past_draft') then
    return lens_team.manage(action,team,payload,expected_revision,release_number);
  end if;
  return lens_team.edit_space(action,team,payload,expected_revision,release_number);
exception when serialization_failure then
  if sqlerrm <> 'stale_draft' then raise; end if;
  raise sqlstate 'PGRST' using
    message = '{"code":"40001","message":"stale_draft"}',
    detail = '{"status":409,"headers":{}}';
end;
$$;
revoke all on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) from public, anon, authenticated;
grant execute on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) to authenticated;
