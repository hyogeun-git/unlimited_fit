-- v34: 영상 분석 요청 함수를 최신 값으로 통째로 다시 만들기
--  v31~v33 중 일부를 건너뛰었어도 이것 하나로 맞춰져요.
--  종목: 스쿼트·벤치·데드·바벨·덤벨·케틀벨·맨몸·머신·기타 (+예전 값)
--  따라갈 곳: plate 원판 / auto 자동 / joint 관절 자동 / point 찍은 지점 (+예전 값)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.video_analyses drop constraint if exists video_analyses_exercise_check;
alter table public.video_analyses add constraint video_analyses_exercise_check
  check (exercise is null or exercise in (
    'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight', 'machine', 'other',
    'pullup', 'pullup_w', 'dip', 'dip_w', 'db_bench', 'db_press', 'db_row', 'db_curl'));

alter table public.video_analyses drop constraint if exists video_analyses_track_check;
alter table public.video_analyses add constraint video_analyses_track_check
  check (track is null or track in ('plate', 'auto', 'point', 'joint', 'dumbbell', 'body'));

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
  if p_track is not null and p_track not in ('plate', 'auto', 'point', 'joint', 'dumbbell', 'body') then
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
       'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight', 'machine',
       'pullup', 'pullup_w', 'dip', 'dip_w', 'db_bench', 'db_press', 'db_row', 'db_curl', 'other') then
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

notify pgrst, 'reload schema';
