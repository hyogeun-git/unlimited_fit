-- 언리미티드 핏 v3: 애슬릿 실제 운동 기록 · 메모 · 운동/피드백 영상
-- Supabase 대시보드 → SQL Editor → 새 쿼리(+)에 전체 붙여 넣고 Run
-- (setup.sql, setup_v2_coaching_program.sql 을 먼저 실행한 상태여야 해요. 여러 번 실행해도 괜찮아요)

-- ─────────────────────────────────────────────
-- 1) 세트별 실제 기록: 무게·횟수(이미 있음) + RPE·메모
-- ─────────────────────────────────────────────
alter table public.workout_logs add column if not exists actual_rpe numeric;
alter table public.workout_logs add column if not exists note text;

-- ─────────────────────────────────────────────
-- 2) 종목별 애슬릿 메모 (종목을 바꿔서 했으면 actual_name)
-- ─────────────────────────────────────────────
create table if not exists public.exercise_notes (
  exercise_id uuid primary key references public.program_exercises (id) on delete cascade,
  athlete_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  actual_name text,
  note text,
  updated_at timestamptz not null default now()
);

alter table public.exercise_notes enable row level security;

drop policy if exists "ex notes: read" on public.exercise_notes;
create policy "ex notes: read" on public.exercise_notes
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or public.can_edit_program(public.program_of_exercise(exercise_id))
  );

drop policy if exists "ex notes: athlete write" on public.exercise_notes;
create policy "ex notes: athlete write" on public.exercise_notes
  for all to authenticated
  using (athlete_id = (select auth.uid()))
  with check (
    athlete_id = (select auth.uid())
    and public.is_program_athlete(public.program_of_exercise(exercise_id))
  );

-- ─────────────────────────────────────────────
-- 3) 그날 운동 메모 + 전체 체감 강도
-- ─────────────────────────────────────────────
create table if not exists public.day_notes (
  day_id uuid primary key references public.program_days (id) on delete cascade,
  athlete_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  note text,
  session_rpe numeric,
  updated_at timestamptz not null default now()
);

alter table public.day_notes enable row level security;

drop policy if exists "day notes: read" on public.day_notes;
create policy "day notes: read" on public.day_notes
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or public.can_edit_program(public.program_of_day(day_id))
  );

drop policy if exists "day notes: athlete write" on public.day_notes;
create policy "day notes: athlete write" on public.day_notes
  for all to authenticated
  using (athlete_id = (select auth.uid()))
  with check (
    athlete_id = (select auth.uid())
    and public.is_program_athlete(public.program_of_day(day_id))
  );

-- ─────────────────────────────────────────────
-- 4) 영상: 애슬릿 운동 영상(workout) / 코치 피드백(feedback)
-- ─────────────────────────────────────────────
create table if not exists public.workout_videos (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null references public.programs (id) on delete cascade,
  exercise_id uuid references public.program_exercises (id) on delete cascade,
  athlete_id uuid references public.profiles (id) on delete cascade,  -- 자동 채움
  coach_id uuid references public.profiles (id) on delete cascade,    -- 자동 채움
  uploader_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  kind text not null default 'workout' check (kind in ('workout', 'feedback')),
  parent_id uuid references public.workout_videos (id) on delete cascade, -- 피드백이 달린 원본 영상
  storage_path text,       -- 영상 파일 위치 (텍스트만 있는 피드백이면 null)
  note text,               -- 애슬릿 메모 / 코치 피드백 글
  coach_seen_at timestamptz,
  created_at timestamptz not null default now(),
  check (storage_path is not null or note is not null)
);

-- 애슬릿·코치는 프로그램에서 자동으로 채움 (다른 사람인 척 못 하게)
create or replace function public.fill_video_people()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  select p.athlete_id, p.coach_id
    into new.athlete_id, new.coach_id
  from public.programs p
  where p.id = new.program_id;
  return new;
end;
$$;

drop trigger if exists workout_videos_fill on public.workout_videos;
create trigger workout_videos_fill
  before insert on public.workout_videos
  for each row execute procedure public.fill_video_people();

alter table public.workout_videos enable row level security;

drop policy if exists "videos: read" on public.workout_videos;
create policy "videos: read" on public.workout_videos
  for select to authenticated
  using ((select auth.uid()) in (athlete_id, coach_id));

drop policy if exists "videos: insert" on public.workout_videos;
create policy "videos: insert" on public.workout_videos
  for insert to authenticated
  with check (
    uploader_id = (select auth.uid())
    and (
      (kind = 'workout' and uploader_id = athlete_id and parent_id is null)
      or (kind = 'feedback' and uploader_id = coach_id and parent_id is not null)
    )
  );

drop policy if exists "videos: update" on public.workout_videos;
create policy "videos: update" on public.workout_videos
  for update to authenticated
  using ((select auth.uid()) in (athlete_id, coach_id))
  with check ((select auth.uid()) in (athlete_id, coach_id));

drop policy if exists "videos: delete own" on public.workout_videos;
create policy "videos: delete own" on public.workout_videos
  for delete to authenticated
  using (uploader_id = (select auth.uid()));

-- 몇 세트 영상인지 (선택) / 애슬릿이 피드백을 확인한 시각
alter table public.workout_videos add column if not exists set_no int;
alter table public.workout_videos drop constraint if exists workout_videos_set_no_check;
alter table public.workout_videos add constraint workout_videos_set_no_check
  check (set_no is null or set_no between 1 and 100);
alter table public.workout_videos add column if not exists athlete_seen_at timestamptz;

create index if not exists idx_videos_coach on public.workout_videos (coach_id, created_at desc);
create index if not exists idx_videos_exercise on public.workout_videos (exercise_id);
create index if not exists idx_videos_parent on public.workout_videos (parent_id);

-- ─────────────────────────────────────────────
-- 5) 영상 파일 저장소 (비공개)
--    파일 경로: {올린 사람 id}/{파일명}
--    무료 플랜은 파일 1개당 최대 50MB
-- ─────────────────────────────────────────────
insert into storage.buckets (id, name, public, file_size_limit)
values ('workout-videos', 'workout-videos', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = 52428800;

-- 본인 폴더에만 업로드
drop policy if exists "videos bucket: upload own folder" on storage.objects;
create policy "videos bucket: upload own folder" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'workout-videos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

-- 본인이 올린 파일 + 나와 관련된 영상(애슬릿·코치)만 볼 수 있음
drop policy if exists "videos bucket: read related" on storage.objects;
create policy "videos bucket: read related" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'workout-videos'
    and (
      (storage.foldername(name))[1] = (select auth.uid())::text
      or exists (
        select 1 from public.workout_videos v
        where v.storage_path = name
          and (select auth.uid()) in (v.athlete_id, v.coach_id)
      )
    )
  );

-- 본인이 올린 파일만 삭제
drop policy if exists "videos bucket: delete own" on storage.objects;
create policy "videos bucket: delete own" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'workout-videos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

notify pgrst, 'reload schema';
