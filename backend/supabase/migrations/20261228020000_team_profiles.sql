-- What a person calls themselves in Team Spaces. A person writes only their
-- own, and only the people of a shared team read it. It is never filled in
-- from the sign-in provider: a real name is shared when its owner types it.
create table lens_team.profiles (
  account_id uuid primary key references public.lens_accounts(id) on delete cascade,
  -- No control character, line break or character that turns the text around
  -- it: another person reads this. Written out, since [:cntrl:] depends on the
  -- database's locale and can take in the joiner inside an emoji (U+200D).
  name text not null check (name = btrim(name) and char_length(name) between 1 and 40
    and name !~ '[\u0001-\u001F\u007F-\u009F\u2028-\u202E\u2066-\u2069]'),
  emoji text check (char_length(emoji) between 1 and 16
    and emoji !~ '[\u0001-\u001F\u007F-\u009F\u2028-\u202E\u2066-\u2069[:space:][:alnum:]]')
);
revoke all on lens_team.profiles from public, anon, authenticated;

create function lens_team.profile(action text, payload jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  actor uuid;
  mine lens_team.profiles%rowtype;
begin
  select id into actor from public.lens_accounts
    where supabase_user_id = auth.uid() and lifecycle_state = 'active' for share;
  if actor is null then raise exception 'active_account_required' using errcode = '42501'; end if;
  if action = 'profile_save' then
    if btrim(coalesce(payload->>'name','')) = '' then
      delete from lens_team.profiles where account_id = actor;
    else
      begin
        insert into lens_team.profiles values (actor, btrim(payload->>'name'), nullif(payload->>'emoji',''))
          on conflict (account_id) do update set name = excluded.name, emoji = excluded.emoji;
      exception when check_violation then
        raise exception 'invalid_profile' using errcode = '22023';
      end;
    end if;
  end if;
  select * into mine from lens_team.profiles where account_id = actor;
  return jsonb_build_object('name', mine.name, 'emoji', mine.emoji);
end;
$$;
revoke all on function lens_team.profile(text,jsonb) from public, anon, authenticated;

-- Everyone in the team, the owner first. `members` stays as it is, for the
-- owner's access changes and for versions of Lens that don't know this list.
create function lens_team.people(team uuid) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.supabase_user_id, 'role', person.role, 'name', p.name, 'emoji', p.emoji
    ) order by person.role = 'owner' desc, lower(p.name) nulls last, a.supabase_user_id), '[]')
  from (
    select owner_id as account_id, 'owner' as role from lens_team.spaces where id = team
    union all
    select account_id, role from lens_team.members where space_id = team
  ) person
  join public.lens_accounts a on a.id = person.account_id and a.lifecycle_state = 'active'
  left join lens_team.profiles p on p.account_id = a.id;
$$;
revoke all on function lens_team.people(uuid) from public, anon, authenticated;

create or replace function public.lens_team_space(
  action text, team uuid default null, payload jsonb default '{}',
  expected_revision bigint default null, release_number bigint default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  result jsonb;
begin
  if action in ('profile','profile_save') then
    return lens_team.profile(action,payload);
  end if;
  if action in ('invite_create','invite_revoke','invite_preview','invite_accept',
                'transfer','leave','delete','history','past_draft') then
    result := lens_team.manage(action,team,payload,expected_revision,release_number);
    if action = 'invite_preview' then
      -- Who invites, so that a link from a stranger is easier to tell.
      result := result || jsonb_build_object('owner', (
        select p.name from lens_team.spaces s join lens_team.profiles p on p.account_id = s.owner_id
          where s.id = (result->>'id')::uuid
      ));
    end if;
    return result;
  end if;
  result := lens_team.edit_space(action,team,payload,expected_revision,release_number);
  -- Its caller belongs to the team: edit_space has just checked that.
  if action not in ('list','release','head') then
    result := result || jsonb_build_object('people', lens_team.people((result->>'id')::uuid));
  end if;
  return result;
exception when serialization_failure then
  if sqlerrm <> 'stale_draft' then raise; end if;
  raise sqlstate 'PGRST' using
    message = '{"code":"40001","message":"stale_draft"}',
    detail = '{"status":409,"headers":{}}';
end;
$$;
revoke all on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) from public, anon, authenticated;
grant execute on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) to authenticated;

-- A deleted account keeps its row as a tombstone, so its name goes by hand.
create or replace function lens_team.cleanup_account() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from lens_team.members where account_id = new.id;
  delete from lens_team.spaces where owner_id = new.id;
  delete from lens_team.profiles where account_id = new.id;
  return new;
end;
$$;
