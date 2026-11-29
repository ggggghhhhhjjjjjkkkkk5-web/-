-- Supabase schema for the public Rubika link directory.
create extension if not exists pgcrypto;
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  is_admin boolean not null default false,
  created_at timestamptz not null default now()
);
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public
as $$ begin
  insert into public.profiles(id, display_name)
  values(new.id, coalesce(new.raw_user_meta_data->>'display_name',''))
  on conflict (id) do nothing;
  return new;
end; $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute procedure public.handle_new_user();

create table if not exists public.directory_links (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 2 and 70),
  public_url text not null check (public_url ~* '^https?://(www\.)?rubika\.ir/'),
  category text not null default 'عمومی'
    check (category in ('عمومی','آموزشی','سرگرمی','ورزشی','فناوری','اخبار','هنری','گروه‌ها')),
  description text not null default '' check (char_length(description) <= 240),
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','paused')),
  created_at timestamptz not null default now()
);
create index if not exists directory_links_public_idx on public.directory_links(status, created_at desc);
create index if not exists directory_links_owner_idx on public.directory_links(owner_id, created_at desc);

create table if not exists public.link_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references auth.users(id) on delete cascade,
  public_url text not null check (public_url ~* '^https?://(www\.)?rubika\.ir/'),
  reason text not null check (char_length(reason) between 4 and 500),
  status text not null default 'open' check (status in ('open','reviewed','dismissed')),
  created_at timestamptz not null default now()
);
create index if not exists link_reports_status_idx on public.link_reports(status,created_at desc);

alter table public.profiles enable row level security;
alter table public.directory_links enable row level security;
alter table public.link_reports enable row level security;

drop policy if exists "profiles readable by owner" on public.profiles;
create policy "profiles readable by owner" on public.profiles for select to authenticated using (id = auth.uid());
drop policy if exists "users create own profile" on public.profiles;
create policy "users create own profile" on public.profiles for insert to authenticated with check (id = auth.uid());
-- No client update policy for is_admin. Grant admin status only from SQL editor.
drop policy if exists "public reads approved links" on public.directory_links;
create policy "public reads approved links" on public.directory_links for select to anon, authenticated using (status = 'approved' or owner_id = auth.uid() or exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_admin));
drop policy if exists "signed-in users submit pending links" on public.directory_links;
create policy "signed-in users submit pending links" on public.directory_links for insert to authenticated with check (owner_id = auth.uid() and status = 'pending');
drop policy if exists "owners edit their pending links" on public.directory_links;
create policy "owners edit their pending links" on public.directory_links for update to authenticated using (owner_id = auth.uid() and status = 'pending') with check (owner_id = auth.uid() and status = 'pending');
drop policy if exists "admins moderate links" on public.directory_links;
create policy "admins moderate links" on public.directory_links for update to authenticated using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_admin)) with check (exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_admin));
drop policy if exists "admins delete links" on public.directory_links;
create policy "admins delete links" on public.directory_links for delete to authenticated using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_admin));

drop policy if exists "users submit reports" on public.link_reports;
create policy "users submit reports" on public.link_reports for insert to authenticated with check (reporter_id = auth.uid());
drop policy if exists "reporters and admins read reports" on public.link_reports;
create policy "reporters and admins read reports" on public.link_reports for select to authenticated using (reporter_id = auth.uid() or exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_admin));
drop policy if exists "admins update reports" on public.link_reports;
create policy "admins update reports" on public.link_reports for update to authenticated using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_admin)) with check (exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_admin));

-- After the first user signs up, promote that account to admin from SQL editor:
-- update public.profiles set is_admin = true where id = (select id from auth.users where email = 'YOUR_ADMIN_EMAIL');
