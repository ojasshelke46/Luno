-- Luno initial schema: profiles, usage_events, routines, connections.
-- Row level security is enabled on every table. Policies use
-- `(select auth.uid())` so Postgres evaluates it once per query.

-- ---------------------------------------------------------------------------
-- Shared: keep updated_at current
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- profiles: one row per signed-in user, created automatically on sign-up
-- ---------------------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  email text,
  display_name text check (char_length(display_name) <= 120),
  avatar_url text check (char_length(avatar_url) <= 2048),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

create policy "profiles: users read their own profile"
  on public.profiles for select to authenticated
  using ((select auth.uid()) = id);

create policy "profiles: users update their own profile"
  on public.profiles for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

-- Users may change only their name and avatar; email mirrors auth.users.
revoke update on public.profiles from authenticated, anon;
grant update (display_name, avatar_url) on public.profiles to authenticated;

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();

-- Create the profile when Supabase Auth creates the user (e.g. first Google
-- sign-in). security definer because the new user can't insert it themselves.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, email, display_name, avatar_url)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'name'),
    new.raw_user_meta_data ->> 'avatar_url'
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- usage_events: append-only log of what each user consumed (written by the
-- Worker's POST /usage with the user's own token)
-- ---------------------------------------------------------------------------
create table public.usage_events (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind text not null check (kind in ('stt', 'tts', 'brain', 'turn', 'ping')),
  route text check (char_length(route) <= 120),
  provider text check (char_length(provider) <= 120),
  model text check (char_length(model) <= 120),
  input_tokens integer check (input_tokens >= 0),
  output_tokens integer check (output_tokens >= 0),
  audio_ms integer check (audio_ms >= 0),
  latency_ms integer check (latency_ms >= 0),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index usage_events_user_id_created_at_idx
  on public.usage_events (user_id, created_at desc);

alter table public.usage_events enable row level security;

create policy "usage_events: users read their own events"
  on public.usage_events for select to authenticated
  using ((select auth.uid()) = user_id);

create policy "usage_events: users add events only for themselves"
  on public.usage_events for insert to authenticated
  with check ((select auth.uid()) = user_id);

-- No update or delete policies: usage history can't be rewritten by users.

-- ---------------------------------------------------------------------------
-- routines: user-authored scheduled tasks
-- ---------------------------------------------------------------------------
create table public.routines (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  title text not null check (char_length(title) between 1 and 200),
  instructions text not null default '' check (char_length(instructions) <= 20000),
  schedule_cron text not null check (char_length(schedule_cron) <= 120),
  timezone text not null default 'Asia/Kolkata',
  enabled boolean not null default true,
  last_run_at timestamptz,
  next_run_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index routines_user_id_idx on public.routines (user_id);

alter table public.routines enable row level security;

create policy "routines: users read their own routines"
  on public.routines for select to authenticated
  using ((select auth.uid()) = user_id);

create policy "routines: users create routines for themselves"
  on public.routines for insert to authenticated
  with check ((select auth.uid()) = user_id);

create policy "routines: users update their own routines"
  on public.routines for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create policy "routines: users delete their own routines"
  on public.routines for delete to authenticated
  using ((select auth.uid()) = user_id);

create trigger routines_set_updated_at
  before update on public.routines
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- connections: which third-party apps a user has linked
--
-- Never store OAuth tokens here: the owner's app can read this table.
-- Tokens will live server-side only. Users can see and remove their
-- connections; creating them and setting status is reserved for the backend
-- (service role, which bypasses RLS) so a client can't mark itself connected.
-- ---------------------------------------------------------------------------
create table public.connections (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  provider text not null check (char_length(provider) between 1 and 80),
  display_name text check (char_length(display_name) <= 200),
  status text not null default 'pending' check (status in ('pending', 'connected', 'error', 'revoked')),
  scopes text[] not null default '{}',
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, provider)
);

alter table public.connections enable row level security;

create policy "connections: users read their own connections"
  on public.connections for select to authenticated
  using ((select auth.uid()) = user_id);

create policy "connections: users remove their own connections"
  on public.connections for delete to authenticated
  using ((select auth.uid()) = user_id);

create trigger connections_set_updated_at
  before update on public.connections
  for each row execute function public.set_updated_at();
