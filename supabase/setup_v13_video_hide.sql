-- 언리미티드 핏 v13: 영상·피드백 '나에게서 삭제'
--   · 내가 올린 영상/피드백: 기존처럼 모두에게서 삭제 가능
--   · 받은 영상/피드백(코치가 받은 운동 영상, 애슬릿이 받은 피드백): 내 화면에서만 삭제
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

create table if not exists public.video_hidden (
  video_id uuid not null references public.workout_videos (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  hidden_at timestamptz not null default now(),
  primary key (video_id, user_id)
);

alter table public.video_hidden enable row level security;

drop policy if exists "video_hidden: own read" on public.video_hidden;
create policy "video_hidden: own read" on public.video_hidden
  for select to authenticated using (user_id = (select auth.uid()));

-- 내가 볼 수 있는 영상만 숨길 수 있음 (영상 읽기 권한이 그대로 적용됨)
drop policy if exists "video_hidden: own insert" on public.video_hidden;
create policy "video_hidden: own insert" on public.video_hidden
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.workout_videos w where w.id = video_id)
  );

drop policy if exists "video_hidden: own delete" on public.video_hidden;
create policy "video_hidden: own delete" on public.video_hidden
  for delete to authenticated using (user_id = (select auth.uid()));

create index if not exists idx_video_hidden_user on public.video_hidden (user_id);

notify pgrst, 'reload schema';
