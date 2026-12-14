-- Study Mate v3: leaderboards, referral codes, exam history, report/block in rooms.
-- Run this AFTER study-mate-setup.sql and study-mate-groups.sql. Safe to run again.
-- Paste into Supabase > SQL Editor > New query, then press Run.

do $$ begin
  if to_regclass('public.room_docs') is null then
    raise exception 'Run study-mate-groups.sql first, then run this file again.';
  end if;
end $$;

-- ============ 1. NEW PROFILE COLUMNS ============
alter table public.profiles
  add column if not exists board_hidden boolean not null default false,
  add column if not exists referral_code text,
  add column if not exists referred_by uuid references auth.users(id) on delete set null,
  add column if not exists bonus_replies integer not null default 0,
  add column if not exists rooms_banned boolean not null default false;
create unique index if not exists profiles_referral_code_key on public.profiles (referral_code);
-- Students may change only this new column themselves. Everything else is set by the functions below.
grant update (board_hidden) on public.profiles to authenticated;

create or replace function public.make_ref_code()
returns text language plpgsql as $$
declare c text; chars text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; i int;
begin
  loop
    c := '';
    for i in 1..6 loop c := c || substr(chars, 1 + floor(random() * length(chars))::int, 1); end loop;
    exit when not exists (select 1 from public.profiles where referral_code = c);
  end loop;
  return c;
end $$;

create or replace function public.profiles_ref_code()
returns trigger language plpgsql as $$
begin
  if new.referral_code is null then new.referral_code := public.make_ref_code(); end if;
  return new;
end $$;
drop trigger if exists profiles_ref_code_trg on public.profiles;
create trigger profiles_ref_code_trg before insert on public.profiles for each row execute function public.profiles_ref_code();
update public.profiles set referral_code = public.make_ref_code() where referral_code is null;

insert into public.site_settings (key, value) values
  ('referral', '{"reward":10,"max_rewarded":20}')
on conflict (key) do nothing;

-- ============ 2. LEADERBOARDS ============
create index if not exists points_log_day on public.points_log (day);

-- Points per student between two Lagos dates (inclusive). Internal helper.
create or replace function public.board_points(s date, e date, everything boolean)
returns table (user_id uuid, pts bigint) language sql stable security definer set search_path = public as $$
  select id, points::bigint from public.profiles where everything and points > 0
  union all
  select l.user_id, sum(l.points)::bigint from public.points_log l
   where not everything and l.day between s and e group by l.user_id having sum(l.points) > 0
$$;
revoke all on function public.board_points(date, date, boolean) from public, anon, authenticated;

create or replace function public.leaderboard(p_period text default 'week')
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  today date := (now() at time zone 'Africa/Lagos')::date;
  s date; e date; ps date; pe date; every boolean := false;
  top jsonb; me jsonb; champ jsonb; total int; mypts bigint; myrank int; nxt bigint;
