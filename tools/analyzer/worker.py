"""언리미티드 핏 영상 분석 워커 (효근님 PC에서 실행)

하는 일: Supabase 에서 '분석 대기' 요청을 하나씩 가져와 → 영상 내려받기 → 분석 → 결과 올리기
실행: run_worker.ps1 (처음 한 번 config.json 만들기)

⚠ service_role 키는 이 PC의 config.json 에만 두세요. 앱 코드나 깃허브에 절대 올리지 마세요.
"""
from __future__ import annotations

import json
import os
import sys
import tempfile
import time
import traceback

import requests

from analyze import analyze

HERE = os.path.dirname(os.path.abspath(__file__))
CFG = json.load(open(os.path.join(HERE, 'config.json'), encoding='utf-8'))
URL = CFG['supabase_url'].rstrip('/')
KEY = CFG['service_role_key']
# 새 형식 secret 키(sb_secret_...)는 apikey 헤더만, 예전 JWT 키(eyJ...)는 둘 다
H = {'apikey': KEY} if KEY.startswith('sb_') else {'apikey': KEY, 'Authorization': f'Bearer {KEY}'}
POLL_SEC = int(CFG.get('poll_seconds', 10))


def rpc(name: str, body: dict | None = None):
    r = requests.post(f'{URL}/rest/v1/rpc/{name}', headers={**H, 'Content-Type': 'application/json'},
                      json=body or {}, timeout=60)
    r.raise_for_status()
    return r.json() if r.text else None


def download(bucket: str, path: str, dest: str):
    with requests.get(f'{URL}/storage/v1/object/{bucket}/{path}', headers=H, stream=True, timeout=300) as r:
        r.raise_for_status()
        with open(dest, 'wb') as f:
            for chunk in r.iter_content(1 << 20):
                f.write(chunk)


def upload_json(bucket: str, path: str, data: dict):
    body = json.dumps(data, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
    r = requests.post(f'{URL}/storage/v1/object/{bucket}/{path}',
                      headers={**H, 'Content-Type': 'application/json', 'x-upsert': 'true'},
                      data=body, timeout=120)
    r.raise_for_status()


def summary_of(res) -> dict:
    reps = res.reps
    s = {'reps': reps, 'warnings': res.warnings, 'has_pose': any(f['kp'] for f in res.frames),
         'scale': res.scale, 'accuracy': res.accuracy, 'breakdown': res.breakdown, 'consistency': res.consistency}
    if reps:
        s['best_mcv'] = max(r['mcv'] for r in reps)
        s['avg_mcv'] = round(sum(r['mcv'] for r in reps) / len(reps), 3)
        s['max_dev_cm'] = max(r['dev_cm'] for r in reps)
        s['loss_pct'] = reps[0].get('loss_pct')
    return s


def handle(job: dict):
    jid, vid = job['id'], job['video_id']
    t0 = time.time()
    print(f'▶ 분석 시작 {vid}')
    with tempfile.TemporaryDirectory() as tmp:
        src = os.path.join(tmp, 'video' + os.path.splitext(job['storage_path'])[1])
        download('workout-videos', job['storage_path'], src)
        res = analyze(src, job['bar_x'], job['bar_y'], job.get('bar_t_ms') or 0,
                      job.get('plate_m') or 0.45, bool(job.get('want_pose', True)),
                      log=lambda m: print('   ', m),
                      bar_r=job.get('bar_r'), pose_model=CFG.get('pose_model'),
                      exercise=job.get('exercise'), camera=job.get('camera'),
                      track=job.get('track'), scale_mode=job.get('scale'), height_cm=job.get('height_cm'))
    path = f'{vid}/analysis.json'
    upload_json('video-analyses', path, res.to_json())
    rpc('finish_video_analysis', {'p_id': jid, 'p_ok': True, 'p_data_path': path,
                                  'p_summary': summary_of(res), 'p_error': None})
    print(f'✅ 완료 {vid} (렙 {len(res.reps)}개, {time.time() - t0:.0f}초)')


def main():
    print('언리미티드 핏 영상 분석 워커 시작 (끄려면 Ctrl+C)')
    try:
        from analyze import device_info
        print('분석 장치:', device_info())
    except Exception:
        pass
    while True:
        try:
            jobs = rpc('claim_video_analysis') or []
        except Exception as e:  # 네트워크 등
            print('⚠ 요청 확인 실패:', e)
            time.sleep(POLL_SEC)
            continue
        if not jobs:
            time.sleep(POLL_SEC)
            continue
        job = jobs[0]
        try:
            handle(job)
        except Exception as e:
            traceback.print_exc()
            msg = str(e) or e.__class__.__name__
            try:
                rpc('finish_video_analysis', {'p_id': job['id'], 'p_ok': False, 'p_data_path': None,
                                              'p_summary': None, 'p_error': msg})
            except Exception:
                pass
            print(f'❌ 실패 {job["video_id"]}: {msg}')


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        print('\n워커 종료')
        sys.exit(0)
