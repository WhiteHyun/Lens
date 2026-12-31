-- Editing metadata is never copied to a release. Changing access rotates the
-- private topic so subsequent subscriptions cannot reuse a previous session.
create table lens_team.editing (
  space_id uuid primary key references lens_team.spaces(id) on delete cascade,
  room uuid not null unique default gen_random_uuid(),
  text_runs jsonb not null default '{}' check (
    jsonb_typeof(text_runs) = 'object' and octet_length(text_runs::text) <= 524288
  )
);
revoke all on lens_team.editing from public, anon, authenticated;
insert into lens_team.editing(space_id) select id from lens_team.spaces;

create function lens_team.rotate_room() returns trigger language plpgsql security definer set search_path = '' as $$
declare
  changed uuid := case when tg_op = 'DELETE' then old.space_id else new.space_id end;
begin
  update lens_team.editing set room = gen_random_uuid() where space_id = changed;
  update public.lens_team_changes set revision = revision where team = changed;
  return null;
end;
$$;
create trigger rotate_room after insert or update or delete on lens_team.members
  for each row execute function lens_team.rotate_room();

create function lens_team.can_edit_topic(topic text) returns boolean
  language sql stable security definer set search_path = '' as $$
  select exists (
    select from lens_team.editing e
      join lens_team.spaces s on s.id = e.space_id
      join public.lens_accounts a on a.supabase_user_id = auth.uid() and a.lifecycle_state = 'active'
    where 'lens-edit-' || e.room::text = topic and
      (s.owner_id = a.id or exists (
        select from lens_team.members m
        where m.space_id = s.id and m.account_id = a.id and m.role = 'editor'
      ))
  );
$$;

-- Plain PostgreSQL test databases may not have the Realtime extension.
do $$ begin
  if to_regclass('realtime.messages') is not null then
    create policy lens_cursor_read on realtime.messages for select to authenticated using (
      extension = 'broadcast' and (select lens_team.can_edit_topic(realtime.topic()))
    );
    create policy lens_cursor_send on realtime.messages for insert to authenticated with check (
      extension = 'broadcast' and (select lens_team.can_edit_topic(realtime.topic()))
    );
  end if;
end $$;

-- Reject arbitrary strings and extra fields, including in nested positions.
-- Clients additionally check graph reachability and visible scalar counts.
create function lens_team.valid_point(p jsonb) returns boolean
  language sql immutable set search_path = '' as $$
  select p - array['run','offset'] = '{}'
    and p->>'run' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and (p->'offset')::text ~ '^[0-9]{1,5}$';
$$;

-- Keep a single authorization, revision lock and publish implementation.
alter function public.lens_team_space(text,uuid,jsonb,bigint,bigint) set schema lens_team;
revoke all on function lens_team.lens_team_space(text,uuid,jsonb,bigint,bigint) from public, anon, authenticated;

create function public.lens_team_space(
  action text, team uuid default null, payload jsonb default '{}',
  expected_revision bigint default null, release_number bigint default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  result jsonb;
  current_team uuid;
  editing lens_team.editing%rowtype;
  layouts jsonb;
  entry record;
begin
  result := lens_team.lens_team_space(
    case when action = 'save_text' then 'save' else action end, team,
    case when action = 'save_text' then payload->'document' else payload end,
    expected_revision, release_number
  );
  if action in ('list','release') then return result; end if;
  current_team := (result->>'id')::uuid;
  if action = 'create' then
    insert into lens_team.editing(space_id) values(current_team);
  elsif action in ('save','save_text') and (result->>'revision')::bigint <> expected_revision then
    layouts := case when action = 'save' then '{}'::jsonb else payload->'textRuns' end;
    if jsonb_typeof(layouts) is distinct from 'object' or octet_length(layouts::text) > 524288 then
      raise exception 'invalid_layouts' using errcode = '22023';
    end if;
    for entry in select * from jsonb_each(layouts) loop
      if not exists (select from jsonb_array_elements(result->'document'->'mapLocal') r
                     where r->>'id' = entry.key and lower(split_part(r->>'responseContentType',';',1)) = 'text/plain')
          or ((entry.value->'epoch')::text ~ '^[1-9][0-9]{0,17}$' and
              jsonb_array_length(entry.value->'runs') <= 512 and
              jsonb_array_length(entry.value->'cuts') <= 1024 and
              entry.value - array['epoch','runs','cuts'] = '{}') is not true then
        raise exception 'invalid_text_layout' using errcode = '22023';
      end if;
      if exists (select from jsonb_array_elements(entry.value->'runs') r where (
            r - array['id','clock','length','after'] = '{}'
            and r->>'id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
            and (r->'clock')::text ~ '^[0-9]{1,7}$'
            and (r->'length')::text ~ '^[1-9][0-9]{0,4}$'
            and (not (r ? 'after') or lens_team.valid_point(r->'after'))
          ) is not true)
        or exists (select from jsonb_array_elements(entry.value->'cuts') c where (
            c - array['start','count'] = '{}'
            and (c->'count')::text ~ '^[1-9][0-9]{0,4}$'
            and lens_team.valid_point(c->'start')
          ) is not true) then
        raise exception 'invalid_text_run' using errcode = '22023';
      end if;
    end loop;
    update lens_team.editing set text_runs = layouts where space_id = current_team;
  end if;
  if result->>'role' = 'viewer' then return result; end if;
  select * into strict editing from lens_team.editing where space_id = current_team;
  result := result || jsonb_build_object('cursorRoom', editing.room);
  if action <> 'head' then result := result || jsonb_build_object('textRuns', editing.text_runs); end if;
  return result;
end;
$$;
revoke all on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) from public, anon, authenticated;
grant execute on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) to authenticated;
