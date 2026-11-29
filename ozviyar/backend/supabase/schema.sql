-- Ozviyar database foundation for Supabase PostgreSQL.
-- Apply only after creating a Supabase project. Never put service_role keys in the Android app.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'کاربر عضویار',
  created_at timestamptz not null default now()
);

create table if not exists public.channels (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  title text not null check (char_length(title) between 2 and 80),
  public_url text not null check (public_url ~ '^https?://'),
  description text not null default '',
  status text not null default 'pending' check (status in ('pending','approved','rejected','paused')),
  created_at timestamptz not null default now()
);

-- Immutable accounting journal. Balance = sum(amount) for a user.
-- Only trusted server/service-role code may insert rows.
create table if not exists public.coin_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  amount integer not null check (amount <> 0),
  reason text not null check (reason in ('signup_bonus','verified_membership','channel_promotion','admin_adjustment','reversal')),
  reference_id uuid,
  idempotency_key text not null unique,
  created_at timestamptz not null default now()
);

create table if not exists public.membership_claims (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  channel_id uuid not null references public.channels(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','verified','rejected')),
  provider_receipt text,
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  unique(user_id, channel_id)
);

create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  channel_id uuid references public.channels(id) on delete set null,
  message text not null check (char_length(message) between 5 and 2000),
  status text not null default 'open' check (status in ('open','reviewing','closed')),
  created_at timestamptz not null default now()
);

create index if not exists channels_status_created_idx on public.channels(status, created_at desc);
create index if not exists ledger_user_created_idx on public.coin_ledger(user_id, created_at desc);
create index if not exists claims_user_status_idx on public.membership_claims(user_id, status);

alter table public.profiles enable row level security;
alter table public.channels enable row level security;
alter table public.coin_ledger enable row level security;
alter table public.membership_claims enable row level security;
alter table public.reports enable row level security;

drop policy if exists "profile readable by owner" on public.profiles;
create policy "profile readable by owner" on public.profiles for select to authenticated using (auth.uid() = id);
drop policy if exists "profile insert by owner" on public.profiles;
create policy "profile insert by owner" on public.profiles for insert to authenticated with check (auth.uid() = id);
drop policy if exists "profile update by owner" on public.profiles;
create policy "profile update by owner" on public.profiles for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);

drop policy if exists "approved channels public, own channels visible" on public.channels;
create policy "approved channels public, own channels visible" on public.channels for select to anon, authenticated using (status = 'approved' or owner_id = auth.uid());
drop policy if exists "owner may submit channel" on public.channels;
create policy "owner may submit channel" on public.channels for insert to authenticated with check (owner_id = auth.uid() and status = 'pending');
drop policy if exists "owner may edit pending channel" on public.channels;
create policy "owner may edit pending channel" on public.channels for update to authenticated using (owner_id = auth.uid() and status = 'pending') with check (owner_id = auth.uid() and status = 'pending');

drop policy if exists "ledger visible to owner" on public.coin_ledger;
create policy "ledger visible to owner" on public.coin_ledger for select to authenticated using (user_id = auth.uid());
-- Intentionally no client INSERT/UPDATE/DELETE policy on coin_ledger.
-- Intentionally no client policy that can mark a membership claim verified.

drop policy if exists "claims visible to owner" on public.membership_claims;
create policy "claims visible to owner" on public.membership_claims for select to authenticated using (user_id = auth.uid());
drop policy if exists "user creates pending claim" on public.membership_claims;
create policy "user creates pending claim" on public.membership_claims for insert to authenticated with check (user_id = auth.uid() and status = 'pending');

drop policy if exists "user creates report" on public.reports;
create policy "user creates report" on public.reports for insert to authenticated with check (reporter_id = auth.uid());
drop policy if exists "user reads own reports" on public.reports;
create policy "user reads own reports" on public.reports for select to authenticated using (reporter_id = auth.uid());

-- Production server flow:
-- 1) Create a pending membership_claim only after user action.
-- 2) Verify membership with an official Rubika provider API/receipt.
-- 3) In one database transaction, mark claim verified and insert +1 ledger row
--    with idempotency_key = 'membership:' || claim_id.
-- Never award coins from a client callback, URL open, screenshot, or untrusted webhook.
