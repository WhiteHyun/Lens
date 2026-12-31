-- Synthetic accounts only. Names in a team, through the public RPC.
begin;
do $$
declare
  owner_user uuid := gen_random_uuid();
  member_user uuid := gen_random_uuid();
  outsider uuid := gen_random_uuid();
  space uuid;
  snapshot jsonb := '{"format":1,"folders":{},"schemas":{},"mapLocal":[],"breakpoints":[],"rewrite":[],"collections":[]}';
  link jsonb;
  result jsonb;
  bad text;
begin
  assert not has_table_privilege('authenticated','lens_team.profiles','select');
  assert not has_function_privilege('authenticated','lens_team.profile(text,jsonb)','execute');
  assert not has_function_privilege('authenticated','lens_team.people(uuid)','execute');
  insert into public.lens_accounts(supabase_user_id) values (owner_user),(member_user),(outsider);
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',owner_user::text,true);
  -- Nobody has a name until they type one.
  assert public.lens_team_space('profile') = '{"name":null,"emoji":null}';
  result := public.lens_team_space('create',null,jsonb_build_object('name','QA','document',snapshot));
  space := (result->>'id')::uuid;
  assert result->'people' = jsonb_build_array(jsonb_build_object('id',owner_user,'role','owner','name',null,'emoji',null));
  assert public.lens_team_space('profile_save',null,'{"name":"  Mina  ","emoji":"🦊"}') = '{"name":"Mina","emoji":"🦊"}';
  -- The joiner inside an emoji isn't a control character.
  assert public.lens_team_space('profile_save',null,jsonb_build_object('name',E'Kim \U0001F468\u200D\U0001F469\u200D\U0001F467','emoji',E'\U0001F468\u200D\U0001F4BB'))
    = jsonb_build_object('name',E'Kim \U0001F468\u200D\U0001F469\u200D\U0001F467','emoji',E'\U0001F468\u200D\U0001F4BB');
  assert public.lens_team_space('profile_save',null,'{"name":"Mina","emoji":"🦊"}') = '{"name":"Mina","emoji":"🦊"}';
  foreach bad in array array[repeat('a',41), E'a\nb', E'a\u0085b', E'a\u2028b', E'a\u202Eb'] loop
    begin
      perform public.lens_team_space('profile_save',null,jsonb_build_object('name',bad));
      raise exception 'accepted a name';
    exception when invalid_parameter_value then null; end;
  end loop;
  foreach bad in array array['ab', ' ', repeat('🦊',17)] loop
    begin
      perform public.lens_team_space('profile_save',null,jsonb_build_object('name','Mina','emoji',bad));
      raise exception 'accepted an emoji: %',bad;
    exception when invalid_parameter_value then null; end;
  end loop;
  assert public.lens_team_space('profile') = '{"name":"Mina","emoji":"🦊"}';
  link := public.lens_team_space('invite_create',space,'{"role":"viewer"}');

  -- The invitation says who invites; joining shows everyone to a viewer too.
  perform set_config('request.jwt.claim.sub',member_user::text,true);
  assert public.lens_team_space('invite_preview',null,link)->>'owner' = 'Mina';
  perform public.lens_team_space('invite_accept',null,link);
  perform public.lens_team_space('profile_save',null,'{"name":"Jun"}');
  result := public.lens_team_space('get',space);
  assert result->'members' = 'null' and jsonb_array_length(result->'people') = 2;
  assert result#>>'{people,0,name}' = 'Mina' and result#>>'{people,0,role}' = 'owner';
  assert result#>>'{people,1,name}' = 'Jun' and result#>>'{people,1,role}' = 'viewer'
    and result#>>'{people,1,id}' = member_user::text;
  assert not (public.lens_team_space('head',space) ? 'people');

  -- Someone outside the team reads neither the team nor its names.
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  begin
    perform public.lens_team_space('get',space);
    raise exception 'outsider';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
  begin
    perform public.lens_team_space('profile_save',null,'{"name":"Ghost"}');
    raise exception 'no account';
  exception when insufficient_privilege then null; end;

  -- An empty name takes it away, and so does deleting the account.
  perform set_config('request.jwt.claim.sub',member_user::text,true);
  assert public.lens_team_space('profile_save',null,'{"name":" "}')->'name' = 'null';
  perform public.lens_team_space('profile_save',null,'{"name":"Jun"}');
  reset role;
  update public.lens_accounts set lifecycle_state = 'deleting' where supabase_user_id = member_user;
  update public.lens_accounts set lifecycle_state = 'deleted' where supabase_user_id = member_user;
  assert not exists (select from lens_team.profiles p join public.lens_accounts a on a.id = p.account_id
    where a.supabase_user_id = member_user);
end;
$$;
rollback;
