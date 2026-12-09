-- 언리미티드 핏 v10: 코치용 데이터 기능
--   1) 운동 기록으로 1RM 자동 갱신 (+ 신기록 알림)
--   2) 최근 7일 RPE 차이 (실제 − 목표) 계산
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- ─────────────────────────────────────────────
-- 종목 이름 → 퍼포먼스 종목 키
--   띄어쓰기·대소문자 무시. 모르는 이름은 null
-- ─────────────────────────────────────────────
create or replace function public.lift_key_of(p_name text)
returns text language sql immutable set search_path = '' as $$
  select case
    when n in ('스쿼트', '백스쿼트', '바벨스쿼트', '바벨백스쿼트', '하이바스쿼트', '로우바스쿼트',
               'squat', 'backsquat', 'barbellsquat', 'barbellbacksquat', 'highbarsquat', 'lowbarsquat')
      then 'squat'
    when n in ('벤치', '벤치프레스', '바벨벤치프레스', '플랫벤치프레스', '바벨벤치',
               'bench', 'benchpress', 'barbellbenchpress', 'flatbenchpress')
      then 'bench'
    when n in ('데드', '데드리프트', '컨벤셔널데드리프트', '컨벤셔널데드', '스모데드리프트', '스모데드', '바벨데드리프트',
               'deadlift', 'conventionaldeadlift', 'sumodeadlift', 'barbelldeadlift')
      then 'deadlift'
    when n in ('오버헤드프레스', '밀리터리프레스', '스탠딩프레스', '바벨오버헤드프레스', 'ohp',
               'overheadpress', 'militarypress', 'standingpress', 'barbelloverheadpress')
      then 'ohp'
    when n in ('중량풀업', '풀업', '턱걸이', '중량턱걸이', 'weightedpullup', 'pullup', 'pull-up', 'weightedpull-up')
      then 'pullup'
    when n in ('중량딥스', '딥스', '중량딥', '딥', 'weighteddip', 'weighteddips', 'dip', 'dips')
      then 'dip'
  end
  from (select lower(regexp_replace(coalesce(p_name, ''), '\s', '', 'g')) as n) x;
$$;

-- 추정 1RM (Epley, 0.5kg 단위). 앱의 estimate1rm 과 같은 공식
create or replace function public.estimate_1rm(p_weight numeric, p_reps int)
returns numeric language sql immutable set search_path = '' as $$
  select case when p_reps <= 1 then p_weight
              else round(round(p_weight * (1 + p_reps / 30.0) * 2) / 2, 1) end;
$$;

-- ─────────────────────────────────────────────
-- 1) 세트 기록 → 1RM 자동 갱신
--   · 기본 종목(이름으로 인식) 또는 애슬릿이 직접 추가한 종목과 이름이 같으면
--   · 1~12회, 무게 > 0 인 세트만
--   · 기존 최고 기록보다 높으면 새 기록(source='auto') 추가 + 애슬릿·코치에게 알림
--   · 기록이 하나도 없으면 첫 기록으로 저장 (알림 없음)
--   · 같은 날 자동 기록은 하나만 (더 높아지면 그 기록을 올림)
--   · 어떤 경우에도 운동 기록 저장은 막지 않음
-- ─────────────────────────────────────────────
create or replace function public.on_log_update_perf()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_name text;
  v_key text;
  v_lift_name text;
  v_est numeric;
  v_best numeric;
  v_today date := (now() at time zone 'Asia/Seoul')::date;
  v_auto_today uuid;
  v_coach uuid;
  v_label text;
