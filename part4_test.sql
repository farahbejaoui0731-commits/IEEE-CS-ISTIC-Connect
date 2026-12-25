-- Part 4 test: everything it adds is undone at the end
drop table if exists test_results;
create temp table test_results (no int, check_name text, result text);

do $$
declare
  ali uuid; sara uuid; boss uuid; ev uuid;
  ali_app text; sara_app text;
  names text[] := '{}';
  passed boolean[] := '{}';
  n bigint;
  t record;
begin
  select id, app_id into ali, ali_app from public.users where email = 'ali@example.com';
  select id, app_id into sara, sara_app from public.users where email = 'sara@example.com';
  select id into boss from public.users where email = 'admin@example.com';
  if ali is null or sara is null or boss is null then
    raise exception 'Create ali@, sara@ and admin@example.com first';
  end if;

  begin
    insert into public.admins values (boss) on conflict do nothing;
    insert into public.events (title, event_date, event_type)
      values ('Storage test', now(), 'workshop') returning id into ev;
    insert into public.registrations (user_id, event_id) values (ali, ev);

    set local role authenticated;

    -- who, check name, bucket, file name, should it be allowed?
    for t in select * from (values
      (ali,  'Ali uploads his proof 1',        'proofs', ali || '/' || ev || '/1', true),
      (ali,  'Ali cannot upload a proof 3',    'proofs', ali || '/' || ev || '/3', false),
      (ali,  'Ali cannot upload as Sara',      'proofs', sara || '/' || ev || '/1', false),
      (sara, 'Sara not registered: no upload', 'proofs', sara || '/' || ev || '/1', false),
      (ali,  'Ali adds his own picture',       'avatars', ali_app || '/avatar', true),
      (ali,  'Ali cannot add Sara''s picture', 'avatars', sara_app || '/avatar', false),
      (ali,  'Ali cannot add a poster',        'event-posters', 'test-ali', false),
      (boss, 'Admin adds a poster',            'event-posters', 'test-boss', true)
    ) as x(who, label, bucket, path, allowed)
    loop
      perform set_config('request.jwt.claims', json_build_object('sub', t.who)::text, true);
      begin
        insert into storage.objects (bucket_id, name) values (t.bucket, t.path);
        passed := passed || t.allowed;
      exception when insufficient_privilege then
        passed := passed || (not t.allowed);
      end;
      names := names || t.label::text;
    end loop;

    perform set_config('request.jwt.claims', json_build_object('sub', sara)::text, true);
    select count(*) into n from storage.objects
      where bucket_id = 'proofs' and name like ali || '/%';
    names := names || 'Sara cannot see Ali''s proof'::text; passed := passed || (n = 0);
    select count(*) into n from storage.objects
      where bucket_id = 'avatars' and name = ali_app || '/avatar';
    names := names || 'Sara can see Ali''s picture'::text; passed := passed || (n = 1);

    perform set_config('request.jwt.claims', json_build_object('sub', boss)::text, true);
    select count(*) into n from storage.objects
      where bucket_id = 'proofs' and name like ali || '/%';
    names := names || 'Admin sees Ali''s proof'::text; passed := passed || (n = 1);

    raise exception 'undo';
  exception when others then
    if sqlerrm <> 'undo' then raise; end if;
  end;

  for i in 1 .. array_length(names, 1) loop
    insert into test_results values
      (i, names[i], case when passed[i] then 'PASS' else 'FAIL' end);
  end loop;
end;
$$;

select * from test_results order by no;
