-- 언리미티드 핏 v25: 실제 1RM ↔ 예상 1RM 분리
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.
--  · 실제 1RM (kind = 'actual'): 실제로 1회 든 무게. 직접 입력·수정·삭제 가능
--      - 운동 기록에서 1회를 성공하면 자동으로 갱신
--  · 예상 1RM (kind = 'estimated'): 운동 기록(2~12회, RPE)으로 계산한 값. 자동으로만 쌓이고 수정·삭제 불가
--  · 무게 계산(%1RM)은 실제 1RM 우선, 없으면 예상 1RM

-- 1) 종류 칸 (처음 추가할 때만 기존 자동 기록을 '예상'으로 옮김)
do $$
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'performance_records'
                   and column_name = 'kind') then
    alter table public.performance_records
      add column kind text not null default 'actual'
      check (kind in ('actual', 'estimated'));
    update public.performance_records set kind = 'estimated' where source = 'auto';
  end if;
end $$;

create index if not exists idx_perf_kind
  on public.performance_records (athlete_id, kind, lift_key, recorded_on desc);

-- 2) 직접 입력·수정·삭제는 실제 1RM만
drop policy if exists "perf: insert own" on public.performance_records;
create policy "perf: insert own" on public.performance_records
  for insert to authenticated
  with check (athlete_id = (select auth.uid()) and kind = 'actual' and source = 'manual');

drop policy if exists "perf: update own" on public.performance_records;
create policy "perf: update own" on public.performance_records
  for update to authenticated
  using (athlete_id = (select auth.uid()) and kind = 'actual')
  with check (athlete_id = (select auth.uid()) and kind = 'actual');

drop policy if exists "perf: delete own" on public.performance_records;
create policy "perf: delete own" on public.performance_records
  for delete to authenticated
  using (athlete_id = (select auth.uid()) and kind = 'actual');

-- 3) 운동 기록 → 1RM 자동 갱신 (1회 성공 = 실제, 2~12회 = 예상)
create or replace function public.on_log_update_perf()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_name text;
  v_key text;
  v_lift_name text;
  v_kind text;
  v_val numeric;
  v_best numeric;
  v_today date := (now() at time zone 'Asia/Seoul')::date;
  v_auto_today uuid;
  v_coach uuid;
  v_label text;
  v_title text;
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

    if new.actual_reps = 1 then
      -- 실제로 1회 든 무게 그대로
      v_kind := 'actual';
      v_val := new.actual_weight;
    else
      v_kind := 'estimated';
      v_val := public.estimate_1rm_rpe(new.actual_weight, new.actual_reps, new.actual_rpe);
    end if;
    if v_val is null or v_val > 1000 then
      return new;
    end if;

    select max(value_kg) into v_best
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key and kind = v_kind
      and (v_key <> 'custom' or lift_name = v_lift_name);

    if v_best is not null and v_val <= v_best then
      return new;
    end if;

    select id into v_auto_today
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key and source = 'auto'
      and kind = v_kind and recorded_on = v_today
      and (v_key <> 'custom' or lift_name = v_lift_name)
    limit 1;

    if v_auto_today is not null then
      update public.performance_records set value_kg = v_val where id = v_auto_today;
    else
      insert into public.performance_records (athlete_id, lift_key, lift_name, value_kg, source, kind, recorded_on)
      values (new.athlete_id, v_key, v_lift_name, v_val, 'auto', v_kind, v_today);
    end if;

    if v_best is not null then
      if v_kind = 'actual' then
        v_title := '🎉 신기록!';
        v_label := v_lift_name || ' 1RM ' || trim_scale(v_best)::text || ' → '
          || trim_scale(v_val)::text || 'kg';
      else
        v_title := '📈 예상 1RM 상승';
        v_label := v_lift_name || ' 예상 1RM ' || trim_scale(v_best)::text || ' → '
          || trim_scale(v_val)::text || 'kg (' || trim_scale(new.actual_weight)::text
          || 'kg × ' || new.actual_reps || '회'
          || case when new.actual_rpe between 6 and 10 then ' @RPE ' || trim_scale(new.actual_rpe)::text else '' end
          || ')';
      end if;
      perform public.notify(new.athlete_id, 'record', 'athlete', v_title, v_label, 'perf', null);
      if v_coach is not null and v_coach <> new.athlete_id then
        perform public.notify(v_coach, 'record', 'coach',
          case when v_kind = 'actual' then '🎉 ' || public.profile_name(new.athlete_id) || '님 신기록'
               else '📈 ' || public.profile_name(new.athlete_id) || '님 예상 1RM 상승' end,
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
