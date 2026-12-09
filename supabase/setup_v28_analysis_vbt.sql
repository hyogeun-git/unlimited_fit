-- v28: 영상 분석 - 종목·카메라 방향 저장 + 속도 기반 훈련(VBT) 데이터
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- 종목(렙 기준·각도 종류가 달라짐)과 카메라 방향(옆일 때만 스켈레톤)
alter table public.video_analyses add column if not exists exercise text;
alter table public.video_analyses add column if not exists camera text;
alter table public.video_analyses drop constraint if exists video_analyses_exercise_check;
alter table public.video_analyses add constraint video_analyses_exercise_check
  check (exercise is null or exercise in ('squat', 'bench', 'deadlift', 'other'));
alter table public.video_analyses drop constraint if exists video_analyses_camera_check;
alter table public.video_analyses add constraint video_analyses_camera_check
  check (camera is null or camera in ('side', 'diagonal', 'front', 'head'));

-- 분석 요청: p_exercise, p_camera 추가 (예전 모양은 지움)
drop function if exists public.request_video_analysis(uuid, real, real, int, real, boolean, real);
create or replace function public.request_video_analysis(
  p_video uuid, p_bar_x real, p_bar_y real, p_bar_t_ms int default 0,
  p_plate_m real default 0.45, p_want_pose boolean default true, p_bar_r real default null,
  p_exercise text default null, p_camera text default null)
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
  if p_bar_r is not null and p_bar_r not between 0.005 and 0.5 then
    raise exception '원판 크기를 다시 표시해 주세요.';
  end if;
  if p_exercise is not null and p_exercise not in ('squat', 'bench', 'deadlift', 'other') then
    raise exception '종목을 다시 골라 주세요.';
  end if;
  if p_camera is not null and p_camera not in ('side', 'diagonal', 'front', 'head') then
    raise exception '카메라 방향을 다시 골라 주세요.';
  end if;
  insert into public.video_analyses (video_id, requested_by, bar_x, bar_y, bar_t_ms, plate_m, want_pose,
                                     bar_r, exercise, camera)
  values (p_video, v_me, p_bar_x, p_bar_y, greatest(coalesce(p_bar_t_ms, 0), 0),
          coalesce(p_plate_m, 0.45), coalesce(p_want_pose, true), p_bar_r, p_exercise, p_camera)
  on conflict (video_id) do update
    set requested_by = excluded.requested_by, status = 'queued',
        bar_x = excluded.bar_x, bar_y = excluded.bar_y, bar_t_ms = excluded.bar_t_ms,
        plate_m = excluded.plate_m, want_pose = excluded.want_pose, bar_r = excluded.bar_r,
        exercise = excluded.exercise, camera = excluded.camera,
        error = null, attempts = 0, created_at = now(), started_at = null, finished_at = null
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text) to authenticated;

-- 워커가 가져가는 값에 종목·카메라 추가
drop function if exists public.claim_video_analysis();
create or replace function public.claim_video_analysis()
returns table (id uuid, video_id uuid, storage_path text, bar_x real, bar_y real,
               bar_t_ms int, plate_m real, want_pose boolean, bar_r real,
               exercise text, camera text)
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
    select a.id, a.video_id, v.storage_path, a.bar_x, a.bar_y, a.bar_t_ms, a.plate_m, a.want_pose,
           a.bar_r, a.exercise, a.camera
    from public.video_analyses a join public.workout_videos v on v.id = a.video_id
    where a.id = v_id;
end;
$$;
revoke execute on function public.claim_video_analysis() from public, anon, authenticated;
grant execute on function public.claim_video_analysis() to service_role;

-- VBT: 이 영상과 같은 선수·같은 종목의 최근 90일 분석 결과 + 그 세트 무게
--  (부르는 사람 권한 그대로: 볼 수 있는 영상·기록만 나옴)
create or replace function public.velocity_points(p_video uuid)
returns table (video_id uuid, created_at timestamptz, weight numeric, reps jsonb, is_current boolean)
language sql stable
set search_path = ''
as $$
  with cur as (
    select v.athlete_id, a.exercise
    from public.workout_videos v
    join public.video_analyses a on a.video_id = v.id
    where v.id = p_video and a.exercise is not null
  )
  select v.id, v.created_at, l.actual_weight, a.summary -> 'reps', v.id = p_video
  from public.video_analyses a
  join public.workout_videos v on v.id = a.video_id
  join cur on v.athlete_id = cur.athlete_id and a.exercise = cur.exercise
  left join public.workout_logs l on l.exercise_id = v.exercise_id and l.set_no = v.set_no
  where a.status = 'done'
    and v.deleted_at is null
    and v.created_at > now() - interval '90 days'
  order by v.created_at;
$$;
revoke execute on function public.velocity_points(uuid) from public, anon;
grant execute on function public.velocity_points(uuid) to authenticated;

notify pgrst, 'reload schema';
