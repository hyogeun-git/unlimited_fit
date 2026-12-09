-- 언리미티드 핏 v23: 코치 종목 라이브러리 (시범 영상 · 자세 포인트)
--   코치가 종목마다 시범 영상·자세 포인트를 한 번 등록 → 그 코치의 프로그램에서 같은 이름 종목에 자동 표시
--   (이름은 띄어쓰기·대소문자 무시: "백 스쿼트" = "백스쿼트")
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

create or replace function public.norm_exercise_name(p text)
returns text language sql immutable set search_path = '' as $$
  select lower(regexp_replace(coalesce(p, ''), '\s', '', 'g'));
$$;

create table if not exists public.coach_exercises (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 60),
  name_key text generated always as (public.norm_exercise_name(name)) stored,
  cues text not null default '' check (length(cues) <= 1500),
  video_path text check (video_path is null or length(video_path) <= 300),
  video_url text check (video_url is null or (length(video_url) <= 500 and video_url ~ '^https?://')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (coach_id, name_key)
);

alter table public.coach_exercises enable row level security;

-- 이 코치에게 프로그램을 받은 애슬릿인지
create or replace function public.has_program_from(p_coach uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.programs
                 where coach_id = p_coach and athlete_id = (select auth.uid()));
$$;

create or replace function public.has_program_from_folder(p_folder text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  return public.has_program_from(p_folder::uuid);
exception when others then
  return false;
end;
$$;

drop policy if exists "coach_exercises: read" on public.coach_exercises;
create policy "coach_exercises: read" on public.coach_exercises
  for select to authenticated
  using (coach_id = (select auth.uid()) or public.has_program_from(coach_id));

drop policy if exists "coach_exercises: own insert" on public.coach_exercises;
create policy "coach_exercises: own insert" on public.coach_exercises
  for insert to authenticated
  with check (coach_id = (select auth.uid())
              and (video_path is null or video_path like (select auth.uid())::text || '/%'));

drop policy if exists "coach_exercises: own update" on public.coach_exercises;
create policy "coach_exercises: own update" on public.coach_exercises
  for update to authenticated
  using (coach_id = (select auth.uid()))
  with check (coach_id = (select auth.uid())
              and (video_path is null or video_path like (select auth.uid())::text || '/%'));

drop policy if exists "coach_exercises: own delete" on public.coach_exercises;
create policy "coach_exercises: own delete" on public.coach_exercises
  for delete to authenticated
  using (coach_id = (select auth.uid()));

-- 시범 영상 저장소 (비공개 · 50MB). 경로: {코치 id}/{파일명}
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('demo-videos', 'demo-videos', false, 52428800,
        array['video/mp4', 'video/quicktime', 'video/webm', 'video/x-matroska'])
on conflict (id) do update
  set public = false, file_size_limit = 52428800,
      allowed_mime_types = array['video/mp4', 'video/quicktime', 'video/webm', 'video/x-matroska'];

drop policy if exists "demo-videos: upload own" on storage.objects;
create policy "demo-videos: upload own" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'demo-videos' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "demo-videos: read" on storage.objects;
create policy "demo-videos: read" on storage.objects
  for select to authenticated
  using (bucket_id = 'demo-videos'
         and ((storage.foldername(name))[1] = (select auth.uid())::text
              or public.has_program_from_folder((storage.foldername(name))[1])));

drop policy if exists "demo-videos: delete own" on storage.objects;
create policy "demo-videos: delete own" on storage.objects
  for delete to authenticated
  using (bucket_id = 'demo-videos' and (storage.foldername(name))[1] = (select auth.uid())::text);

notify pgrst, 'reload schema';
