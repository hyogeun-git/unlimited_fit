-- 언리미티드 핏 v22: 주간·월간 성장 리포트
--   기간 요약(운동한 날·세트·수행률·볼륨·RPE·체중·수면·컨디션) + 주별 추이
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- 기간 요약 (애슬릿 본인 또는 담당 코치)
create or replace function public.athlete_period_stats(p_athlete uuid, p_from date, p_to date)
returns table (
  planned_sets int, done_sets int, adherence numeric, sessions int,
  volume_kg numeric, avg_rpe numeric,
  weight_start numeric, weight_end numeric,
  avg_sleep numeric, avg_condition numeric, checkins int)
language sql stable security definer set search_path = '' as $$
  with allowed as (
    select (p_athlete = (select auth.uid()) or public.can_coach_view_athlete(p_athlete)) as ok
  ),
  ex as (
    select e.id, public.program_day_date(pr.start_date, d.week, d.day) as dt,
           greatest(coalesce(jsonb_array_length(case when jsonb_typeof(e.set_plan) = 'array'
                                                     then e.set_plan end), e.sets, 1), 1) as planned
    from public.programs pr
    join public.program_days d on d.program_id = pr.id
    join public.program_exercises e on e.day_id = d.id
    where pr.athlete_id = p_athlete
      and public.program_day_date(pr.start_date, d.week, d.day) between p_from and p_to
      and (select ok from allowed)
  ),
  lg as (
    select ex.dt, l.actual_weight, l.actual_reps, l.actual_rpe
    from ex join public.workout_logs l on l.exercise_id = ex.id and l.done
  ),
  ck as (
    select c.* from public.daily_checkins c
    where c.athlete_id = p_athlete and c.day between p_from and p_to and (select ok from allowed)
  )
  select
    (select coalesce(sum(planned), 0)::int from ex),
    (select count(*)::int from lg),
    (select case when sum(ex.planned) > 0 then round(100.0 * sum(least(
              (select count(*) from public.workout_logs l where l.exercise_id = ex.id and l.done),
              ex.planned)) / sum(ex.planned)) end from ex),
    (select count(distinct dt)::int from lg),
    (select coalesce(round(sum(coalesce(actual_weight, 0) * coalesce(actual_reps, 0))), 0) from lg),
    (select round(avg(actual_rpe), 1) from lg where actual_rpe is not null),
    (select weight_kg from ck where weight_kg is not null order by day asc limit 1),
    (select weight_kg from ck where weight_kg is not null order by day desc limit 1),
    (select round(avg(sleep_hours), 1) from ck),
    (select round(avg(condition), 1) from ck),
    (select count(*)::int from ck);
$$;

-- 주별 추이 (최근 p_weeks주, 월요일 시작). 그래프용
create or replace function public.athlete_weekly_stats(p_athlete uuid, p_weeks int, p_today date)
returns table (week_start date, planned_sets int, done_sets int, volume_kg numeric, sessions int)
language sql stable security definer set search_path = '' as $$
  with w as (
    select (date_trunc('week', p_today)::date - (g * 7)) as ws
    from generate_series(0, least(greatest(p_weeks, 1), 52) - 1) g
  )
  select w.ws, s.planned_sets, s.done_sets, s.volume_kg, s.sessions
  from w
  cross join lateral public.athlete_period_stats(p_athlete, w.ws, least(w.ws + 6, p_today)) s
  order by w.ws;
$$;

notify pgrst, 'reload schema';
