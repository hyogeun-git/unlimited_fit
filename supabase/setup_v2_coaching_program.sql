-- 언리미티드 핏 v2: 코치-애슬릿 연결 + 운동 프로그램 + 운동 기록
-- Supabase 대시보드 → SQL Editor → 새 쿼리(+)에 전체 붙여 넣고 Run
-- (setup.sql을 먼저 실행한 상태여야 해요. 여러 번 실행해도 괜찮아요)

-- ─────────────────────────────────────────────
-- 0) 프로필에 코치 정보 추가
-- ─────────────────────────────────────────────
alter table public.profiles add column if not exists coach_enabled boolean not null default false;
alter table public.profiles add column if not exists coach_bio text;

-- ─────────────────────────────────────────────
-- 1) 코칭 관계 (신청 → 수락)
-- ─────────────────────────────────────────────
create table if not exists public.coaching_links (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null references public.profiles (id) on delete cascade,
  athlete_id uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending', 'active', 'rejected', 'ended')),
  message text,
  is_public boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (coach_id, athlete_id),
  check (coach_id <> athlete_id)
);

alter table public.coaching_links enable row level security;

drop policy if exists "links: read own or public" on public.coaching_links;
create policy "links: read own or public" on public.coaching_links
  for select to authenticated
  using ((select auth.uid()) in (coach_id, athlete_id) or (is_public and status = 'active'));

drop policy if exists "links: athlete requests" on public.coaching_links;
create policy "links: athlete requests" on public.coaching_links
  for insert to authenticated
  with check (athlete_id = (select auth.uid()) and status = 'pending');

drop policy if exists "links: both sides update" on public.coaching_links;
create policy "links: both sides update" on public.coaching_links
  for update to authenticated
  using ((select auth.uid()) in (coach_id, athlete_id))
  with check ((select auth.uid()) in (coach_id, athlete_id));

drop policy if exists "links: both sides delete" on public.coaching_links;
create policy "links: both sides delete" on public.coaching_links
  for delete to authenticated
  using ((select auth.uid()) in (coach_id, athlete_id));

-- 애슬릿은 스스로 '수락(active)' 상태로 바꿀 수 없게 막기
create or replace function public.guard_coaching_link_status()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status is distinct from old.status
     and (select auth.uid()) is distinct from old.coach_id
     and new.status not in ('pending', 'ended') then
    raise exception '코치만 신청을 수락하거나 거절할 수 있어요.';
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists coaching_link_guard on public.coaching_links;
create trigger coaching_link_guard
  before update on public.coaching_links
  for each row execute procedure public.guard_coaching_link_status();

-- 현재 사용자가 이 애슬릿의 '수락된' 코치인지
create or replace function public.is_active_coach_of(p_athlete uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.coaching_links
    where coach_id = (select auth.uid())
      and athlete_id = p_athlete
      and status = 'active'
  );
$$;

-- ─────────────────────────────────────────────
-- 2) 프로그램 → 일차 → 종목
-- ─────────────────────────────────────────────
create table if not exists public.programs (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  athlete_id uuid not null references public.profiles (id) on delete cascade,
  title text not null,
  start_date date not null default current_date,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.program_days (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null references public.programs (id) on delete cascade,
  week int not null check (week >= 1),
  day int not null check (day between 1 and 7),
  title text,
  unique (program_id, week, day)
);

create table if not exists public.program_exercises (
  id uuid primary key default gen_random_uuid(),
  day_id uuid not null references public.program_days (id) on delete cascade,
  sort int not null default 0,
  name text not null,
  sets int,
  reps text,            -- "5", "8-10" 처럼 범위도 가능
  weight_kg numeric,
  percent_1rm numeric,  -- 1RM 대비 %
  rpe numeric,          -- 체감 강도
  rest_sec int,         -- 휴식 시간(초)
  memo text
);

-- 운동 요일 (1=월 … 7=일). 예) {1,3,5} = 월·수·금, 주 3일
alter table public.programs
  add column if not exists training_days int[] not null default '{1,2,3,4,5,6,7}';
alter table public.programs drop constraint if exists programs_training_days_check;
alter table public.programs add constraint programs_training_days_check
  check (training_days <@ array[1,2,3,4,5,6,7] and cardinality(training_days) between 1 and 7);