begin
  if uid is null then raise exception 'not signed in'; end if;
  if p_period not in ('day','week','month','year','all') then p_period := 'week'; end if;
  e := today;
  if p_period = 'day' then s := today; ps := today - 1; pe := today - 1;
  elsif p_period = 'week' then s := date_trunc('week', today)::date; ps := s - 7; pe := s - 1;
  elsif p_period = 'month' then s := date_trunc('month', today)::date; ps := (s - interval '1 month')::date; pe := s - 1;
  elsif p_period = 'year' then s := date_trunc('year', today)::date; ps := (s - interval '1 year')::date; pe := s - 1;
  else every := true; s := date '2000-01-01';
  end if;

  with b as (select user_id, pts, rank() over (order by pts desc) as rk from public.board_points(s, e, every)),
  named as (
    select b.rk, b.pts, (b.user_id = uid) as is_me,
      case when p.board_hidden then 'Anonymous student'
           when btrim(coalesce(p.full_name, '')) = '' then 'Student'
           else initcap(split_part(btrim(p.full_name), ' ', 1))
                || coalesce(' ' || upper(left(nullif(split_part(btrim(p.full_name), ' ', 2), ''), 1)) || '.', '') end as nm,
      case when p.board_hidden then null else nullif(left(coalesce(p.institution, ''), 40), '') end as school
    from b join public.profiles p on p.id = b.user_id
    order by b.rk, p.full_name limit 50)
  select coalesce(jsonb_agg(jsonb_build_object('rank', rk, 'name', nm, 'school', school, 'points', pts, 'me', is_me) order by rk, nm), '[]'::jsonb)
    into top from named;

  select count(*) into total from public.board_points(s, e, every);
  select pts into mypts from public.board_points(s, e, every) where user_id = uid;
  if mypts is not null then
    select 1 + count(*) into myrank from public.board_points(s, e, every) where pts > mypts;
    select min(pts) into nxt from public.board_points(s, e, every) where pts > mypts;
  else
    select min(pts) into nxt from public.board_points(s, e, every);
  end if;
  me := jsonb_build_object('rank', myrank, 'points', coalesce(mypts, 0), 'next_points', nxt);

  champ := null;
  if not every then
    select jsonb_build_object('name', case when p.board_hidden then 'Anonymous student' else initcap(split_part(btrim(coalesce(nullif(p.full_name, ''), 'Student')), ' ', 1)) end, 'points', x.pts)
      into champ
      from (select user_id, pts from public.board_points(ps, pe, false) order by pts desc limit 1) x
      join public.profiles p on p.id = x.user_id;
  end if;

  return jsonb_build_object('period', p_period, 'start', s, 'end', e, 'top', top, 'me', me, 'players', total, 'last_champion', champ);
end $$;
revoke all on function public.leaderboard(text) from public, anon;
grant execute on function public.leaderboard(text) to authenticated;

-- ============ 3. REFERRALS ============
create or replace function public.referral_info()
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); r record; cfg jsonb; joined int;
begin
  if uid is null then raise exception 'not signed in'; end if;
  update public.profiles set referral_code = public.make_ref_code() where id = uid and referral_code is null;
  select referral_code, referred_by, bonus_replies, created_at into r from public.profiles where id = uid;
  select value into cfg from public.site_settings where key = 'referral';
  select count(*) into joined from public.profiles where referred_by = uid;
  return jsonb_build_object('code', r.referral_code, 'joined', joined, 'bonus_replies', r.bonus_replies,
    'reward', coalesce((cfg->>'reward')::int, 10),
    'can_redeem', (r.referred_by is null and now() - r.created_at <= interval '3 days'));
end $$;
revoke all on function public.referral_info() from public, anon;
grant execute on function public.referral_info() to authenticated;

create or replace function public.redeem_referral(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); me record; ref record; cfg jsonb; reward int; cap int; rewarded int;
begin
  if uid is null then raise exception 'not signed in'; end if;
  select referred_by, created_at into me from public.profiles where id = uid;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_profile'); end if;
  if me.referred_by is not null then return jsonb_build_object('ok', false, 'error', 'already'); end if;
  if now() - me.created_at > interval '3 days' then return jsonb_build_object('ok', false, 'error', 'too_late'); end if;
  select id into ref from public.profiles where referral_code = upper(btrim(coalesce(p_code, '')));
  if ref.id is null then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  if ref.id = uid then return jsonb_build_object('ok', false, 'error', 'self'); end if;
  select value into cfg from public.site_settings where key = 'referral';
  reward := greatest(least(coalesce((cfg->>'reward')::int, 10), 200), 0);
  cap := coalesce((cfg->>'max_rewarded')::int, 20);
  update public.profiles set referred_by = ref.id, bonus_replies = bonus_replies + reward where id = uid;
  select count(*) into rewarded from public.profiles where referred_by = ref.id;
  if rewarded <= cap then
    update public.profiles set bonus_replies = bonus_replies + reward where id = ref.id;
    insert into public.notifications (user_id, title, body, kind)
      values (ref.id, 'A friend joined with your code', 'You got ' || reward || ' extra AI replies. Thank you for sharing Study Mate.', 'message');
  end if;
  return jsonb_build_object('ok', true, 'reward', reward);
end $$;
revoke all on function public.redeem_referral(text) from public, anon;
grant execute on function public.redeem_referral(text) to authenticated;

