-- v36: 프로그램 운동 지표 추가/삭제 (+/−)
--  program_exercises.metrics: 코치가 켠 추가 지표와 값, 숨긴 기본 칸
--    예) {"on": ["rir", "tempo"], "off": ["pct"], "rir": 2, "tempo": "3-1-1-0"}
--    추가 지표: rir 남은 횟수 · tempo 템포 · format AMRAP/EMOM/For Time · time_sec 시간 · rounds 라운드
--               distance_m 거리 · calories 칼로리 · height_cm 높이
--  exercise_notes.results: 애슬릿이 적은 종목 결과 (라운드·시간·거리·칼로리·높이)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.program_exercises add column if not exists metrics jsonb not null default '{}'::jsonb;
alter table public.program_exercises drop constraint if exists program_exercises_metrics_check;
alter table public.program_exercises add constraint program_exercises_metrics_check
  check (jsonb_typeof(metrics) = 'object' and length(metrics::text) <= 2000);

alter table public.exercise_notes add column if not exists results jsonb;
alter table public.exercise_notes drop constraint if exists exercise_notes_results_check;
alter table public.exercise_notes add constraint exercise_notes_results_check
  check (results is null or (jsonb_typeof(results) = 'object' and length(results::text) <= 1000));

notify pgrst, 'reload schema';
