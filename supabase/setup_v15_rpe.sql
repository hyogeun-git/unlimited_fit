-- 언리미티드 핏 v15: RPE 차트로 1RM 추정
--   RPE와 횟수 → 1RM 대비 % (RTS 방식 RPE 차트)
--   운동 기록에 RPE가 있으면 그 %로 1RM을 추정 (없으면 기존 Epley 공식)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- RPE 차트: 횟수(1~12) · RPE(6~10, 0.5 단위) → 1RM 대비 %. 범위 밖이면 null
create or replace function public.rpe_percent(p_reps int, p_rpe numeric)
returns numeric language sql immutable set search_path = '' as $$
  select (array[100,97.8,95.5,93.9,92.2,90.7,89.2,87.8,86.3,85.0,83.7,82.4,81.1,79.9,78.6,
                77.4,76.2,75.1,73.9,72.3,70.7,69.4,68.0,66.7,65.3,64.0,62.6,61.3,59.9,58.6])
         [((p_reps - 1) * 2 + ((10 - round(p_rpe * 2) / 2) * 2))::int + 1]
  where p_reps between 1 and 12 and p_rpe between 6 and 10
    and ((p_reps - 1) * 2 + ((10 - round(p_rpe * 2) / 2) * 2)) <= 29;
$$;

-- 추정 1RM: RPE가 있으면 RPE 차트, 없으면 Epley (0.5kg 단위)
create or replace function public.estimate_1rm_rpe(p_weight numeric, p_reps int, p_rpe numeric)
returns numeric language sql immutable set search_path = '' as $$
  select coalesce(
    round(round(p_weight / public.rpe_percent(p_reps, p_rpe) * 100 * 2) / 2, 1),
    public.estimate_1rm(p_weight, p_reps));
$$;

-- 1RM 자동 갱신: RPE 반영 (기존 함수 교체)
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

    v_est := public.estimate_1rm_rpe(new.actual_weight, new.actual_reps, new.actual_rpe);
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
        || 'kg × ' || new.actual_reps || '회'
        || case when new.actual_rpe between 6 and 10 then ' @RPE ' || trim_scale(new.actual_rpe)::text else '' end
        || ')';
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

notify pgrst, 'reload schema';
