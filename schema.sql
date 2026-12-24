-- ===== PART 1: tables =====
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
('shared_resource', 15), ('project_presentation', 40), ('social_post', 10),
('team_building', 20);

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

create table public.admins (
  user_id uuid primary key references public.users (id) on delete cascade
);
alter table public.admins enable row level security;

alter table public.membership_numbers
  add column verified_at timestamptz,
  add column verified_by uuid references public.admins (user_id);

create table public.events (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text,
  event_date timestamptz not null,
  place text,
  event_type text not null check (event_type in (
    'roundtable','workshop','bootcamp_session','conference',
    'other_sb_event','international_ieee_event','team_building'))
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

-- ===== PART 2: automatic profile and member status =====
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

-- ===== PART 3 =====
-- Part 3: access rules

-- Start closed, then open only what is needed
revoke all on all tables in schema public from anon, authenticated;
grant usage on schema public to authenticated;

-- Is the logged-in person an admin?
create function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;
revoke execute on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

-- What a logged-in person may TRY to do (policies below decide which rows)
grant select on public.users, public.membership_numbers, public.admins,
  public.coin_rules, public.coin_ledger, public.events, public.registrations,
  public.attendance, public.submissions, public.badges, public.user_badges,
  public.referrals, public.notifications to authenticated;

grant update (full_name, birth_date, study) on public.users to authenticated;
grant insert (user_id, membership_number) on public.membership_numbers to authenticated;
grant update (membership_number, verified_at, verified_by), delete
  on public.membership_numbers to authenticated;
grant insert, update, delete on public.coin_rules, public.events,
  public.attendance, public.badges, public.user_badges to authenticated;
grant insert (user_id, amount, rule_id, event_id, note, created_by, period)
  on public.coin_ledger to authenticated;
grant insert (user_id, event_id), delete on public.registrations to authenticated;
grant insert (user_id, event_id, file_no, file_path),
  update (status, reviewed_by), delete on public.submissions to authenticated;
grant insert (referred_id, referrer_name),
  update (referrer_id, confirmed_by), delete on public.referrals to authenticated;
grant insert (user_id, message), update (is_read), delete
  on public.notifications to authenticated;

-- users
create policy "read own or admin" on public.users for select to authenticated
  using (id = auth.uid() or public.is_admin());
create policy "edit own or admin" on public.users for update to authenticated
  using (id = auth.uid() or public.is_admin())
  with check (id = auth.uid() or public.is_admin());

-- admins: added only from the dashboard
create policy "read own or admin" on public.admins for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- membership numbers
create policy "read own or admin" on public.membership_numbers for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
create policy "add own" on public.membership_numbers for insert to authenticated
  with check (user_id = auth.uid());
create policy "admin verifies" on public.membership_numbers for update to authenticated
  using (public.is_admin())
  with check (public.is_admin() and (verified_by is null or verified_by = auth.uid()));
create policy "admin deletes" on public.membership_numbers for delete to authenticated
  using (public.is_admin());

-- things every logged-in person can read, only admins can change
create policy "everyone reads" on public.coin_rules for select to authenticated using (true);
create policy "admin manages" on public.coin_rules for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "everyone reads" on public.events for select to authenticated using (true);
create policy "admin manages" on public.events for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "everyone reads" on public.badges for select to authenticated using (true);
create policy "admin manages" on public.badges for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- own rows to read, only admins change
create policy "read own" on public.attendance for select to authenticated
  using (user_id = auth.uid());
create policy "admin manages" on public.attendance for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "read own" on public.user_badges for select to authenticated
  using (user_id = auth.uid());
create policy "admin manages" on public.user_badges for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- coin ledger: history
create policy "read own or admin" on public.coin_ledger for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
create policy "admin adds" on public.coin_ledger for insert to authenticated
  with check (public.is_admin() and created_by = auth.uid());

-- registrations
create policy "read own" on public.registrations for select to authenticated
  using (user_id = auth.uid());
create policy "register self" on public.registrations for insert to authenticated
  with check (user_id = auth.uid());
create policy "admin manages" on public.registrations for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- submissions
create policy "read own" on public.submissions for select to authenticated
  using (user_id = auth.uid());
create policy "send own" on public.submissions for insert to authenticated
  with check (user_id = auth.uid());
create policy "admin manages" on public.submissions for all to authenticated
  using (public.is_admin())
  with check (public.is_admin() and (reviewed_by is null or reviewed_by = auth.uid()));

-- referrals
create policy "read own" on public.referrals for select to authenticated
  using (referred_id = auth.uid());
create policy "add own" on public.referrals for insert to authenticated
  with check (referred_id = auth.uid());
create policy "admin manages" on public.referrals for all to authenticated
  using (public.is_admin())
  with check (public.is_admin() and (confirmed_by is null or confirmed_by = auth.uid()));

-- notifications
create policy "read own" on public.notifications for select to authenticated
  using (user_id = auth.uid());
create policy "mark own read" on public.notifications for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "admin manages" on public.notifications for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- rankings: shows names and points only
create view public.rankings as
select u.app_id, u.full_name, u.is_member,
  coalesce(sum(l.amount) filter (where l.period =
    date_trunc('month', now() at time zone 'Africa/Tunis')::date), 0) as monthly_coins,
  coalesce(sum(l.amount), 0) as lifetime_xp
from public.users u
left join public.coin_ledger l on l.user_id = u.id
group by u.id;

revoke all on public.rankings from anon, authenticated;
grant select on public.rankings to authenticated;

-- ===== PART 4 =====
-- Part 4: storage buckets (all private: you must be logged in)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('event-posters', 'event-posters', false, 5242880, array['image/jpeg','image/png']),
  ('avatars', 'avatars', false, 2097152, array['image/jpeg','image/png']),
  ('proofs', 'proofs', false, 5242880, array['image/jpeg','image/png','application/pdf']);

-- Event posters: everyone logged in sees, admins manage
create policy "posters read" on storage.objects for select to authenticated
  using (bucket_id = 'event-posters');
create policy "posters admin" on storage.objects for all to authenticated
  using (bucket_id = 'event-posters' and public.is_admin())
  with check (bucket_id = 'event-posters' and public.is_admin());

-- Profile pictures: file name is APP_ID/avatar
create policy "avatars read" on storage.objects for select to authenticated
  using (bucket_id = 'avatars');
create policy "avatars add own" on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and name =
    (select app_id from public.users where id = auth.uid()) || '/avatar');
create policy "avatars change own" on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and name =
    (select app_id from public.users where id = auth.uid()) || '/avatar')
  with check (bucket_id = 'avatars' and name =
    (select app_id from public.users where id = auth.uid()) || '/avatar');

-- Proofs: file name is USER_ID/EVENT_ID/1 (or 2)
create policy "proofs read" on storage.objects for select to authenticated
  using (bucket_id = 'proofs' and
    (split_part(name, '/', 1) = auth.uid()::text or public.is_admin()));
create policy "proofs add own" on storage.objects for insert to authenticated
  with check (bucket_id = 'proofs'
    and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[12]$'
    and split_part(name, '/', 1) = auth.uid()::text
    and exists (select 1 from public.registrations r
      where r.user_id = auth.uid() and r.event_id::text = split_part(name, '/', 2)));

-- The path saved in the table must be the student's own file
alter table public.submissions add constraint submissions_path
  check (file_path = user_id::text || '/' || event_id::text || '/' || file_no::text);