begin
  if not coalesce(new.done, true) or new.actual_weight is null or new.actual_reps is null
     or new.actual_weight <= 0 or new.actual_reps < 1 or new.actual_reps > 12 then
    return new;
  end if;

  begin
    -- 실제로 한 종목 이름 (종목을 바꿨으면 바꾼 이름)
    select coalesce(nullif(trim(n.actual_name), ''), e.name), pr.coach_id
      into v_name, v_coach
    from public.program_exercises e
    join public.program_days d on d.id = e.day_id
    join public.programs pr on pr.id = d.program_id
    left join public.exercise_notes n on n.exercise_id = e.id
    where e.id = new.exercise_id;

    v_key := public.lift_key_of(v_name);
    if v_key is not null then
      select t.name into v_lift_name from (values
        ('squat', '스쿼트'), ('bench', '벤치 프레스'), ('deadlift', '데드리프트'),
        ('ohp', '오버헤드 프레스'), ('pullup', '중량 풀업'), ('dip', '중량 딥스')) t(key, name)
      where t.key = v_key;
    else
      -- 애슬릿이 직접 추가한 종목과 이름이 같으면 그 종목으로
      select r.lift_name into v_lift_name
      from public.performance_records r
      where r.athlete_id = new.athlete_id and r.lift_key = 'custom'
        and lower(regexp_replace(r.lift_name, '\s', '', 'g')) = lower(regexp_replace(v_name, '\s', '', 'g'))
      limit 1;
      if v_lift_name is null then
        return new;
      end if;
      v_key := 'custom';
    end if;

    v_est := public.estimate_1rm(new.actual_weight, new.actual_reps);
    if v_est > 1000 then
      return new;
    end if;

    select max(value_kg) into v_best
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key
      and (v_key <> 'custom' or lift_name = v_lift_name);

    if v_best is not null and v_est <= v_best then
      return new;
    end if;

    select id into v_auto_today
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key and source = 'auto'
      and recorded_on = v_today and (v_key <> 'custom' or lift_name = v_lift_name)
    limit 1;

    if v_auto_today is not null then
      update public.performance_records set value_kg = v_est where id = v_auto_today;
    else
      insert into public.performance_records (athlete_id, lift_key, lift_name, value_kg, source, recorded_on)
      values (new.athlete_id, v_key, v_lift_name, v_est, 'auto', v_today);
    end if;

    if v_best is not null then
      v_label := v_lift_name || ' 1RM ' || trim_scale(v_best)::text || ' → '
        || trim_scale(v_est)::text || 'kg (' || trim_scale(new.actual_weight)::text
        || 'kg × ' || new.actual_reps || '회)';
      perform public.notify(new.athlete_id, 'record', 'athlete', '🎉 신기록!', v_label, 'perf', null);
      if v_coach is not null and v_coach <> new.athlete_id then
        perform public.notify(v_coach, 'record', 'coach', '🎉 ' || public.profile_name(new.athlete_id) || '님 신기록',
          v_label, 'perf', null);
      end if;
    end if;
  exception when others then
    -- 자동 갱신이 실패해도 운동 기록은 그대로 저장
    null;
  end;
  return new;
end;
$$;

drop trigger if exists log_update_perf on public.workout_logs;
create trigger log_update_perf
  after insert or update of actual_weight, actual_reps, done on public.workout_logs
  for each row execute procedure public.on_log_update_perf();

-- ─────────────────────────────────────────────
-- 2) RPE 차이: 최근 N일 (실제 RPE − 목표 RPE) 평균
--    프로그램 날짜 기준 (시작일이 속한 주의 월요일 + 주차·요일)
-- ─────────────────────────────────────────────
create or replace function public.athlete_rpe_gap(p_athlete uuid, p_days int default 7)
returns table (avg_gap numeric, sets int)
language sql stable security definer set search_path = '' as $$
  select round(avg(l.actual_rpe - e.rpe), 1), count(*)::int
  from public.workout_logs l
  join public.program_exercises e on e.id = l.exercise_id
  join public.program_days d on d.id = e.day_id
  join public.programs pr on pr.id = d.program_id
  where l.athlete_id = p_athlete
    and l.actual_rpe is not null and e.rpe is not null and l.done
    and (date_trunc('week', pr.start_date)::date + (d.week - 1) * 7 + (d.day - 1))
        between (now() at time zone 'Asia/Seoul')::date - (p_days - 1) and (now() at time zone 'Asia/Seoul')::date
    and (p_athlete = (select auth.uid()) or public.can_coach_view_athlete(p_athlete));
$$;

-- 코치: 내 애슬릿 전원의 최근 7일 RPE 차이 (애슬릿 목록 색깔 표시용)
create or replace function public.my_athletes_rpe_gap(p_days int default 7)
returns table (athlete_id uuid, avg_gap numeric, sets int)
language sql stable security definer set search_path = '' as $$
  select l.athlete_id, g.avg_gap, g.sets
  from public.coaching_links l
  cross join lateral public.athlete_rpe_gap(l.athlete_id, p_days) g
  where l.coach_id = (select auth.uid()) and l.status = 'active' and g.sets > 0;
$$;

notify pgrst, 'reload schema';
