-- 1B: coin rules
create table public.coin_rules (
  id bigint generated always as identity primary key,
  action text not null unique,
  points integer not null check (points >= 0)
);
alter table public.coin_rules enable row level security;

insert into public.coin_rules (action, points) values
('roundtable', 10), ('workshop', 20), ('bootcamp_session', 25),
('conference', 30), ('active_participation', 5), ('other_sb_event', 60),
('international_ieee_event', 80), ('new_registered_student', 15),
('referral_becomes_member', 30), ('project_contribution', 100),
('oc_help', 50), ('lead_project', 50), ('ambassador', 100),
('weekly_challenge', 20), ('monthly_challenge', 50),
('shared_resource', 15), ('project_presentation', 40), ('social_post', 10);

-- 1C: users and membership numbers
create table public.users (
  id uuid primary key references auth.users (id) on delete cascade,
  app_id text not null unique
    default 'SBC-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8)),
  full_name text not null,
  email text not null unique,
  birth_date date,
  study text,
  is_member boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.users enable row level security;

create table public.membership_numbers (
  user_id uuid primary key references public.users (id) on delete cascade,
  membership_number text not null unique
);
alter table public.membership_numbers enable row level security;

-- 1D: admins and membership check
create table public.admins (
  user_id uuid primary key references public.users (id) on delete cascade
);
alter table public.admins enable row level security;

alter table public.membership_numbers
  add column verified_at timestamptz,
  add column verified_by uuid references public.admins (user_id);

-- 1E: events, registrations, attendance
create table public.events (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text,
  event_date timestamptz not null,
  place text,
  event_type text not null check (event_type in (
    'roundtable','workshop','bootcamp_session','conference',
    'other_sb_event','international_ieee_event',
    'teamwork','team_building'))
);
alter table public.events enable row level security;

create table public.registrations (
  user_id uuid references public.users (id) on delete cascade,
  event_id uuid references public.events (id) on delete cascade,
  registered_at timestamptz not null default now(),
  primary key (user_id, event_id)
);
alter table public.registrations enable row level security;

create table public.attendance (
  user_id uuid,
  event_id uuid,
  attended_at timestamptz not null default now(),
  primary key (user_id, event_id),
  foreign key (user_id, event_id)
    references public.registrations (user_id, event_id) on delete cascade
);
alter table public.attendance enable row level security;

-- 1F: coin ledger (history)
insert into public.coin_rules (action, points) values ('team_building', 20);

create table public.coin_ledger (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.users (id),
  amount integer not null,
  rule_id bigint references public.coin_rules (id),
  event_id uuid references public.events (id),
  note text,
  created_by uuid references public.admins (user_id),
  period date not null
    default date_trunc('month', now() at time zone 'Africa/Tunis')::date,
  created_at timestamptz not null default now()
);
alter table public.coin_ledger enable row level security;

create function public.block_ledger_changes() returns trigger
language plpgsql as $$
begin
  raise exception 'Ledger is history: add a new row instead';
end;
$$;

create trigger lock_ledger
before update or delete or truncate on public.coin_ledger
for each statement execute function public.block_ledger_changes();

-- 1G: remove teamwork, submissions, badges
alter table public.events drop constraint events_event_type_check;
alter table public.events add constraint events_event_type_check
check (event_type in (
  'roundtable','workshop','bootcamp_session','conference',
  'other_sb_event','international_ieee_event','team_building'));

create table public.submissions (
  user_id uuid,
  event_id uuid,
  file_no integer check (file_no in (1, 2)),
  file_path text not null,
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected')),
  reviewed_by uuid references public.admins (user_id),
  submitted_at timestamptz not null default now(),
  primary key (user_id, event_id, file_no),
  foreign key (user_id, event_id)
    references public.registrations (user_id, event_id) on delete cascade
);
alter table public.submissions enable row level security;

create table public.badges (
  id bigint generated always as identity primary key,
  name text not null unique,
  description text
);
alter table public.badges enable row level security;

create table public.user_badges (
  user_id uuid references public.users (id) on delete cascade,
  badge_id bigint references public.badges (id) on delete cascade,
  earned_at timestamptz not null default now(),
  primary key (user_id, badge_id)
);
alter table public.user_badges enable row level security;

-- 1H: referrals and notifications
create table public.referrals (
  referred_id uuid primary key references public.users (id) on delete cascade,
  referrer_name text not null,
  referrer_id uuid references public.users (id) on delete set null,
  confirmed_by uuid references public.admins (user_id),
  created_at timestamptz not null default now(),
  check (referrer_id <> referred_id)
);
alter table public.referrals enable row level security;

create table public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.users (id) on delete cascade,
  message text not null,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.notifications enable row level security;
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.users (id, full_name, email, birth_date, study)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', ''),
    new.email,
    nullif(new.raw_user_meta_data ->> 'birth_date', '')::date,
    new.raw_user_meta_data ->> 'study'
  );
  return new;
end;
$$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

create function public.sync_is_member() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    update public.users set is_member = false where id = old.user_id;
    return old;
  end if;
  update public.users set is_member = (new.verified_at is not null)
  where id = new.user_id;
  return new;
end;
$$;

create trigger sync_member
after insert or update or delete on public.membership_numbers
for each row execute function public.sync_is_member();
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