-- Extra replies from referrals are used up only after the normal daily free replies are gone.
create or replace function public.bump_usage(uid uuid, d date)
returns integer language plpgsql security definer set search_path = public as $$
declare n_ int; lim int; pl text; pu timestamptz; bonus int; got int;
begin
  insert into public.usage (user_id, day, n) values (uid, d, 1)
  on conflict (user_id, day) do update set n = public.usage.n + 1
  returning n into n_;
  select plan, premium_until, bonus_replies into pl, pu, bonus from public.profiles where id = uid;
  if coalesce(bonus, 0) > 0 and not (pl = 'premium' and (pu is null or pu > now())) then
    select coalesce((value->>'free')::int, 20) into lim from public.site_settings where key = 'limits';
    lim := coalesce(lim, 20);
    if n_ > lim then
      update public.profiles set bonus_replies = bonus_replies - 1 where id = uid and bonus_replies > 0;
      get diagnostics got = row_count;
      if got = 1 then
        update public.usage set n = n - 1 where user_id = uid and day = d returning n into n_;
      end if;
    end if;
  end if;
  return n_;
end $$;
revoke all on function public.bump_usage(uuid, date) from public, anon, authenticated;
grant execute on function public.bump_usage(uuid, date) to service_role;

-- ============ 4. EXAM HISTORY ============
create table if not exists public.exam_attempts (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  exam text not null check (char_length(exam) <= 40),
  subject text not null check (char_length(subject) <= 80),
  n integer not null check (n between 1 and 100),
  correct integer not null check (correct >= 0),
  seconds integer not null default 0 check (seconds between 0 and 20000),
  check (correct <= n)
);
create index if not exists exam_attempts_user on public.exam_attempts (user_id, created_at desc);
alter table public.exam_attempts enable row level security;
grant select, insert on public.exam_attempts to authenticated;
drop policy if exists "read own exams" on public.exam_attempts;
create policy "read own exams" on public.exam_attempts for select to authenticated using (user_id = auth.uid());
drop policy if exists "add own exams" on public.exam_attempts;
create policy "add own exams" on public.exam_attempts for insert to authenticated with check (user_id = auth.uid());

-- ============ 5. REPORT AND BLOCK IN STUDY ROOMS ============
create table if not exists public.user_blocks (
  user_id uuid not null references auth.users(id) on delete cascade,
  blocked_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, blocked_id),
  check (user_id <> blocked_id)
);
alter table public.user_blocks enable row level security;
grant select, insert, delete on public.user_blocks to authenticated;
drop policy if exists "read own blocks" on public.user_blocks;
create policy "read own blocks" on public.user_blocks for select to authenticated using (user_id = auth.uid());
drop policy if exists "add own blocks" on public.user_blocks;
create policy "add own blocks" on public.user_blocks for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "remove own blocks" on public.user_blocks;
create policy "remove own blocks" on public.user_blocks for delete to authenticated using (user_id = auth.uid());

create table if not exists public.room_reports (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  room text not null,
  reporter uuid references auth.users(id) on delete set null,
  target uuid references auth.users(id) on delete set null,
  target_name text not null default '',
  reason text not null check (reason in ('abuse','spam','inappropriate','other')),
  excerpt text,
  status text not null default 'open' check (status in ('open','done')),
  action text,
  handled_by uuid references auth.users(id) on delete set null
);
create index if not exists room_reports_status on public.room_reports (status, created_at desc);
alter table public.room_reports enable row level security;   -- no policies: only the functions below touch it

create table if not exists public.closed_rooms (
  room text primary key,
  closed_at timestamptz not null default now(),
  reason text
);
alter table public.closed_rooms enable row level security;

