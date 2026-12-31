-- Synthetic accounts only. Exercise the public RPC under the authenticated role.
begin;
do $$
declare
  first_user uuid := gen_random_uuid();
  second_user uuid := gen_random_uuid();
  third_user uuid := gen_random_uuid();
  space uuid;
  snapshot jsonb := '{"format":1,"folders":{},"schemas":{},"mapLocal":[],"breakpoints":[],"rewrite":[],"collections":[]}';
  link jsonb;
  old_link jsonb;
  result jsonb;
  operation text;
begin
  assert not has_function_privilege('anon','public.lens_team_space(text,uuid,jsonb,bigint,bigint)','execute');
  assert not has_function_privilege('authenticated','lens_team.manage(text,uuid,jsonb,bigint,bigint)','execute');
  assert not has_table_privilege('authenticated','lens_team.invitations','select');
  assert not has_table_privilege('authenticated','lens_team.drafts','select');
  insert into public.lens_accounts(supabase_user_id) values (first_user),(second_user),(third_user);
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',first_user::text,true);
  space := (public.lens_team_space('create',null,jsonb_build_object('name','QA','document',snapshot))->>'id')::uuid;
  begin
    perform public.lens_team_space('invite_create',space,'{"role":"owner"}');
    raise exception 'owner invitation';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.lens_team_space('leave',space);
    raise exception 'owner left';
  exception when insufficient_privilege then null; end;
  link := public.lens_team_space('invite_create',space,'{"role":"editor"}');
  assert link->>'token' ~ '^[0-9a-f]{64}$';
  reset role;
  assert exists (select from lens_team.invitations where space_id=space and octet_length(digest)=32
    and expires_at between now()+interval '23 hours' and now()+interval '25 hours');
  update lens_team.invitations set expires_at=now() where space_id=space;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',second_user::text,true);
  begin
    perform public.lens_team_space('invite_accept',null,link);
    raise exception 'expired invitation';
  exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.sub',first_user::text,true);
  old_link := public.lens_team_space('invite_create',space,'{"role":"editor"}');
  link := public.lens_team_space('invite_create',space,'{"role":"viewer"}');
  perform set_config('request.jwt.claim.sub',second_user::text,true);
  begin
    perform public.lens_team_space('invite_accept',null,old_link);
    raise exception 'replaced invitation';
  exception when invalid_parameter_value then null; end;
  result := public.lens_team_space('invite_preview',null,link);
  assert result->>'name'='QA' and result->>'role'='viewer' and not (result ? 'document');
  assert public.lens_team_space('list')='[]';
  perform public.lens_team_space('invite_accept',null,link || '{"role":"editor"}');
  assert public.lens_team_space('get',space)->>'role'='viewer';
  foreach operation in array array['invite_create','invite_revoke','transfer','delete','history','past_draft'] loop
    begin
      perform public.lens_team_space(operation,space,'{"name":"QA","role":"editor"}',1,1);
      raise exception 'viewer permission %',operation;
    exception when insufficient_privilege then null; end;
  end loop;
  perform set_config('request.jwt.claim.sub',third_user::text,true);
  begin
    perform public.lens_team_space('invite_accept',null,link);
    raise exception 'invitation reused';
  exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.sub',first_user::text,true);
  link := public.lens_team_space('invite_create',space,'{"role":"editor"}');
  perform public.lens_team_space('invite_revoke',space);
  begin
    perform public.lens_team_space('invite_preview',null,link);
    raise exception 'revoked invitation';
  exception when invalid_parameter_value then null; end;
  link := public.lens_team_space('invite_create',space,'{"role":"editor"}');
  perform set_config('request.jwt.claim.sub',second_user::text,true);
  begin
    perform public.lens_team_space('invite_accept',null,link);
    raise exception 'existing member changed role';
  exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.sub',third_user::text,true);
  perform public.lens_team_space('invite_accept',null,link);
  for i in 1..7 loop
    perform public.lens_team_space('save',space,jsonb_set(snapshot,'{collections}',
      jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'name',i::text,'requests','[]'::jsonb))),i);
  end loop;
  result := public.lens_team_space('history',space);
  assert jsonb_array_length(result)=5 and result#>>'{0,revision}'='7' and result#>>'{4,revision}'='3';
  assert result#>>'{0,author}'=third_user::text;
  assert public.lens_team_space('past_draft',space,null,null,7)#>>'{collections,0,name}'='6';
  perform public.lens_team_space('leave',space);
  assert public.lens_team_space('list')='[]';
  perform set_config('request.jwt.claim.sub',first_user::text,true);
  link := public.lens_team_space('invite_create',space,'{"role":"viewer"}');
  perform public.lens_team_space('transfer',space,jsonb_build_object('userID',second_user));
  assert public.lens_team_space('get',space)->>'role'='editor';
  perform set_config('request.jwt.claim.sub',second_user::text,true);
  assert public.lens_team_space('get',space)->>'role'='owner';
  begin
    perform public.lens_team_space('invite_preview',null,link);
    raise exception 'link survived transfer';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.lens_team_space('delete',space,'{"name":"wrong"}',8);
    raise exception 'missing confirmation';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.lens_team_space('delete',space,'{"name":"QA"}',1);
    raise exception 'stale delete';
  exception when sqlstate 'PGRST' then null; end;
  perform public.lens_team_space('delete',space,'{"name":"QA"}',8);
  reset role;
  assert not exists(select from lens_team.spaces where id=space);
  assert not exists(select from lens_team.drafts where space_id=space);
end;
$$;
rollback;