-- 운동 기록 (애슬릿이 세트 완료 체크)
create table if not exists public.workout_logs (
  id uuid primary key default gen_random_uuid(),
  exercise_id uuid not null references public.program_exercises (id) on delete cascade,
  athlete_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  set_no int not null,
  done boolean not null default true,
  actual_weight numeric,
  actual_reps int,
  updated_at timestamptz not null default now(),
  unique (exercise_id, set_no)
);

-- 권한 확인용 함수들
create or replace function public.can_read_program(p_program uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.programs
    where id = p_program and (select auth.uid()) in (coach_id, athlete_id)
  );
$$;

create or replace function public.can_edit_program(p_program uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.programs
    where id = p_program and coach_id = (select auth.uid())
  );
$$;

-- 현재 사용자가 이 프로그램을 받은 애슬릿인지
create or replace function public.is_program_athlete(p_program uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.programs
    where id = p_program and athlete_id = (select auth.uid())
  );
$$;

create or replace function public.program_of_day(p_day uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select program_id from public.program_days where id = p_day;
$$;

create or replace function public.program_of_exercise(p_ex uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select d.program_id
  from public.program_exercises e
  join public.program_days d on d.id = e.day_id
  where e.id = p_ex;
$$;

-- programs 보안 규칙
alter table public.programs enable row level security;

drop policy if exists "programs: read" on public.programs;
create policy "programs: read" on public.programs
  for select to authenticated
  using ((select auth.uid()) in (coach_id, athlete_id));

drop policy if exists "programs: coach insert" on public.programs;
create policy "programs: coach insert" on public.programs
  for insert to authenticated
  with check (coach_id = (select auth.uid()) and public.is_active_coach_of(athlete_id));

drop policy if exists "programs: coach update" on public.programs;
create policy "programs: coach update" on public.programs
  for update to authenticated
  using (coach_id = (select auth.uid()))
  with check (coach_id = (select auth.uid()));

drop policy if exists "programs: coach delete" on public.programs;
create policy "programs: coach delete" on public.programs
  for delete to authenticated
  using (coach_id = (select auth.uid()));

-- program_days 보안 규칙
alter table public.program_days enable row level security;

drop policy if exists "days: read" on public.program_days;
create policy "days: read" on public.program_days
  for select to authenticated
  using (public.can_read_program(program_id));

drop policy if exists "days: coach write" on public.program_days;
create policy "days: coach write" on public.program_days
  for all to authenticated
  using (public.can_edit_program(program_id))
  with check (public.can_edit_program(program_id));

-- program_exercises 보안 규칙
alter table public.program_exercises enable row level security;

drop policy if exists "exercises: read" on public.program_exercises;
create policy "exercises: read" on public.program_exercises
  for select to authenticated
  using (public.can_read_program(public.program_of_day(day_id)));

drop policy if exists "exercises: coach write" on public.program_exercises;
create policy "exercises: coach write" on public.program_exercises
  for all to authenticated
  using (public.can_edit_program(public.program_of_day(day_id)))
  with check (public.can_edit_program(public.program_of_day(day_id)));

-- workout_logs 보안 규칙
alter table public.workout_logs enable row level security;

drop policy if exists "logs: read" on public.workout_logs;
create policy "logs: read" on public.workout_logs
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or public.can_edit_program(public.program_of_exercise(exercise_id))
  );

drop policy if exists "logs: athlete write" on public.workout_logs;
create policy "logs: athlete write" on public.workout_logs
  for all to authenticated
  using (athlete_id = (select auth.uid()))
  with check (
    athlete_id = (select auth.uid())
    and public.is_program_athlete(public.program_of_exercise(exercise_id))
  );

-- 조회 속도용 인덱스
create index if not exists idx_links_coach on public.coaching_links (coach_id);
create index if not exists idx_links_athlete on public.coaching_links (athlete_id);
create index if not exists idx_programs_coach on public.programs (coach_id);
create index if not exists idx_programs_athlete on public.programs (athlete_id);
create index if not exists idx_days_program on public.program_days (program_id);
create index if not exists idx_ex_day on public.program_exercises (day_id);
create index if not exists idx_logs_ex on public.workout_logs (exercise_id);

notify pgrst, 'reload schema';
