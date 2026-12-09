-- v30: 영상 분석 종목 확장 (풀업·딥스·덤벨) + 추적할 곳(원판/덤벨/몸) + 속도 기준(원판/키/상대)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.video_analyses drop constraint if exists video_analyses_exercise_check;
alter table public.video_analyses add constraint video_analyses_exercise_check
  check (exercise is null or exercise in (
    'squat', 'bench', 'deadlift', 'pullup', 'pullup_w', 'dip', 'dip_w',
    'db_bench', 'db_press', 'db_row', 'db_curl', 'other'));

-- 무엇을 따라갈지: plate 원판 / dumbbell 덤벨 / body 몸 부위(머리 등)
alter table public.video_analyses add column if not exists track text;
alter table public.video_analyses drop constraint if exists video_analyses_track_check;
alter table public.video_analyses add constraint video_analyses_track_check
  check (track is null or track in ('plate', 'dumbbell', 'body'));

-- 속도 자: plate 원판 지름 / height 선수 키(스켈레톤으로 환산) / relative 상대 속도(렙끼리 비교만)
alter table public.video_analyses add column if not exists scale text;
alter table public.video_analyses drop constraint if exists video_analyses_scale_check;
alter table public.video_analyses add constraint video_analyses_scale_check
  check (scale is null or scale in ('plate', 'height', 'relative'));

-- 원판 지름: 규격(45cm) 말고도 직접 입력 (10~60cm, 표에 이미 같은 범위 검사가 있어요)

drop function if exists public.request_video_analysis(uuid, real, real, int, real, boolean, real);
drop function if exists public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text);
create or replace function public.request_video_analysis(
  p_video uuid, p_bar_x real, p_bar_y real, p_bar_t_ms int default 0,
  p_plate_m real default 0.45, p_want_pose boolean default true, p_bar_r real default null,
  p_exercise text default null, p_camera text default null,
  p_track text default null, p_scale text default null)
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
         and v.expired_at is null
    into v_ok
  from public.workout_videos v where v.id = p_video;
  if not coalesce(v_ok, false) then
    raise exception '이 영상은 분석할 수 없어요.';
  end if;
  if p_bar_x is null or p_bar_y is null or p_bar_x not between 0 and 1 or p_bar_y not between 0 and 1 then
    raise exception '원판 가운데를 영상에서 눌러 주세요.';
  end if;
  if p_track is not null and p_track not in ('plate', 'dumbbell', 'body') then
    raise exception '추적할 곳을 다시 골라 주세요.';
  end if;
  if p_scale is not null and p_scale not in ('plate', 'height', 'relative') then
    raise exception '속도 기준을 다시 골라 주세요.';
  end if;
  if p_plate_m is not null and p_plate_m not between 0.1 and 0.6 then
    raise exception '원판 지름은 10~60cm 사이로 적어 주세요.';
  end if;
  if p_bar_r is not null and p_bar_r not between 0.005 and 0.5 then
    raise exception '원판 크기를 다시 표시해 주세요.';
  end if;
  if p_exercise is not null and p_exercise not in (
       'squat', 'bench', 'deadlift', 'pullup', 'pullup_w', 'dip', 'dip_w',
       'db_bench', 'db_press', 'db_row', 'db_curl', 'other') then
    raise exception '종목을 다시 골라 주세요.';
  end if;
  if p_camera is not null and p_camera not in ('side', 'diagonal', 'front', 'head') then
    raise exception '카메라 방향을 다시 골라 주세요.';
  end if;
  insert into public.video_analyses (video_id, requested_by, bar_x, bar_y, bar_t_ms, plate_m, want_pose,
                                     bar_r, exercise, camera, track, scale)
  values (p_video, v_me, p_bar_x, p_bar_y, greatest(coalesce(p_bar_t_ms, 0), 0),
          coalesce(p_plate_m, 0.45), coalesce(p_want_pose, true), p_bar_r, p_exercise, p_camera,
          p_track, p_scale)
  on conflict (video_id) do update
    set requested_by = excluded.requested_by, status = 'queued',
        bar_x = excluded.bar_x, bar_y = excluded.bar_y, bar_t_ms = excluded.bar_t_ms,
        plate_m = excluded.plate_m, want_pose = excluded.want_pose, bar_r = excluded.bar_r,
        exercise = excluded.exercise, camera = excluded.camera,
        track = excluded.track, scale = excluded.scale,
        error = null, attempts = 0, created_at = now(), started_at = null, finished_at = null
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) to authenticated;


revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) to authenticated;

-- 워커가 가져가는 값: 추적할 곳 · 속도 기준 · 선수 키
drop function if exists public.claim_video_analysis();
create or replace function public.claim_video_analysis()
returns table (id uuid, video_id uuid, storage_path text, bar_x real, bar_y real,
               bar_t_ms int, plate_m real, want_pose boolean, bar_r real,
               exercise text, camera text, track text, scale text, height_cm real)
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
           a.bar_r, a.exercise, a.camera, a.track, a.scale, b.height_cm::real
    from public.video_analyses a
    join public.workout_videos v on v.id = a.video_id
    left join public.athlete_body b on b.user_id = v.athlete_id
    where a.id = v_id;
end;
$$;
revoke execute on function public.claim_video_analysis() from public, anon, authenticated;
grant execute on function public.claim_video_analysis() to service_role;

notify pgrst, 'reload schema';