-- Students report through this function. It checks that they are in the room and copies the message text itself.
create or replace function public.report_room_user(p_room text, p_target uuid, p_target_name text, p_reason text, p_msg_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); ex text;
begin
  if uid is null then raise exception 'not signed in'; end if;
  if p_reason not in ('abuse','spam','inappropriate','other') then return jsonb_build_object('ok', false, 'error', 'reason'); end if;
  if p_room !~ '^[A-Z0-9]{6}$' or not public.room_member(p_room) then return jsonb_build_object('ok', false, 'error', 'not_member'); end if;
  if p_target is null or p_target = uid then return jsonb_build_object('ok', false, 'error', 'target'); end if;
  if (select count(*) from public.room_reports where reporter = uid and created_at > now() - interval '1 day') >= 10 then
    return jsonb_build_object('ok', false, 'error', 'too_many');
  end if;
  if exists (select 1 from public.room_reports where reporter = uid and target = p_target and room = p_room and created_at > now() - interval '1 day') then
    return jsonb_build_object('ok', true);
  end if;
  if p_msg_id is not null then
    select left(data->>'text', 300) into ex from public.room_docs
     where room = p_room and coll = 'msgs' and doc_id = p_msg_id and data->>'uid' = p_target::text;
  end if;
  insert into public.room_reports (room, reporter, target, target_name, reason, excerpt)
    values (p_room, uid, p_target, left(coalesce(p_target_name, ''), 80), p_reason, ex);
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.report_room_user(text, uuid, text, text, text) from public, anon;
grant execute on function public.report_room_user(text, uuid, text, text, text) to authenticated;

-- Banned students and closed rooms cannot write to rooms.
create or replace function public.room_guard()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  if exists (select 1 from public.profiles where id = auth.uid() and rooms_banned) then
    raise exception 'Your access to study rooms was removed.' using errcode = '42501';
  end if;
  if exists (select 1 from public.closed_rooms where room = new.room) then
    raise exception 'This room has been closed.' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists room_docs_guard on public.room_docs;
create trigger room_docs_guard before insert or update on public.room_docs for each row execute function public.room_guard();

-- Admin only.
create or replace function public.admin_reports()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc) from (
    select r.id, r.created_at, r.room, r.reason, r.excerpt, r.status, r.action, r.target, r.target_name,
      rp.full_name as reporter_name,
      (select count(*) from public.room_reports y where y.target = r.target) as times_reported,
      coalesce(tp.rooms_banned, false) as banned,
      exists (select 1 from public.closed_rooms c where c.room = r.room) as room_closed
    from public.room_reports r
    left join public.profiles rp on rp.id = r.reporter
    left join public.profiles tp on tp.id = r.target
    order by (r.status = 'open') desc, r.created_at desc limit 100) x), '[]'::jsonb);
end $$;
revoke all on function public.admin_reports() from public, anon;
grant execute on function public.admin_reports() to authenticated;

create or replace function public.admin_handle_report(p_id bigint, p_action text)
returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  if p_action not in ('dismiss','close_room','ban_user','both') then raise exception 'bad action'; end if;
  select * into r from public.room_reports where id = p_id;
  if not found then return; end if;
  if p_action in ('close_room','both') then
    insert into public.closed_rooms (room, reason) values (r.room, 'Closed after a report') on conflict (room) do nothing;
    delete from public.room_docs where room = r.room;
  end if;
  if p_action in ('ban_user','both') and r.target is not null then
    update public.profiles set rooms_banned = true where id = r.target;
    delete from public.room_docs where coll = 'members' and doc_id = r.target::text;
    insert into public.notifications (user_id, title, body, kind)
      values (r.target, 'Study rooms are switched off for your account', 'Your account broke the room rules, so you can no longer join rooms. You can still use everything else in Study Mate.', 'message');
  end if;
  update public.room_reports set status = 'done', action = p_action, handled_by = auth.uid() where id = p_id;
end $$;
revoke all on function public.admin_handle_report(bigint, text) from public, anon;
grant execute on function public.admin_handle_report(bigint, text) to authenticated;

create or replace function public.admin_room_blocks()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  return jsonb_build_object(
    'banned', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'email', email)) from public.profiles where rooms_banned), '[]'::jsonb),
    'closed', coalesce((select jsonb_agg(jsonb_build_object('room', room, 'closed_at', closed_at) order by closed_at desc) from public.closed_rooms), '[]'::jsonb));
end $$;
revoke all on function public.admin_room_blocks() from public, anon;
grant execute on function public.admin_room_blocks() to authenticated;

create or replace function public.admin_room_undo(p_kind text, p_key text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  if p_kind = 'user' then update public.profiles set rooms_banned = false where id = p_key::uuid;
  elsif p_kind = 'room' then delete from public.closed_rooms where room = p_key;
  end if;
end $$;
revoke all on function public.admin_room_undo(text, text) from public, anon;
grant execute on function public.admin_room_undo(text, text) to authenticated;
