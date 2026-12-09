-- 언리미티드 핏 v19: 코치 "오늘 할 일" 대시보드 + 프로그램 수행률
--   애슬릿마다: 안 본 영상, 최근 7일 빠진 운동, 오늘 운동·체크인, 수행률(%), RPE 차이
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- 프로그램 날짜 → 실제 날짜 (앱의 programDate 와 같은 계산)
create or replace function public.program_day_date(p_start date, p_week int, p_day int)
returns date language sql immutable set search_path = '' as $$
  select date_trunc('week', p_start)::date + (p_week - 1) * 7 + (p_day - 1);
$$;

-- 기간 안 수행률: 계획 세트 중 완료한 세트 비율 (0~100, 계획이 없으면 null)
--   p_from ~ p_to 날짜의 운동만 (오늘 이후 날짜는 빼고 부르기)
create or replace function public.athlete_adherence(
  p_athlete uuid, p_from date, p_to date, p_program uuid default null)
returns table (planned int, done int, pct numeric)
language sql stable security definer set search_path = '' as $$
  with ex as (
    select e.id,
           greatest(coalesce(jsonb_array_length(case when jsonb_typeof(e.set_plan) = 'array'
                                                     then e.set_plan end), e.sets, 1), 1) as planned
    from public.programs pr
    join public.program_days d on d.program_id = pr.id
    join public.program_exercises e on e.day_id = d.id
    where pr.athlete_id = p_athlete
      and (p_program is null or pr.id = p_program)
      and public.program_day_date(pr.start_date, d.week, d.day) between p_from and p_to
      and (p_athlete = (select auth.uid()) or public.can_coach_view_athlete(p_athlete))
  )
  select coalesce(sum(ex.planned), 0)::int,
         coalesce(sum(least(
           (select count(*) from public.workout_logs l where l.exercise_id = ex.id and l.done),
           ex.planned)), 0)::int,
         case when coalesce(sum(ex.planned), 0) = 0 then null
              else round(100.0 * sum(least(
                     (select count(*) from public.workout_logs l where l.exercise_id = ex.id and l.done),
                     ex.planned)) / sum(ex.planned)) end
  from ex;
$$;

-- 코치 대시보드: 코칭 중인 애슬릿마다 한 줄
--   p_today: 앱 기기의 오늘 날짜 (시간대 차이 방지)
create or replace function public.coach_dashboard(p_today date default null)
returns table (
  athlete_id uuid,
  athlete_name text,
  unseen_videos int,      -- 코치가 아직 안 본 운동 영상
  missed_days int,        -- 최근 7일(오늘 제외) 운동 날인데 기록이 하나도 없는 날
  today_planned boolean,  -- 오늘 운동 있음
  today_done_sets int,    -- 오늘 완료한 세트
  today_planned_sets int, -- 오늘 계획 세트
  checkin_today boolean,  -- 오늘 체크인 했음
  last_checkin date,
  adherence_7d numeric,   -- 최근 7일 수행률 (%)
  adherence_28d numeric,  -- 최근 28일 수행률 (%)
  rpe_gap numeric,        -- 최근 7일 실제 RPE − 목표 RPE 평균
  rpe_sets int
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := (select auth.uid());
  v_today date := coalesce(p_today, (now() at time zone 'Asia/Seoul')::date);
begin
  if v_me is null then
    raise exception '로그인이 필요해요.';
  end if;
  return query
  with ath as (
    select l.athlete_id as aid, coalesce(p.name, '') as aname
    from public.coaching_links l
    join public.profiles p on p.id = l.athlete_id
    where l.coach_id = v_me and l.status = 'active'
  ),
  days as (
    -- 이 코치가 만든 프로그램의 운동 날 (종목이 있는 날만)
    select pr.athlete_id as aid, d.id as day_id,
           public.program_day_date(pr.start_date, d.week, d.day) as dt
    from public.programs pr
    join public.program_days d on d.program_id = pr.id
    where pr.coach_id = v_me
      and pr.athlete_id in (select aid from ath)
      and not exists (select 1 from public.program_deleted x
                      where x.program_id = pr.id and x.user_id = v_me)
      and exists (select 1 from public.program_exercises e where e.day_id = d.id)
  ),
  day_stat as (
    select dy.aid, dy.dt,
           (select coalesce(sum(greatest(coalesce(jsonb_array_length(case when jsonb_typeof(e.set_plan) = 'array'
                                                                       then e.set_plan end), e.sets, 1), 1)), 0)
              from public.program_exercises e where e.day_id = dy.day_id)::int as planned,
           (select count(*) from public.workout_logs l
              join public.program_exercises e on e.id = l.exercise_id
              where e.day_id = dy.day_id and l.done)::int as done
    from days dy
    where dy.dt between v_today - 27 and v_today
  )
  select a.aid,
         a.aname,
         (select count(*)::int from public.workout_videos v
            where v.athlete_id = a.aid and v.coach_id = v_me and v.kind = 'workout'
              and v.coach_seen_at is null and v.deleted_at is null
              and not exists (select 1 from public.video_hidden h
                              where h.video_id = v.id and h.user_id = v_me)),
         (select count(*)::int from day_stat s
            where s.aid = a.aid and s.dt between v_today - 7 and v_today - 1 and s.done = 0),
         exists (select 1 from day_stat s where s.aid = a.aid and s.dt = v_today),
         (select coalesce(sum(s.done), 0)::int from day_stat s where s.aid = a.aid and s.dt = v_today),
         (select coalesce(sum(s.planned), 0)::int from day_stat s where s.aid = a.aid and s.dt = v_today),
         exists (select 1 from public.daily_checkins c where c.athlete_id = a.aid and c.day = v_today),
         (select max(c.day) from public.daily_checkins c where c.athlete_id = a.aid),
         (select case when sum(s.planned) > 0
                      then round(100.0 * sum(least(s.done, s.planned)) / sum(s.planned)) end
            from day_stat s where s.aid = a.aid and s.dt between v_today - 6 and v_today),
         (select case when sum(s.planned) > 0
                      then round(100.0 * sum(least(s.done, s.planned)) / sum(s.planned)) end
            from day_stat s where s.aid = a.aid),
         g.avg_gap,
         coalesce(g.sets, 0)
  from ath a
  left join lateral public.athlete_rpe_gap(a.aid, 7) g on true
  order by a.aname;
end;
$$;

revoke execute on function public.coach_dashboard(date) from public, anon;
grant execute on function public.coach_dashboard(date) to authenticated;

notify pgrst, 'reload schema';
