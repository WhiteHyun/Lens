-- Run in a disposable PostgreSQL database after applying the migrations.
-- Only the three synthetic accounts below are used. No auth.users needed.
begin;
do $$ begin
  assert not has_function_privilege('anon','public.lens_team_space(text,uuid,jsonb,bigint,bigint)','execute');
  assert not has_function_privilege('authenticated','lens_team.edit_space(text,uuid,jsonb,bigint,bigint)','execute');
end $$;
insert into public.lens_accounts (supabase_user_id) values
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002'),
 ('00000000-0000-4000-8000-000000000003');
set local role authenticated;
do $$
declare
  owner_id uuid := '00000000-0000-4000-8000-000000000001';
  editor_id uuid := '00000000-0000-4000-8000-000000000002';
  guest_id uuid := '00000000-0000-4000-8000-000000000003';
  team uuid;
  room text;
  packet jsonb;
  doc jsonb := '{"format":1,"folders":{},"schemas":{},"mapLocal":[],"breakpoints":[],"rewrite":[],"collections":[]}';
  changed jsonb;
  operation text;
  error_detail text;
begin
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  team := (public.lens_team_space('create',null,jsonb_build_object('name','Checkout','document',doc))->>'id')::uuid;
  perform set_config('lens.test_space',team::text,true);
  perform public.lens_team_space('publish',team,null,1);
  assert public.lens_team_space('publish',team,null,1)->>'latest' = '1';
  perform public.lens_team_space('grant',team,jsonb_build_object('userID',editor_id,'role','editor'));
  room := public.lens_team_space('get',team)->>'cursorRoom';
  assert room is not null;
  assert public.lens_team_space('get',team)#>>'{members,0,id}' = editor_id::text;
  assert public.lens_team_space('head',team)->'document' = 'null'::jsonb;
  perform set_config('request.jwt.claim.sub',guest_id::text,true);
  assert public.lens_team_space('list') = '[]';
  assert not exists (select from public.lens_team_changes where lens_team_changes.team = current_setting('lens.test_space')::uuid);
  begin
    perform public.lens_team_space('release',team,null,null,1);
    raise exception 'nonmember read a release';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub',editor_id::text,true);
  assert jsonb_array_length(public.lens_team_space('list')) = 1;
  assert public.lens_team_space('get',team)->'members' = 'null'::jsonb;
  assert public.lens_team_space('head',team)->>'cursorRoom' = room;
  begin
    perform public.lens_team_space('publish',team,null,1);
    raise exception 'editor published';
  exception when insufficient_privilege then null;
  end;
  changed := jsonb_set(doc,'{mapLocal}',
    '[{"id":"00000000-0000-4000-8000-000000000004","responseSource":"inlineBody","statusCode":200,
       "name":"Success","isEnabled":false,"localPath":"","responseContentType":"application/json","responseBody":"{"}]');
  changed := changed || '{
    "breakpoints":[{"id":"00000000-0000-4000-8000-000000000005","name":"Pause","isEnabled":false,
      "matchMode":"glob","interceptRequest":true,"interceptResponse":false}],
    "rewrite":[{"id":"00000000-0000-4000-8000-000000000006","name":"Mark","isEnabled":false,"matchMode":"glob",
      "actions":[{"id":"00000000-0000-4000-8000-000000000007","type":"addHeader","phase":"request",
      "headerName":"X-Test","headerValue":"ok","bodyContent":"","findPattern":"","replaceString":"",
      "statusCode":200,"useRegex":false}]}],
    "collections":[{"id":"00000000-0000-4000-8000-000000000008","name":"API","requests":[
      {"id":"00000000-0000-4000-8000-000000000009","method":"GET","url":"https://example.invalid/",
       "name":"Check","headers":[{"name":"Authorization","value":"Bearer {{token}}"}]}]}]
  }'::jsonb;
  begin
    perform public.lens_team_space('save',team,jsonb_set(changed,'{collections,0,requests,0,headers,0,value}','"raw"'),1);
    raise exception 'raw collection credential accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.lens_team_space('save',team,jsonb_set(changed,'{rewrite,0,isEnabled}','true'),1);
    raise exception 'shared switch accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.lens_team_space('save',team,jsonb_set(changed,'{mapLocal,0,responseHeaders}','[["Set-Cookie","session=fixture"]]'),1);
    raise exception 'raw credentials accepted';
  exception when invalid_parameter_value then null;
  end;
  perform public.lens_team_space('save',team,changed,1);
  assert exists (select from public.lens_team_changes where lens_team_changes.team = current_setting('lens.test_space')::uuid
                  and revision = 2 and latest = 1);
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  foreach operation in array array['save','save_text','publish'] loop
    begin
      perform public.lens_team_space(operation,team,
        case when operation = 'save_text' then jsonb_build_object('document',doc,'textRuns','{}'::jsonb)
             when operation = 'save' then doc end,1);
      raise exception 'stale % accepted', operation;
    exception when sqlstate 'PGRST' then
      get stacked diagnostics error_detail = pg_exception_detail;
      assert sqlerrm::jsonb = '{"code":"40001","message":"stale_draft"}'::jsonb;
      assert error_detail::jsonb = '{"status":409,"headers":{}}'::jsonb;
    end;
  end loop;
  assert public.lens_team_space('get',team)->'document' = changed;
  assert public.lens_team_space('head',team)->>'latest' = '1';
  begin
    perform public.lens_team_space('publish',team,null,2);
    raise exception 'malformed JSON published';
  exception when invalid_text_representation then null;
  end;
  changed := jsonb_set(changed,'{mapLocal,0,responseBody}','"{}"');
  perform public.lens_team_space('save',team,changed,2);
  assert public.lens_team_space('publish',team,null,3)->>'latest' = '2';
  assert public.lens_team_space('release',team,null,null,1) = doc;
  assert public.lens_team_space('release',team,null,null,2) = changed;
  changed := jsonb_set(changed,'{mapLocal,0,responseContentType}','"text/plain"');
  packet := jsonb_build_object('document', changed, 'textRuns',
    '{"00000000-0000-4000-8000-000000000004":{"epoch":3,"runs":[
       {"id":"00000000-0000-4000-8000-000000000004","clock":0,"length":2}],"cuts":[]}}'::jsonb);
  begin
    perform public.lens_team_space('save_text',team,jsonb_set(packet,'{textRuns}', '[]'),3);
    raise exception 'invalid sequence accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.lens_team_space('save_text',team,jsonb_set(packet,
      '{textRuns,00000000-0000-4000-8000-000000000004,runs,0,after}', '{"run":"oops","offset":0}'),3);
    raise exception 'malformed insertion accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.lens_team_space('save_text',team,jsonb_set(packet,
      '{textRuns,00000000-0000-4000-8000-000000000004,cuts}', '[{"start":{
        "run":"00000000-0000-4000-8000-000000000004","offset":0},"count":1,"text":"deleted"}]'),3);
    raise exception 'deleted text stored in history';
  exception when invalid_parameter_value then null;
  end;
  assert public.lens_team_space('save_text',team,packet,3)->'textRuns' = packet->'textRuns';
  assert public.lens_team_space('get',team)->'textRuns' = packet->'textRuns';
  assert public.lens_team_space('publish',team,null,4)->>'latest' = '3';
  assert public.lens_team_space('release',team,null,null,3) = changed;
  assert public.lens_team_space('save',team,doc,4)->'textRuns' = '{}';
  perform public.lens_team_space('grant',team,jsonb_build_object('userID',editor_id,'role','viewer'));
  assert public.lens_team_space('head',team)->>'cursorRoom' <> room;
  perform set_config('request.jwt.claim.sub',editor_id::text,true);
  assert public.lens_team_space('release',team,null,null,1) = doc;
  assert not (public.lens_team_space('get',team) ? 'cursorRoom');
  begin
    perform public.lens_team_space('save_text',team,packet,5);
    raise exception 'viewer edited plain text';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.lens_team_space('save',team,doc,3);
    raise exception 'viewer edited';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  perform public.lens_team_space('revoke',team,jsonb_build_object('userID',editor_id));
  assert public.lens_team_space('get',team)->'members' = '[]'::jsonb;
  perform set_config('request.jwt.claim.sub',editor_id::text,true);
  assert public.lens_team_space('list') = '[]';
end;
$$;
reset role;
update public.lens_accounts set lifecycle_state = 'deleted', deleted_at = now()
  where supabase_user_id = '00000000-0000-4000-8000-000000000001';
do $$ begin
  assert not exists(select from lens_team.spaces s join public.lens_accounts a on a.id = s.owner_id
     where a.supabase_user_id = '00000000-0000-4000-8000-000000000001');
end $$;
rollback;
