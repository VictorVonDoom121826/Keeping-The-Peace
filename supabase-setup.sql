-- Run this script in Supabase Dashboard > SQL Editor.
-- Then enable anonymous sign-ins in Authentication > Providers.
-- The browser app uses only the project's public anon key; never put a service-role key in the page.

create table if not exists public.songs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) default auth.uid(),
  nickname text not null check (char_length(btrim(nickname)) between 1 and 30),
  title text not null check (char_length(btrim(title)) between 1 and 100),
  url text not null check (
    url ~* '^https://([a-z0-9-]+\.)*(youtube\.com|youtu\.be|spotify\.com|spotify\.link|music\.apple\.com|itunes\.apple\.com)(/|$)'
  ),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now()
);

create table if not exists public.comments (
  id uuid primary key default gen_random_uuid(),
  song_id uuid not null references public.songs(id) on delete cascade,
  user_id uuid not null references auth.users(id) default auth.uid(),
  nickname text not null check (char_length(btrim(nickname)) between 1 and 30),
  body text not null check (char_length(btrim(body)) between 1 and 500),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now()
);

create table if not exists public.ratings (
  id uuid primary key default gen_random_uuid(),
  song_id uuid not null references public.songs(id) on delete cascade,
  user_id uuid not null references auth.users(id) default auth.uid(),
  rating smallint not null check (rating between 1 and 5),
  created_at timestamptz not null default now(),
  unique (song_id, user_id)
);

create index if not exists songs_approved_created_at_idx
  on public.songs (created_at desc) where status = 'approved';
create index if not exists comments_approved_song_created_at_idx
  on public.comments (song_id, created_at) where status = 'approved';
create index if not exists ratings_song_id_idx on public.ratings (song_id);

alter table public.songs enable row level security;
alter table public.comments enable row level security;
alter table public.ratings enable row level security;

drop policy if exists "Anyone can read approved songs" on public.songs;
create policy "Anyone can read approved songs"
  on public.songs for select to anon, authenticated
  using (status = 'approved');

drop policy if exists "Moderators can read all songs" on public.songs;
create policy "Moderators can read all songs"
  on public.songs for select to authenticated
  using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'moderator');

drop policy if exists "Visitors can submit songs for review" on public.songs;
create policy "Visitors can submit songs for review"
  on public.songs for insert to authenticated
  with check (user_id = auth.uid() and status = 'pending');

drop policy if exists "Moderators can review songs" on public.songs;
create policy "Moderators can review songs"
  on public.songs for update to authenticated
  using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'moderator')
  with check ((auth.jwt() -> 'app_metadata' ->> 'role') = 'moderator');

drop policy if exists "Anyone can read approved comments" on public.comments;
create policy "Anyone can read approved comments"
  on public.comments for select to anon, authenticated
  using (status = 'approved');

drop policy if exists "Moderators can read all comments" on public.comments;
create policy "Moderators can read all comments"
  on public.comments for select to authenticated
  using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'moderator');

drop policy if exists "Visitors can submit comments for review" on public.comments;
create policy "Visitors can submit comments for review"
  on public.comments for insert to authenticated
  with check (
    user_id = auth.uid()
    and status = 'pending'
    and exists (
      select 1 from public.songs
      where songs.id = comments.song_id and songs.status = 'approved'
    )
  );

drop policy if exists "Moderators can review comments" on public.comments;
create policy "Moderators can review comments"
  on public.comments for update to authenticated
  using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'moderator')
  with check ((auth.jwt() -> 'app_metadata' ->> 'role') = 'moderator');

drop policy if exists "Visitors can rate approved songs once" on public.ratings;
create policy "Visitors can rate approved songs once"
  on public.ratings for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.songs
      where songs.id = ratings.song_id and songs.status = 'approved'
    )
  );

create or replace view public.song_rating_summary
with (security_invoker = false)
as
  select ratings.song_id,
         round(avg(ratings.rating)::numeric, 1) as average_rating,
         count(*)::integer as rating_count
  from public.ratings
  join public.songs on songs.id = ratings.song_id
  where songs.status = 'approved'
  group by ratings.song_id;

grant usage on schema public to anon, authenticated;
revoke all on public.songs, public.comments, public.ratings from anon, authenticated;
grant select (id, nickname, title, url, status, created_at)
  on public.songs to anon, authenticated;
grant insert (nickname, title, url) on public.songs to authenticated;
grant update (status) on public.songs to authenticated;
grant select (id, song_id, nickname, body, status, created_at)
  on public.comments to anon, authenticated;
grant insert (song_id, nickname, body) on public.comments to authenticated;
grant update (status) on public.comments to authenticated;
grant insert (song_id, rating) on public.ratings to authenticated;
grant select on public.song_rating_summary to anon, authenticated;

-- Review new songs/comments in the Supabase table editor. Change status to
-- 'approved' to publish, or 'rejected' to keep them hidden.