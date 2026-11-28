\set QUIET on
-- Two users sign up; the trigger should create their profiles.
insert into auth.users (id, email, raw_user_meta_data) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'a@example.com', '{"full_name":"User A","avatar_url":"https://x/a.png"}'),
  ('bbbbbbbb-0000-0000-0000-000000000002', 'b@example.com', '{"name":"User B"}');
do $$ begin
  if (select count(*) from public.profiles) = 2 and (select display_name from public.profiles where email='a@example.com') = 'User A'
  then raise notice 'PASS sign-up trigger created both profiles with names';
  else raise notice 'FAIL sign-up trigger'; end if; end $$;

-- ===== Acting as user A =====
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', true) \g /dev/null
do $$ declare n int; begin select count(*) into n from public.profiles;
  if n = 1 then raise notice 'PASS A sees only their own profile'; else raise notice 'FAIL A sees % profiles', n; end if; end $$;
do $$ declare n int; begin update public.profiles set display_name = 'Renamed A' where id = 'aaaaaaaa-0000-0000-0000-000000000001'; get diagnostics n = row_count;
  if n = 1 then raise notice 'PASS A can rename themselves'; else raise notice 'FAIL A rename updated % rows', n; end if; end $$;
do $$ begin update public.profiles set email = 'hijack@example.com' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
  raise notice 'FAIL A could change their profile email';
  exception when insufficient_privilege then raise notice 'PASS A cannot change the email column'; end $$;
do $$ declare n int; begin update public.profiles set display_name = 'pwned' where id = 'bbbbbbbb-0000-0000-0000-000000000002'; get diagnostics n = row_count;
  if n = 0 then raise notice 'PASS A cannot edit B''s profile'; else raise notice 'FAIL A edited B''s profile'; end if; end $$;
do $$ begin insert into public.profiles (id) values (gen_random_uuid()); raise notice 'FAIL A could insert a profile';
  exception when insufficient_privilege then raise notice 'PASS A cannot insert profiles directly'; end $$;

insert into public.usage_events (kind, provider, latency_ms) values ('turn', 'bedrock', 800);
do $$ begin
  if (select user_id from public.usage_events order by id desc limit 1) = 'aaaaaaaa-0000-0000-0000-000000000001'
  then raise notice 'PASS usage insert defaults user_id to the signed-in user'; else raise notice 'FAIL usage default user_id'; end if; end $$;
do $$ begin insert into public.usage_events (user_id, kind) values ('bbbbbbbb-0000-0000-0000-000000000002', 'turn');
  raise notice 'FAIL A wrote a usage event as B';
  exception when insufficient_privilege then raise notice 'PASS A cannot write usage events as B'; end $$;
do $$ begin insert into public.usage_events (kind) values ('bogus'); raise notice 'FAIL bogus kind accepted';
  exception when check_violation then raise notice 'PASS unknown usage kind is rejected'; end $$;
do $$ declare n int; begin update public.usage_events set latency_ms = 1; get diagnostics n = row_count;
  if n = 0 then raise notice 'PASS A cannot rewrite usage history'; else raise notice 'FAIL A updated % usage rows', n; end if; end $$;
do $$ declare n int; begin delete from public.usage_events; get diagnostics n = row_count;
  if n = 0 then raise notice 'PASS A cannot delete usage history'; else raise notice 'FAIL A deleted % usage rows', n; end if; end $$;

insert into public.routines (title, schedule_cron) values ('Morning brief', '0 8 * * *');
do $$ begin insert into public.routines (user_id, title, schedule_cron) values ('bbbbbbbb-0000-0000-0000-000000000002', 'x', '* * * * *');
  raise notice 'FAIL A created a routine for B';
  exception when insufficient_privilege then raise notice 'PASS A cannot create routines for B'; end $$;
do $$ declare n int; begin update public.routines set enabled = false; get diagnostics n = row_count;
  if n = 1 then raise notice 'PASS A can update their own routine'; else raise notice 'FAIL routine update hit % rows', n; end if; end $$;

do $$ begin insert into public.connections (provider, status) values ('gmail', 'connected');
  raise notice 'FAIL A could mark a connection connected';
  exception when insufficient_privilege then raise notice 'PASS A cannot create connections (backend-only)'; end $$;
commit;

-- Backend (service role bypasses RLS) creates a connection for A and a routine for B.
insert into public.connections (user_id, provider, status) values ('aaaaaaaa-0000-0000-0000-000000000001', 'gmail', 'connected');
insert into public.routines (user_id, title, schedule_cron) values ('bbbbbbbb-0000-0000-0000-000000000002', 'B routine', '0 9 * * *');

-- ===== Acting as user B =====
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-0000-0000-000000000002', true) \g /dev/null
do $$ declare n int; begin select count(*) into n from public.usage_events;
  if n = 0 then raise notice 'PASS B cannot see A''s usage'; else raise notice 'FAIL B sees % usage rows', n; end if; end $$;
do $$ declare n int; begin select count(*) into n from public.routines;
  if n = 1 then raise notice 'PASS B sees only their own routine'; else raise notice 'FAIL B sees % routines', n; end if; end $$;
do $$ declare n int; begin delete from public.routines where title = 'Morning brief'; get diagnostics n = row_count;
  if n = 0 then raise notice 'PASS B cannot delete A''s routine'; else raise notice 'FAIL B deleted A''s routine'; end if; end $$;
do $$ declare n int; begin select count(*) into n from public.connections;
  if n = 0 then raise notice 'PASS B cannot see A''s connections'; else raise notice 'FAIL B sees % connections', n; end if; end $$;
commit;

-- ===== A removes their own connection =====
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-0000-0000-000000000001', true) \g /dev/null
do $$ declare n int; begin delete from public.connections where provider = 'gmail'; get diagnostics n = row_count;
  if n = 1 then raise notice 'PASS A can remove their own connection'; else raise notice 'FAIL A removed % connections', n; end if; end $$;
commit;

-- ===== Anonymous (no sign-in) =====
begin;
set local role anon;
do $$ declare n int; begin select (select count(*) from public.usage_events) + (select count(*) from public.profiles) + (select count(*) from public.routines) + (select count(*) from public.connections) into n;
  if n = 0 then raise notice 'PASS anonymous users see nothing in any table'; else raise notice 'FAIL anon sees % rows', n; end if; end $$;
commit;
