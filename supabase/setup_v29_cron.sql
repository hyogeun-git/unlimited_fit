-- v29 예약 실행: 매일 새벽 3시(한국)에 영상 정리 함수 부르기
--  ⚠ 아래 '여기에_CRON_SECRET' 을 Edge Function 비밀값(CRON_SECRET)과 똑같이 바꿔서 실행하세요.
--  ⚠ 이 파일은 setup_all.sql 에 넣지 않아요 (비밀값이 들어가서). Edge Function 배포 후 한 번만 실행.
create extension if not exists pg_cron;
create extension if not exists pg_net;

select cron.unschedule('video-retention-daily')
where exists (select 1 from cron.job where jobname = 'video-retention-daily');

select cron.schedule(
  'video-retention-daily',
  '0 18 * * *',  -- UTC 18시 = 한국 새벽 3시
  $$
  select net.http_post(
    url := 'https://coajlbcgkzitikpyssry.supabase.co/functions/v1/video-retention',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-secret', '여기에_CRON_SECRET'),
    body := '{}'::jsonb,
    timeout_milliseconds := 120000
  );
  $$
);

-- 잘 등록됐는지 확인
select jobname, schedule, active from cron.job where jobname = 'video-retention-daily';
