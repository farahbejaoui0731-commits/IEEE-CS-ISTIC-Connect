-- Part 3 test: everything it adds is undone at the end
drop table if exists test_results;
create temp table test_results (no int, check_name text, result text);

do $$
declare
  ali uuid; sara uuid; boss uuid;
  names text[] := '{}';
  passed boolean[] := '{}';
  n bigint;
begin
  select id into ali from public.users where email = 'ali@example.com';
  select id into sara from public.users where email = 'sara@example.com';
  select id into boss from public.users where email = 'admin@example.com';
  if ali is null or sara is null or boss is null then
    raise exception 'Create ali@, sara@ and admin@example.com first';
  end if;

  begin
    insert into public.admins values (boss) on conflict do nothing;
    insert into public.membership_numbers (user_id, membership_number)
      values (sara, 'TEST-SARA');

    set local role authenticated;

    -- Ali, a normal user
    perform set_config('request.jwt.claims', json_build_object('sub', ali)::text, true);

    select count(*) into n from public.users;
    names := names || 'Ali sees only his profile'::text; passed := passed || (n = 1);

    insert into public.membership_numbers (user_id, membership_number) values (ali, 'TEST-ALI');
    select count(*) into n from public.membership_numbers;
    names := names || 'Ali sees only his number'::text; passed := passed || (n = 1);

    begin
      insert into public.admins values (ali);
      passed := passed || false;
    exception when insufficient_privilege then passed := passed || true;
    end;
    names := names || 'Ali cannot become admin'::text;

    begin
      update public.users set is_member = true where id = ali;
      passed := passed || false;
    exception when insufficient_privilege then passed := passed || true;
    end;
    names := names || 'Ali cannot make himself a member'::text;

    update public.membership_numbers set verified_at = now() where user_id = ali;
    get diagnostics n = row_count;
    names := names || 'Ali cannot verify his number'::text; passed := passed || (n = 0);

    begin
      insert into public.coin_ledger (user_id, amount) values (ali, 1000);
      passed := passed || false;
    exception when insufficient_privilege then passed := passed || true;
    end;
    names := names || 'Ali cannot give himself coins'::text;

    -- the admin
    perform set_config('request.jwt.claims', json_build_object('sub', boss)::text, true);

    select count(*) into n from public.membership_numbers where user_id in (ali, sara);
    names := names || 'Admin sees both numbers'::text; passed := passed || (n = 2);

    update public.membership_numbers set verified_at = now(), verified_by = boss
      where user_id = ali;
    select count(*) into n from public.users where id = ali and is_member;
    names := names || 'Admin can verify Ali'::text; passed := passed || (n = 1);

    insert into public.coin_ledger (user_id, amount, created_by) values (sara, 20, boss);
    names := names || 'Admin can add coins'::text; passed := passed || true;

    -- Ali again
    perform set_config('request.jwt.claims', json_build_object('sub', ali)::text, true);

    select count(*) into n from public.coin_ledger where user_id = sara;
    names := names || 'Ali cannot see Sara''s history'::text; passed := passed || (n = 0);

    select lifetime_xp into n from public.rankings order by lifetime_xp desc limit 1;
    names := names || 'Ali can see the rankings'::text; passed := passed || (n >= 20);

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
