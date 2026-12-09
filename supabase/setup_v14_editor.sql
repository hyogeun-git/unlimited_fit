-- 언리미티드 핏 v14: 프로그램 편집기 업그레이드
--   1) 세트별 처방 (set_plan): [{"reps":"5","weight_kg":100,"percent_1rm":80,"rpe":8}, ...]
--   2) 슈퍼세트 (superset): 앞 종목과 묶음
--   3) 프로그램 템플릿 (코치 전용)
--   4) RPE 차이 계산에 세트별 목표 RPE 반영
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.program_exercises add column if not exists set_plan jsonb;
alter table public.program_exercises add column if not exists superset boolean not null default false;

do $$ begin
  alter table public.program_exercises add constraint program_exercises_set_plan_check
    check (set_plan is null or (jsonb_typeof(set_plan) = 'array' and jsonb_array_length(set_plan) between 1 and 30));
exception when duplicate_object then null; end $$;

-- ─────────────────────────────────────────────
-- 템플릿: 코치가 저장해 두고 다른 애슬릿에게 다시 쓰는 프로그램
--   data: {"days":[{"week":1,"day":1,"title":"하체","exercises":[...]}]}
-- ─────────────────────────────────────────────
create table if not exists public.program_templates (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  title text not null check (length(trim(title)) between 1 and 80),
  notes text check (length(notes) <= 1000),
  training_days int[] not null default '{1,3,5}',
  week_count int not null default 1 check (week_count between 1 and 52),
  data jsonb not null default '{"days":[]}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_templates_coach on public.program_templates (coach_id, updated_at desc);

alter table public.program_templates enable row level security;

drop policy if exists "templates: own all" on public.program_templates;
create policy "templates: own all" on public.program_templates
  for all to authenticated
  using (coach_id = (select auth.uid()))
  with check (coach_id = (select auth.uid()));

-- RPE 차이: 세트별 목표 RPE가 있으면 그걸로 (기존 함수 교체)
create or replace function public.athlete_rpe_gap(p_athlete uuid, p_days int default 7)
returns table (avg_gap numeric, sets int)
language sql stable security definer set search_path = '' as $$
  select round(avg(l.actual_rpe - coalesce((e.set_plan -> (l.set_no - 1) ->> 'rpe')::numeric, e.rpe)), 1),
         count(*)::int
  from public.workout_logs l
  join public.program_exercises e on e.id = l.exercise_id
  join public.program_days d on d.id = e.day_id
  join public.programs pr on pr.id = d.program_id
  where l.athlete_id = p_athlete
    and l.actual_rpe is not null and l.done
    and coalesce((e.set_plan -> (l.set_no - 1) ->> 'rpe')::numeric, e.rpe) is not null
    and (date_trunc('week', pr.start_date)::date + (d.week - 1) * 7 + (d.day - 1))
        between (now() at time zone 'Asia/Seoul')::date - (p_days - 1) and (now() at time zone 'Asia/Seoul')::date
    and (p_athlete = (select auth.uid()) or public.can_coach_view_athlete(p_athlete));
$$;

notify pgrst, 'reload schema';
