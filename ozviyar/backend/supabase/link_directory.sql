-- Link directory schema for Supabase.
-- Users submit public Rubika links; no Rubika account access is requested.
create table if not exists public.directory_links (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 2 and 70),
  public_url text not null check (
    public_url ~* '^https?://(www\.)?rubika\.ir/'
  ),
  category text not null default 'عمومی'
    check (category in ('عمومی','آموزشی','سرگرمی','ورزشی','فناوری','اخبار','هنری','گروه‌ها')),
  description text not null default '' check (char_length(description) <= 240),
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','paused')),
  created_at timestamptz not null default now()
);
create index if not exists directory_links_public_idx
  on public.directory_links(status, created_at desc);
create index if not exists directory_links_owner_idx
  on public.directory_links(owner_id, created_at desc);
alter table public.directory_links enable row level security;
drop policy if exists "public can read approved directory links" on public.directory_links;
create policy "public can read approved directory links"
  on public.directory_links for select to anon, authenticated
  using (status = 'approved' or owner_id = auth.uid());
drop policy if exists "authenticated users submit pending links" on public.directory_links;
create policy "authenticated users submit pending links"
  on public.directory_links for insert to authenticated
  with check (owner_id = auth.uid() and status = 'pending');
drop policy if exists "owners edit pending links" on public.directory_links;
create policy "owners edit pending links"
  on public.directory_links for update to authenticated
  using (owner_id = auth.uid() and status = 'pending')
  with check (owner_id = auth.uid() and status = 'pending');
-- Moderation/approval must be performed by trusted server/admin credentials,
-- never by the public client. Do not embed service_role keys in the app.
