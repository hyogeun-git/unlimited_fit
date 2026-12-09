// 언리미티드 핏 · 오래된 영상 자동 정리 (하루 한 번 예약 실행)
//  1) 정리 7일 전 안내 알림 (notify_video_expiry)
//  2) 보관 기간(90일) 지난 운동 영상 파일 + 분석 좌표 파일 삭제 (저장소 API)
//  3) DB에 "정리됨" 표시 (mark_videos_expired) — 기록·피드백·분석 요약은 남음
//
// 보호: 예약 실행이 보내는 x-cron-secret 헤더가 맞을 때만 동작 (함수 비밀값 CRON_SECRET)
import { createClient } from 'npm:@supabase/supabase-js@2';

type Row = { video_id: string; storage_path: string | null; analysis_path: string | null };

Deno.serve(async (req: Request) => {
  const secret = Deno.env.get('CRON_SECRET');
  if (!secret || req.headers.get('x-cron-secret') !== secret) {
    return new Response('forbidden', { status: 403 });
  }
  // 서버 관리자 키: Supabase가 자동으로 넣어 주는 값, 없으면 직접 넣은 비밀값 SERVICE_KEY
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SERVICE_KEY');
  if (!key) {
    return Response.json({ ok: false, error: 'SERVICE_KEY 비밀값을 넣어 주세요 (secret 키)' }, { status: 500 });
  }
  const db = createClient(Deno.env.get('SUPABASE_URL')!, key, { auth: { persistSession: false } });

  try {
    const { data: notified, error: nErr } = await db.rpc('notify_video_expiry');
    if (nErr) throw nErr;

    let expired = 0;
    for (let round = 0; round < 20; round++) {
      const { data, error } = await db.rpc('expired_video_files', { p_limit: 100 });
      if (error) throw error;
      const rows = (data ?? []) as Row[];
      if (rows.length === 0) break;

      const videos = rows.map((r) => r.storage_path).filter((p): p is string => !!p);
      const analyses = rows.map((r) => r.analysis_path).filter((p): p is string => !!p);
      if (videos.length) {
        const { error: e } = await db.storage.from('workout-videos').remove(videos);
        if (e) throw e;
      }
      if (analyses.length) {
        const { error: e } = await db.storage.from('video-analyses').remove(analyses);
        if (e) throw e;
      }
      const { error: mErr } = await db.rpc('mark_videos_expired', { p_ids: rows.map((r) => r.video_id) });
      if (mErr) throw mErr;
      expired += rows.length;
    }
    return Response.json({ ok: true, notified, expired });
  } catch (e) {
    console.error(e);
    return Response.json({ ok: false, error: String((e as Error)?.message ?? e) }, { status: 500 });
  }
});
