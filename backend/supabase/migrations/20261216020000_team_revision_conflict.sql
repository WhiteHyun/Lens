-- Keep the existing authorization, row lock and text layout checks together.
alter function public.lens_team_space(text,uuid,jsonb,bigint,bigint) rename to edit_space;
alter function public.edit_space(text,uuid,jsonb,bigint,bigint) set schema lens_team;
revoke all on function lens_team.edit_space(text,uuid,jsonb,bigint,bigint) from public, anon, authenticated;

create function public.lens_team_space(
  action text, team uuid default null, payload jsonb default '{}',
  expected_revision bigint default null, release_number bigint default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  return lens_team.edit_space(action, team, payload, expected_revision, release_number);
exception when serialization_failure then
  -- PostgREST normally maps SQLSTATE 40001 to HTTP 500. A stale revision
  -- needs a fresh read and merge. Preserve the code recognized by Lens.
  if sqlerrm <> 'stale_draft' then raise; end if;
  raise sqlstate 'PGRST' using
    message = '{"code":"40001","message":"stale_draft"}',
    detail = '{"status":409,"headers":{}}';
end;
$$;
revoke all on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) from public, anon, authenticated;
grant execute on function public.lens_team_space(text,uuid,jsonb,bigint,bigint) to authenticated;
