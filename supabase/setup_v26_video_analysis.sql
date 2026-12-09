-- 언리미티드 핏 v26: 운동 영상 분석 (관절 스켈레톤 + 바 경로·속도)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.
--  · 앱: 영상에서 원판 가운데를 탭 → 분석 요청 (queued)
--  · 분석 서버(효근님 PC의 Python 워커): 대기 중인 요청을 하나씩 가져가 처리 → 결과 JSON 을 저장소에 올리고 done
--  · 앱: 결과를 받아 영상 위에 스켈레톤·바 경로를 겹쳐 그림 + 렙별 속도 표
--  · 워커는 service_role 키로만 접근 (앱에는 절대 넣지 않음)

create table if not exists public.video_analyses (
  id uuid primary key default gen_random_uuid(),
  video_id uuid not null unique references public.workout_videos (id) on delete cascade,
  requested_by uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'queued' check (status in ('queued', 'processing', 'done', 'failed')),
  bar_x real check (bar_x between 0 and 1),      -- 원판 가운데 (화면 비율 0~1)
  bar_y real check (bar_y between 0 and 1),
  bar_t_ms int not null default 0 check (bar_t_ms >= 0),  -- 탭한 순간 (영상 시간)
  plate_m real not null default 0.45 check (plate_m between 0.1 and 0.6), -- 원판 지름 (m)
  want_pose boolean not null default true,
  data_path text,           -- 프레임별 좌표 JSON (video-analyses 버킷)
  summary jsonb,            -- 렙별 속도 등 요약
  error text,
  attempts int not null default 0,
  created_at timestamptz not null default now(),
  started_at timestamptz,
  finished_at timestamptz
);
create index if not exists idx_video_analyses_queue on public.video_analyses (status, created_at);

alter table public.video_analyses enable row level security;

-- 영상을 볼 수 있는 사람만 분석 결과도 봄 (영상 읽기 규칙을 그대로 따름)
drop policy if exists "analyses: read" on public.video_analyses;
create policy "analyses: read" on public.video_analyses
  for select to authenticated
  using (exists (select 1 from public.workout_videos v where v.id = video_id));
-- 쓰기는 아래 함수로만 (직접 insert/update/delete 정책 없음)

-- 분석 요청 (다시 요청하면 새로 계산)
-- (v27 이후 다시 실행해도 겹치지 않게 새 모양 먼저 지움)
drop function if exists public.request_video_analysis(uuid, real, real, int, real, boolean, real);
create or replace function public.request_video_analysis(
  p_video uuid, p_bar_x real, p_bar_y real, p_bar_t_ms int default 0,
  p_plate_m real default 0.45, p_want_pose boolean default true)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
  v_ok boolean;
  v_id uuid;
begin
  if v_me is null then
    raise exception '로그인이 필요해요.';
  end if;
  select (v.athlete_id = v_me
          or (v.coach_id = v_me and public.can_coach_view_records(v.program_id)))
         and v.storage_path is not null
    into v_ok
  from public.workout_videos v where v.id = p_video;
  if not coalesce(v_ok, false) then
    raise exception '이 영상은 분석할 수 없어요.';
  end if;
  if p_bar_x is null or p_bar_y is null or p_bar_x not between 0 and 1 or p_bar_y not between 0 and 1 then
    raise exception '원판 가운데를 영상에서 눌러 주세요.';
  end if;
  insert into public.video_analyses (video_id, requested_by, bar_x, bar_y, bar_t_ms, plate_m, want_pose)
  values (p_video, v_me, p_bar_x, p_bar_y, greatest(coalesce(p_bar_t_ms, 0), 0),
          coalesce(p_plate_m, 0.45), coalesce(p_want_pose, true))
  on conflict (video_id) do update
    set requested_by = excluded.requested_by, status = 'queued',
        bar_x = excluded.bar_x, bar_y = excluded.bar_y, bar_t_ms = excluded.bar_t_ms,
        plate_m = excluded.plate_m, want_pose = excluded.want_pose,
        error = null, attempts = 0, created_at = now(), started_at = null, finished_at = null
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean) to authenticated;

-- 워커: 대기 중인 요청 하나 가져가기 (여러 워커가 있어도 겹치지 않게)
drop function if exists public.claim_video_analysis();
-- 10분 넘게 처리 중이면 멈춘 것으로 보고 다시 가져감 (최대 3번)
create or replace function public.claim_video_analysis()
returns table (id uuid, video_id uuid, storage_path text, bar_x real, bar_y real,
               bar_t_ms int, plate_m real, want_pose boolean)
language plpgsql security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select a.id into v_id
  from public.video_analyses a
  where (a.status = 'queued'
         or (a.status = 'processing' and a.started_at < now() - interval '10 minutes'))
    and a.attempts < 3
  order by a.created_at
  for update skip locked
  limit 1;
  if v_id is null then
    return;
  end if;
  update public.video_analyses
     set status = 'processing', started_at = now(), attempts = attempts + 1
   where video_analyses.id = v_id;
  return query
    select a.id, a.video_id, v.storage_path, a.bar_x, a.bar_y, a.bar_t_ms, a.plate_m, a.want_pose
    from public.video_analyses a join public.workout_videos v on v.id = a.video_id
    where a.id = v_id;
end;
$$;
revoke execute on function public.claim_video_analysis() from public, anon, authenticated;
grant execute on function public.claim_video_analysis() to service_role;

-- 워커: 결과 저장 / 실패 기록
create or replace function public.finish_video_analysis(
  p_id uuid, p_ok boolean, p_data_path text, p_summary jsonb, p_error text)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_req uuid;
  v_video uuid;
  v_coach uuid;
begin
  update public.video_analyses
     set status = case when p_ok then 'done' else 'failed' end,
         data_path = case when p_ok then p_data_path else data_path end,
         summary = case when p_ok then p_summary else summary end,
         error = case when p_ok then null else left(p_error, 500) end,
         finished_at = now()
   where id = p_id
   returning requested_by, video_id into v_req, v_video;
  if v_req is null then
    return;
  end if;
  select coach_id into v_coach from public.workout_videos where id = v_video;
  perform public.notify(
    v_req, 'analysis', case when v_req = v_coach then 'coach' else 'athlete' end,
    case when p_ok then '📊 영상 분석 완료' else '영상 분석 실패' end,
    case when p_ok then '스켈레톤과 바 경로·속도를 확인해 보세요.' else '원판이 잘 보이게 옆에서 찍은 영상으로 다시 시도해 주세요.' end,
    'video', v_video);
end;
$$;
revoke execute on function public.finish_video_analysis(uuid, boolean, text, jsonb, text) from public, anon, authenticated;
grant execute on function public.finish_video_analysis(uuid, boolean, text, jsonb, text) to service_role;

-- 결과 파일 저장소 (비공개). 경로: <video_id>/analysis.json
insert into storage.buckets (id, name, public, file_size_limit)
values ('video-analyses', 'video-analyses', false, 20971520)
on conflict (id) do nothing;

drop policy if exists "video-analyses: read" on storage.objects;
create policy "video-analyses: read" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'video-analyses'
    and exists (select 1 from public.workout_videos v
                where v.id::text = (storage.foldername(name))[1])
  );
-- 올리기·지우기는 워커(service_role)만

notify pgrst, 'reload schema';
