"""언리미티드 핏 영상 분석: 관절 스켈레톤 + 바벨 경로·속도

입력: 영상 파일, 원판 가운데 위치(화면 비율 0~1), 그 순간(ms), 원판 지름(m)
출력: 프레임별 좌표 + 렙별 속도 (앱이 영상 위에 겹쳐 그림)

좌표는 모두 원본 영상 크기 기준 비율(0~1)이라 어떤 화면 크기에서도 그대로 씀.
바 추적: 사용자가 고른 원판의 무늬(템플릿)를 앞뒤로 따라감.
        처음 무늬와 최근 무늬를 같이 비교해서 옆 원판·랙으로 옮겨가지 않음.
스켈레톤: ultralytics YOLO Pose (설치돼 있으면). 없으면 바 분석만.
"""
from __future__ import annotations

import json
import math
import sys
from dataclasses import dataclass, field

import cv2
import numpy as np

# 렙으로 셀 최소 이동 거리 (m): 랙에서 빼거나 자세 잡는 작은 움직임은 빼려고
MIN_ROM = {'squat': 0.20, 'deadlift': 0.20, 'bench': 0.10, 'barbell': 0.12, 'dumbbell': 0.12,
           'kettlebell': 0.15, 'bodyweight': 0.15, 'machine': 0.10, 'pullup': 0.20, 'pullup_w': 0.20,
           'dip': 0.12, 'dip_w': 0.12, 'db_bench': 0.12, 'db_press': 0.15, 'db_row': 0.12,
           'db_curl': 0.15, 'other': 0.10}

# 처리 속도용: 긴 변을 이 크기로 줄여서 계산 (결과는 비율이라 영향 없음)
WORK_SIZE = 720
POSE_MODEL = 'yolo11m-pose.pt'  # 처음 실행 때 자동으로 내려받아요 (n보다 느리지만 훨씬 정확)


@dataclass
class Result:
    fps: float
    width: int
    height: int
    frames: list = field(default_factory=list)   # [{t, bar:[x,y]|None, kp:[[x,y,c]...]|None}]
    m_per_px: float | None = None                 # 원본 픽셀 1개 = 몇 m
    plate_px: float | None = None                 # 원판 반지름 (원본 픽셀)
    reps: list = field(default_factory=list)
    warnings: list = field(default_factory=list)
    side_view: bool = True                        # 옆모습이면 관절 각도 표시
    lying: bool = False                           # 누운 자세(벤치 등) → 팔꿈치 각도
    exercise: str | None = None                   # squat / bench / deadlift / pullup ... / other
    camera: str | None = None                     # side / diagonal / front / head
    track: str | None = None                      # plate / dumbbell / body
    scale: str = 'plate'                          # 실제 쓴 속도 기준: plate / height / relative
    accuracy: str = 'side'                        # side(측면 각도 정확) / front(좌우 대칭 정확) / ref(참고용)
    joint: str | None = None                      # 관절 자동 추적일 때 고른 관절 (wrist / head ...)
    setup: list = field(default_factory=list)     # 렙에서 뺀 준비 동작 구간 [{t0, t1}]
    breakdown: dict | None = None                 # 동작이 가장 크게 무너진 렙·지점
    consistency: int | None = None                # 렙 일관성 점수 (0~100)

    def to_json(self) -> dict:
        return {
            'v': 1,
            'fps': round(self.fps, 3),
            'width': self.width,
            'height': self.height,
            'm_per_px': self.m_per_px,
            'plate_r': round(self.plate_px / max(self.width, self.height), 4) if self.plate_px else None,
            'frames': self.frames,
            'reps': self.reps,
            'warnings': self.warnings,
            'side_view': self.side_view,
            'lying': self.lying,
            'exercise': self.exercise,
            'camera': self.camera,
            'track': self.track,
            'joint': self.joint,
            'setup': self.setup,
            'scale': self.scale,
            'accuracy': self.accuracy,
            'breakdown': self.breakdown,
            'consistency': self.consistency,
        }


# ───────────────────────── 바벨 추적 ─────────────────────────

def _find_plate(gray: np.ndarray, cx: float, cy: float, guess_r: float):
    """(cx, cy) 근처에서 원판(원) 찾기 → (x, y, r) 또는 None"""
    h, w = gray.shape
    search = int(guess_r * 2.2)
    x0, y0 = max(0, int(cx - search)), max(0, int(cy - search))
    x1, y1 = min(w, int(cx + search)), min(h, int(cy + search))
    roi = cv2.medianBlur(gray[y0:y1, x0:x1], 5)
    if roi.size == 0:
        return None
    circles = cv2.HoughCircles(
        roi, cv2.HOUGH_GRADIENT, dp=1.2, minDist=guess_r,
        param1=100, param2=28,
        minRadius=int(guess_r * 0.45), maxRadius=int(guess_r * 1.8))
    if circles is None:
        return None
    best, best_d = None, 1e9
    for x, y, r in circles[0]:
        d = math.hypot(x + x0 - cx, y + y0 - cy)
        if d < best_d and d < guess_r * 0.9:
            best, best_d = (x + x0, y + y0, r), d
    return best


def _patch(gray, x, y, hx, hy):
    h, w = gray.shape
    x0, y0, x1, y1 = int(round(x)) - hx, int(round(y)) - hy, int(round(x)) + hx + 1, int(round(y)) + hy + 1
    if x0 < 0 or y0 < 0 or x1 > w or y1 > h:
        return None
    return gray[y0:y1, x0:x1].astype(np.float32)


def _match(gray, anchors, cur, px, py, hx, hy, rx, ry):
    """(px,py) 주변 (±rx, ±ry) 안에서 원판 무늬와 가장 닮은 곳 → (x, y, 처음무늬점수)
    anchors: 처음 무늬를 여러 각도로 돌린 것들 (원판이 슬리브에서 돌아도 찾게)
    cur: 최근 무늬 (조명·흐림 변화 따라감)"""
    h, w = gray.shape
    x0, y0 = max(0, int(px - rx - hx)), max(0, int(py - ry - hy))
    x1, y1 = min(w, int(px + rx + hx + 1)), min(h, int(py + ry + hy + 1))
    roi = gray[y0:y1, x0:x1]
    if roi.shape[0] <= 2 * hy + 1 or roi.shape[1] <= 2 * hx + 1:
        return None
    am = None
    for t in anchors:
        m = cv2.matchTemplate(roi, t, cv2.TM_CCOEFF_NORMED)
        am = m if am is None else np.maximum(am, m)
    acc = am if cur is None else 0.5 * am + 0.5 * cv2.matchTemplate(roi, cur, cv2.TM_CCOEFF_NORMED)
    _, _, _, (mx, my) = cv2.minMaxLoc(acc)
    # 한 픽셀보다 촘촘하게 (포물선 보정)
    fx, fy = float(mx), float(my)
    if 0 < mx < acc.shape[1] - 1:
        l, c, r = acc[my, mx - 1], acc[my, mx], acc[my, mx + 1]
        d = l - 2 * c + r
        if d < 0:
            fx += 0.5 * (l - r) / d
    if 0 < my < acc.shape[0] - 1:
        u, c, dn = acc[my - 1, mx], acc[my, mx], acc[my + 1, mx]
        d = u - 2 * c + dn
        if d < 0:
            fy += 0.5 * (u - dn) / d
    return x0 + fx + hx, y0 + fy + hy, float(am[my, mx])


def _rotated_anchors(gray, x, y, r, hx, hy):
    """처음 원판 무늬를 30°씩 돌린 템플릿 12개"""
    big = _patch(gray, x, y, int(r), int(r))
    if big is None:
        p = _patch(gray, x, y, hx, hy)
        return [p] if p is not None else []
    c = (big.shape[1] / 2 - 0.5, big.shape[0] / 2 - 0.5)
    out = []
    for ang in range(0, 360, 30):
        M = cv2.getRotationMatrix2D(c, ang, 1.0)
        rot = cv2.warpAffine(big, M, (big.shape[1], big.shape[0]))
        cy, cx = big.shape[0] // 2, big.shape[1] // 2
        out.append(rot[cy - hy:cy + hy + 1, cx - hx:cx + hx + 1].copy())
    return out


def _track_dir(frames_gray, start, seed, r, step, max_dx, max_dy):
    """start 에서 한 방향(step=+1 앞, -1 뒤)으로 원판 무늬를 따라감
    max_dx, max_dy: 한 프레임에 바가 움직일 수 있는 최대 픽셀 (사람이 드는 바벨 속도 한계)
    → 잠깐 놓쳐도 옆에 있는 비슷한 원판·기계로 튀지 않음"""
    n = len(frames_gray)
    # 원판 안쪽 정사각형만 (원 안에 꼭 들어가는 크기: 뒤 배경·몸이 섞이지 않게)
    hx = hy = max(5, int(r * 0.68))
    out = {}
    g0 = frames_gray[start].astype(np.float32)
    anchors = _rotated_anchors(g0, seed[0], seed[1], r, hx, hy)
    cur = _patch(g0, seed[0], seed[1], hx, hy)
    if not anchors or cur is None:
        return out, 0
    x, y = seed
    vx = vy = 0.0
    miss = 0
    lost_total = 0
    i = start + step
    while 0 <= i < n:
        g = frames_gray[i].astype(np.float32)
        k = miss + 1
        px, py = x + vx * k, y + vy * k
        rx = min(max_dx * k + 3, r * 0.8)
        ry = min(max_dy * k + 3, r * 3)
        m = _match(g, anchors, cur, px, py, hx, hy, rx, ry)
        need = 0.4 if miss == 0 else 0.55  # 놓친 뒤 다시 잡을 땐 더 확실할 때만
        if m is None or m[2] < need or abs(m[0] - x) > max_dx * k + 3 or abs(m[1] - y) > max_dy * k + 3:
            miss += 1
            lost_total += 1
            vx *= 0.8
            vy *= 0.8
            if miss > 45:  # 1.5초 넘게 못 찾으면 그 방향은 그만
                break
            i += step
            continue
        nx, ny, sc = m
        nvx, nvy = (nx - x) / k, (ny - y) / k
        vx, vy = 0.6 * nvx + 0.4 * vx, 0.6 * nvy + 0.4 * vy
        vx = float(np.clip(vx, -max_dx, max_dx))
        vy = float(np.clip(vy, -max_dy, max_dy))
        x, y = nx, ny
        miss = 0
        out[i] = (x, y)
        if sc > 0.6:
            p = _patch(g, x, y, hx, hy)
            if p is not None:
                cur = 0.85 * cur + 0.15 * p  # 조명·각도 변화를 조금씩 따라감
        i += step
    return out, lost_total


def _drop_outliers(pts: list, r: float, max_dx: float, max_dy: float, free: bool = False):
    """앞뒤와 안 맞게 튄 점 지우기 (옆으로 갑자기 이동, 말이 안 되는 속도)
    free: 덤벨·손처럼 옆으로도 크게 움직이는 지점이면 '옆으로 튐' 검사는 안 함"""
    n = len(pts)
    xs = np.array([p[0] if p else np.nan for p in pts])
    ys = np.array([p[1] if p else np.nan for p in pts])
    out = list(pts)
    for i in range(n):
        if pts[i] is None or free:
            continue
        lo, hi = max(0, i - 7), min(n, i + 8)
        mx = np.nanmedian(xs[lo:hi])
        if abs(xs[i] - mx) > r * 0.35:
            out[i] = None
    # 이웃과의 차이가 속도 한계를 넘으면 지움
    last = None
    for i in range(n):
        if out[i] is None:
            continue
        if last is not None:
            k = i - last
            if abs(out[i][0] - out[last][0]) > max_dx * k * 1.5 + 4 or abs(out[i][1] - out[last][1]) > max_dy * k * 1.5 + 4:
                out[i] = None
                continue
        last = i
    return out


def track_bar(frames_gray: list, start: int, seed_xy: tuple, r: float, warnings: list,
              fps: float = 30.0, plate_m: float = 0.45, free: bool = False):
    """원판 무늬(템플릿)를 앞뒤로 따라가서 프레임별 바 위치 → [ (x,y) | None ] (작업 크기 좌표)
    주변에 다른 원판이 많아도, 처음 고른 원판의 무늬와 비교해서 다른 원판으로 옮겨가지 않음"""
    n = len(frames_gray)
    px_per_m = 2 * r / plate_m
    max_dy = 3.5 * px_per_m / fps   # 위아래는 빠름 (3.5 m/s 까지: 스내치 수준)
    # 옆에서 볼 때 바는 앞뒤로 거의 안 움직임 (1 m/s 까지). 지점(덤벨·손)은 옆으로도 빠름
    max_dx = max_dy if free else 1.0 * px_per_m / fps
    out = [None] * n
    out[start] = (float(seed_xy[0]), float(seed_xy[1]))
    fwd, _ = _track_dir(frames_gray, start, seed_xy, r, +1, max_dx, max_dy)
    bwd, _ = _track_dir(frames_gray, start, seed_xy, r, -1, max_dx, max_dy)
    for d in (fwd, bwd):
        for i, p in d.items():
            out[i] = p
    out = _drop_outliers(out, r, max_dx, max_dy, free=free)
    got = sum(p is not None for p in out)
    if got < n * 0.85:
        warnings.append('중간에 원판을 놓쳤어요. 원판이 가려지지 않게 옆에서 찍어 주세요.')
    return out


# ───────────────────────── 속도·렙 ─────────────────────────

def _smooth(a: np.ndarray, win: int) -> np.ndarray:
    """빈 값(NaN)은 이어 붙이고, 이동 평균으로 흔들림 줄이기"""
    a = a.astype(float).copy()
    idx = np.arange(len(a))
    ok = ~np.isnan(a)
    if ok.sum() < 2:
        return a
    a[~ok] = np.interp(idx[~ok], idx[ok], a[ok])
    win = max(1, win | 1)
    pad = win // 2
    k = np.ones(win) / win
    return np.convolve(np.pad(a, pad, mode='edge'), k, mode='valid')


def find_reps(t: np.ndarray, x_m: np.ndarray, y_m: np.ndarray, fps: float, min_rom: float = 0.12,
              unit_per_m: float = 1.0, rel: bool = False):
    """올라가는 구간(=렙의 동심성 구간) 찾기. y_m 은 위쪽이 +
    단위: 보통 m. 상대 속도 모드(rel)면 '영상 높이 = 1' 단위이고, 기준값은 unit_per_m 으로 환산"""
    win = max(3, int(round(fps * 0.1)))
    ys = _smooth(y_m, win)
    xs = _smooth(x_m, win)
    v = np.gradient(ys, t)
    up = v > 0.02 * unit_per_m
    min_rom = min_rom * unit_per_m
    reps = []
    i, n = 0, len(t)
    while i < n:
        if not up[i]:
            i += 1
            continue
        j = i
        while j + 1 < n and (up[j + 1] or (j + 2 < n and up[j + 2])):  # 1프레임 끊김은 이어 봄
            j += 1
        dur = t[j] - t[i]
        rom = ys[j] - ys[i]
        if dur >= 0.15 and rom >= min_rom:
            seg = slice(i, j + 1)
            vs = v[seg]
            dev = xs[seg] - xs[i]
            reps.append({
                'n': len(reps) + 1,
                't0': round(float(t[i]), 3),
                't1': round(float(t[j]), 3),
                'mcv': round(float(rom / dur), 4),          # 평균 속도 (m/s, 상대 모드는 영상높이/s)
                'pcv': round(float(vs.max()), 4),           # 최고 속도
                'rom': round(float(rom), 4),                # 이동 거리
                'dev_cm': round(float(np.abs(dev).max() * (100 if not rel else 100 / max(rom, 1e-6))), 1),
                # ↑ 앞뒤 흔들림 최대 (cm). 상대 모드면 이동 거리 대비 %
                'dur': round(float(dur), 2),
                **({'rel': True} if rel else {}),
            })
        i = j + 1
    _set_loss(reps)
    return reps


def _set_loss(reps: list):
    """속도 감소율: 가장 빠른 렙 대비 마지막 렙 (첫 렙이 덜 된 렙이어도 이상한 값 안 나오게)"""
    top = max((r['mcv'] for r in reps), default=0)
    for r in reps:
        r.pop('loss_pct', None)
    if len(reps) >= 2 and top > 0:
        loss = max(0.0, (top - reps[-1]['mcv']) / top * 100)
        for r in reps:
            r['loss_pct'] = round(float(loss), 1)


def select_working_reps(reps: list):
    """영상 전체에서 찾은 '올라가는 움직임' 중 진짜 세트의 렙만 고르기
    운동 전후의 준비 동작(덤벨 들어 올리기, 랙에서 빼기, 자세 잡기, 내려놓기)은 뺌
      1) 쉬는 시간이 길게 끊기는 곳으로 묶음을 나누고 렙이 가장 많은 묶음을 세트로 봄
      2) 세트의 앞뒤 끝에서 이동 거리·시간이 다른 렙들과 많이 다른 움직임은 준비 동작으로 봄
    → (진짜 렙들, 뺀 구간들[{t0, t1}])"""
    if len(reps) < 3:
        return reps, []
    starts = np.array([r['t0'] for r in reps])
    med_int = float(np.median(np.diff(starts)))
    gap_th = max(2.5, 2.5 * med_int)
    groups, cur = [], [reps[0]]
    for a, b in zip(reps, reps[1:]):
        if b['t0'] - a['t1'] > gap_th:
            groups.append(cur)
            cur = []
        cur.append(b)
    groups.append(cur)
    main = max(groups, key=lambda g: (len(g), sum(r['rom'] for r in g)))
    if len(main) < 2:
        return reps, []  # 한 번씩 따로 든 영상(싱글 여러 번)은 그대로
    med_rom = float(np.median([r['rom'] for r in main]))
    med_dur = float(np.median([r['dur'] for r in main]))

    def odd(r):
        return r['rom'] > 1.45 * med_rom or r['rom'] < 0.45 * med_rom or r['dur'] > 2.2 * med_dur

    keep = list(main)
    while len(keep) > 2 and odd(keep[0]):
        keep.pop(0)
    while len(keep) > 2 and odd(keep[-1]):
        keep.pop()
    keep = [r for r in keep if r['rom'] >= 0.45 * med_rom]  # 가운데의 아주 짧은 움직임(반동 등)
    kept_ids = {id(r) for r in keep}
    setup = [{'t0': r['t0'], 't1': r['t1']} for r in reps if id(r) not in kept_ids]
    for i, r in enumerate(keep):
        r['n'] = i + 1
    _set_loss(keep)
    return keep, setup


# ───────────────────────── 스켈레톤 ─────────────────────────

_GPU = False


def device_info() -> str:
    """분석에 쓰는 장치 (워커 시작 때 표시)"""
    try:
        import torch  # noqa: WPS433
        if torch.cuda.is_available():
            return f'GPU ({torch.cuda.get_device_name(0)})'
        return 'CPU (GPU를 쓰려면 setup_gpu.ps1 실행)'
    except Exception:
        return 'CPU'


def _load_pose(name: str | None = None):
    global _GPU
    try:
        from ultralytics import YOLO  # noqa: WPS433
        import torch  # noqa: WPS433
        _GPU = torch.cuda.is_available()
    except Exception:
        return None
    try:
        return YOLO(name or POSE_MODEL)
    except Exception:
        return None


def _iou(a, b):
    x0, y0 = max(a[0], b[0]), max(a[1], b[1])
    x1, y1 = min(a[2], b[2]), min(a[3], b[3])
    inter = max(0.0, x1 - x0) * max(0.0, y1 - y0)
    ua = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter
    return inter / ua if ua > 0 else 0.0


def _box_dist(bx, p):
    """점 p 에서 박스까지 거리 (안에 있으면 0)"""
    dx = max(bx[0] - p[0], 0.0, p[0] - bx[2])
    dy = max(bx[1] - p[1], 0.0, p[1] - bx[3])
    return math.hypot(dx, dy)


# 누워서 하는 운동(벤치프레스 등)은 영상을 90° 돌려서 "서 있는 사람"처럼 만들면 훨씬 잘 잡힘
#  모드: 0 = 그대로, 1 = 시계 방향 90°, 2 = 반시계 방향 90°
_ROT = {1: cv2.ROTATE_90_CLOCKWISE, 2: cv2.ROTATE_90_COUNTERCLOCKWISE}


def _unrotate(xy: np.ndarray, mode: int, w: int, h: int) -> np.ndarray:
    """돌린 영상의 좌표 → 원래 영상 좌표 (xy: (..., 2))"""
    if mode == 0:
        return xy
    out = np.empty_like(xy)
    if mode == 1:   # 시계 방향: (x', y') = (h-1-y, x)
        out[..., 0] = xy[..., 1]
        out[..., 1] = h - 1 - xy[..., 0]
    else:           # 반시계 방향: (x', y') = (y, w-1-x)
        out[..., 0] = w - 1 - xy[..., 1]
        out[..., 1] = xy[..., 0]
    return out


def _infer(model, frame, mode: int):
    """사람들의 관절 (사람, 17, 3)과 박스 (사람, 4) — 원래 영상 좌표"""
    h, w = frame.shape[:2]
    img = frame if mode == 0 else cv2.rotate(frame, _ROT[mode])
    res = model(img, verbose=False, imgsz=960, conf=0.15,  # 원판에 가려진 사람도 잡게 낮춤
                device=0 if _GPU else 'cpu', half=_GPU)[0]  # GPU면 반정밀도로 더 빠르게
    if res.keypoints is None or len(res.keypoints) == 0 or res.boxes is None:
        return None, None
    kps = res.keypoints.data.cpu().numpy().astype(float)
    boxes = res.boxes.xyxy.cpu().numpy().astype(float)
    if mode:
        kps[..., :2] = _unrotate(kps[..., :2], mode, w, h)
        c = _unrotate(boxes.reshape(-1, 2, 2), mode, w, h)
        boxes = np.concatenate([c.min(axis=1), c.max(axis=1)], axis=1)
    return kps, boxes


def _near(kps, boxes, ref, near_px):
    if ref is None or not near_px or kps is None:
        return kps, boxes
    keep = [j for j, bx in enumerate(boxes) if _box_dist(bx, ref) <= near_px]
    if not keep:
        return None, None
    return kps[keep], boxes[keep]


def choose_rotation(model, frames_bgr: list, bar_pts: list, near_px, log=print, modes=(0, 1, 2)) -> int:
    """몇 장면을 세 방향으로 돌려 보고, 바 근처 사람의 관절 신뢰도가 가장 높은 방향 고르기"""
    n = len(frames_bgr)
    idx = sorted(set(int(i) for i in np.linspace(0, n - 1, min(8, n))))
    if len(modes) == 1:
        return modes[0]
    best, best_score = modes[0], -1.0
    scores = {}
    for mode in modes:
        tot = 0.0
        for i in idx:
            kps, boxes = _near(*_infer(model, frames_bgr[i], mode), bar_pts[i], near_px)
            if kps is not None and len(kps):
                tot += float(kps[:, :, 2].mean(axis=1).max())
        scores[mode] = tot / len(idx)
        # 그대로(0)를 조금 우대: 확실히 나을 때만 돌림
        if scores[mode] > best_score + (0.05 if mode else 0):
            best, best_score = mode, scores[mode]
    log(f'스켈레톤 방향 점수 {", ".join(f"{k}:{v:.2f}" for k, v in scores.items())} → {best}')
    return best


def pose_frames(model, frames_bgr: list, bar_pts: list, every: int = 1, near_px: float | None = None,
                mode: int = 0):
    """프레임별 관절 17개 [x,y,conf] (작업 크기 좌표)
    사람 고르기: 처음엔 바에 가장 가까운 사람, 그다음부턴 직전 프레임의 그 사람(박스 겹침)을 계속 따라감
    바에서 near_px 보다 멀리 있는 사람(뒤에 지나가는 사람 등)은 아예 고르지 않음 → 잘못 그리느니 안 그림"""
    n = len(frames_bgr)
    raw = [None] * n
    prev_box = None
    for i in range(0, n, every):
        kps, boxes = _infer(model, frames_bgr[i], mode)
        ref = bar_pts[i]
        kps, boxes = _near(kps, boxes, ref, near_px)
        if kps is None or not len(kps):
            continue
        pick = 0
        if len(kps) > 1:
            pick = -1
            if prev_box is not None:
                ious = [_iou(prev_box, bx) for bx in boxes]
                if max(ious) > 0.2:
                    pick = int(np.argmax(ious))
            if pick < 0:
                if ref is not None:
                    d = [_box_dist(bx, ref) - (bx[2] - bx[0]) * (bx[3] - bx[1]) * 1e-6 for bx in boxes]  # 같으면 큰 사람
                    pick = int(np.argmin(d))
                else:
                    pick = int(np.argmax([(bx[2] - bx[0]) * (bx[3] - bx[1]) for bx in boxes]))
        prev_box = boxes[pick]
        raw[i] = kps[pick]
    return _smooth_kp(raw)


def _smooth_kp(raw: list, win: int = 2, min_conf: float = 0.3):
    """관절 떨림 줄이기: 앞뒤 win 프레임을 신뢰도로 가중 평균 (빈 프레임은 앞뒤로 메움)"""
    n = len(raw)
    out = [None] * n
    for i in range(n):
        acc = np.zeros((17, 3))
        wsum = np.zeros(17)
        have = False
        for j in range(max(0, i - win), min(n, i + win + 1)):
            k = raw[j]
            if k is None:
                continue
            have = True
            wgt = np.where(k[:, 2] >= min_conf, k[:, 2], 0.0) * (1.0 if j == i else 0.6)
            acc[:, 0] += k[:, 0] * wgt
            acc[:, 1] += k[:, 1] * wgt
            acc[:, 2] += k[:, 2]
            wsum += wgt
        if not have:
            continue
        cnt = sum(1 for j in range(max(0, i - win), min(n, i + win + 1)) if raw[j] is not None)
        k = np.zeros((17, 3))
        ok = wsum > 0
        k[ok, 0] = acc[ok, 0] / wsum[ok]
        k[ok, 1] = acc[ok, 1] / wsum[ok]
        k[:, 2] = np.where(ok, acc[:, 2] / cnt, 0.0)
        out[i] = k
    last = None
    for i in range(n):
        if out[i] is None:
            out[i] = last
        else:
            last = out[i]
    return out


# ───────────────────────── 가려진 관절 유추 (옆모습 전용) ─────────────────────────
#  옆에서 찍으면 몸이 거의 한 평면에서 움직여서, 뼈 길이·손-바 관계로 가려진 관절을 계산할 수 있음
#  유추한 관절은 inferred=True 로 표시 → 앱에서 점선으로 그림
_VIS = 0.5
_CHAINS = {  # (시작, 가운데, 끝)
    'legs': [(11, 13, 15), (12, 14, 16)],   # 엉덩이-무릎-발목
    'arms': [(5, 7, 9), (6, 8, 10)],        # 어깨-팔꿈치-손목
}


def _two_bone(a, c, l1, l2, sign):
    """a, c 를 잇는 두 뼈(l1, l2)의 가운데 관절. sign: 어느 쪽으로 굽는지 (외적 부호)"""
    d = c - a
    L = float(np.hypot(*d))
    if L < 1e-6:
        return None
    if L >= l1 + l2:  # 쭉 펴진 상태
        return a + d * (l1 / (l1 + l2))
    x = (l1 * l1 - l2 * l2 + L * L) / (2 * L)
    h = math.sqrt(max(l1 * l1 - x * x, 0.0))
    u = d / L
    nrm = np.array([-u[1], u[0]])
    m1, m2 = a + u * x + nrm * h, a + u * x - nrm * h
    s1 = np.sign(d[0] * (m1 - a)[1] - d[1] * (m1 - a)[0])
    return m1 if s1 == sign else m2


def infer_hidden(kps: list, bar_pts: list, fps: float, hand_bar: bool = False, legs: bool = True):
    n = len(kps)
    out = [None if k is None else k.copy() for k in kps]
    inf = [None if k is None else np.zeros(17, bool) for k in kps]
    vis = lambda i, j: out[i] is not None and out[i][j, 2] >= _VIS  # noqa: E731

    # ① 잠깐 가려진 관절: 앞뒤로 보이는 프레임 사이를 이어 붙임 (0.5초까지)
    gap_max = max(2, int(fps * 0.5))
    for j in range(5, 17):
        i = 0
        while i < n:
            if out[i] is None or vis(i, j):
                i += 1
                continue
            s0 = i - 1
            e = i
            while e < n and out[e] is not None and not vis(e, j):
                e += 1
            if s0 >= 0 and e < n and vis(s0, j) and vis(e, j) and e - s0 - 1 <= gap_max:
                for q in range(s0 + 1, e):
                    w = (q - s0) / (e - s0)
                    out[q][j, :2] = out[s0][j, :2] * (1 - w) + out[e][j, :2] * w
                    out[q][j, 2] = _VIS + 0.1
                    inf[q][j] = True
            i = e

    # ② 손목은 바를 잡고 있음: 보일 때의 손목-바 간격을 그대로 써서 채움 (벤치·데드리프트)
    if hand_bar:
        for j in (9, 10):
            offs = [out[i][j, :2] - bar_pts[i] for i in range(n)
                    if bar_pts[i] is not None and vis(i, j) and not inf[i][j]]
            off = np.median(np.array(offs), axis=0) if len(offs) >= 5 else None
            if off is None:
                continue
            for i in range(n):
                if out[i] is not None and bar_pts[i] is not None and not vis(i, j):
                    out[i][j, :2] = bar_pts[i] + off
                    out[i][j, 2] = _VIS + 0.1
                    inf[i][j] = True

    # ③ 가운데 관절(무릎·팔꿈치): 뼈 길이 + 굽는 방향으로 계산
    chains = _CHAINS['arms'] + (_CHAINS['legs'] if legs else [])
    for a, b, c in chains:
        l1s, l2s, signs = [], [], []
        for i in range(n):
            if out[i] is not None and all(vis(i, q) and not inf[i][q] for q in (a, b, c)):
                A, B, C = out[i][a, :2], out[i][b, :2], out[i][c, :2]
                l1s.append(np.hypot(*(B - A)))
                l2s.append(np.hypot(*(C - B)))
                d = C - A
                signs.append(np.sign(d[0] * (B - A)[1] - d[1] * (B - A)[0]))
        if len(l1s) < 5:
            continue  # 뼈 길이를 잴 장면이 부족하면 유추 안 함
        l1, l2 = float(np.median(l1s)), float(np.median(l2s))
        sign = 1.0 if sum(signs) >= 0 else -1.0
        for i in range(n):
            if out[i] is None or vis(i, b) or not (vis(i, a) and vis(i, c)):
                continue
            m = _two_bone(out[i][a, :2], out[i][c, :2], l1, l2, sign)
            if m is not None:
                out[i][b, :2] = m
                out[i][b, 2] = _VIS + 0.1
                inf[i][b] = True
    return out, inf


# ───────────────────────── 원판을 놓친 구간 메우기 ─────────────────────────
def fill_gaps_with_wrist(bar: list, kps: list, fps: float, max_gap_s: float = 1.5, max_dist: float | None = None):
    """원판(지점)을 잠깐 놓친 구간을 손목 움직임으로 메움 (손은 바를 잡고 있으니 같이 움직임)
    구간 앞뒤에서 '원판 - 손목' 간격을 재서, 그 간격을 이어 가며 손목 위치에 더함
    → (메운 바 위치들, 메운 프레임 표시, 메운 시간(초))"""
    n = len(bar)
    out = list(bar)
    filled = [False] * n
    if not kps or all(k is None for k in kps):
        return out, filled, 0.0
    # 원판에 더 가까운 쪽 손목 고르기
    best, best_d = None, 1e18
    for j in (9, 10):
        ds = [math.hypot(bar[i][0] - kps[i][j, 0], bar[i][1] - kps[i][j, 1]) for i in range(n)
              if bar[i] is not None and kps[i] is not None and kps[i][j, 2] >= 0.5]
        if len(ds) >= 10 and np.median(ds) < best_d:
            best, best_d = j, float(np.median(ds))
    # 손목이 원판(지점)과 같이 움직이는 경우만 (예: 풀업에서 머리를 찍었으면 손은 바에 고정이라 안 맞음)
    if best is None or (max_dist is not None and best_d > max_dist):
        return out, filled, 0.0

    def wr(i):
        k = kps[i] if i < len(kps) else None
        return None if k is None or k[best, 2] < 0.4 else np.array(k[best, :2], dtype=float)

    max_gap = int(fps * max_gap_s)
    i = 0
    while i < n:
        if bar[i] is not None:
            i += 1
            continue
        s0 = i - 1
        e = i
        while e < n and bar[e] is None:
            e += 1
        if e - i <= max_gap:
            offs = []
            for b in (s0, e):
                if 0 <= b < n and bar[b] is not None and wr(b) is not None:
                    offs.append((b, np.array(bar[b], dtype=float) - wr(b)))
            if offs:
                for q in range(i, e):
                    w = wr(q)
                    if w is None:
                        continue
                    if len(offs) == 2:
                        u = (q - offs[0][0]) / (offs[1][0] - offs[0][0])
                        off = offs[0][1] * (1 - u) + offs[1][1] * u
                    else:
                        off = offs[0][1]
                    p = w + off
                    out[q] = (float(p[0]), float(p[1]))
                    filled[q] = True
        i = e
    return out, filled, sum(filled) / fps


# ───────────────────────── 자동: 더 잘 따라간 쪽 고르기 ─────────────────────────
def track_quality(pts: list) -> float:
    """따라간 결과가 얼마나 믿을 만한지 0~1
    = 위치가 있는 프레임 비율 × (갑자기 튀는 정도가 적을수록 1)"""
    if not pts:
        return 0.0
    ys = np.array([p[1] if p else np.nan for p in pts], dtype=float)
    ok = ~np.isnan(ys)
    if ok.sum() < 10:
        return 0.0
    coverage = float(ok.mean())
    v = ys[ok]
    span = float(np.percentile(v, 95) - np.percentile(v, 5))
    if span <= 1e-6:
        return 0.0  # 거의 안 움직임 → 움직이는 걸 못 잡은 것
    jumps = np.abs(np.diff(v))
    jump = float(np.percentile(jumps, 99)) / span  # 한 프레임에 움직임 범위의 몇 배씩 튀는지
    return round(coverage * max(0.0, 1 - jump / 0.5), 3)


# ───────────────────────── 관절 자동 추적 ─────────────────────────
#  "가장 크게 움직이는 관절"을 따라감: 손목 · 팔꿈치 · 머리 · 어깨 · 엉덩이 · 무릎
_JOINT_CANDS = [('wrist', (9, 10)), ('elbow', (7, 8)), ('head', (0, 0)), ('shoulder', (5, 6)),
                ('hip', (11, 12)), ('knee', (13, 14))]


def joint_track(kps: list, min_conf: float = 0.4):
    """프레임별 관절 위치 [(x, y) | None] (작업 크기 좌표), 고른 관절 이름
    양쪽이 다 보이면(정면) 양쪽 평균, 아니면 영상 전체에서 더 잘 보이는 쪽"""
    n = len(kps)
    best = (None, None, -1.0)
    for name, (l, r) in _JOINT_CANDS:
        cl = np.mean([k[l, 2] for k in kps if k is not None] or [0])
        cr = np.mean([k[r, 2] for k in kps if k is not None] or [0])
        both = l != r and min(cl, cr) >= 0.5
        side = l if cl >= cr else r
        pts = []
        for k in kps:
            if k is None:
                pts.append(None)
            elif both and k[l, 2] >= min_conf and k[r, 2] >= min_conf:
                pts.append(((k[l, 0] + k[r, 0]) / 2, (k[l, 1] + k[r, 1]) / 2))
            elif k[side, 2] >= min_conf:
                pts.append((float(k[side, 0]), float(k[side, 1])))
            else:
                pts.append(None)
        ys = [p[1] for p in pts if p]
        if len(ys) < max(10, n * 0.5):
            continue
        span = float(np.percentile(ys, 95) - np.percentile(ys, 5))
        if span > best[2]:
            best = (pts, name, span)
    return best[0], best[1]


# ───────────────────────── 키로 자 만들기 ─────────────────────────
#  몸 마디 길이는 키에 비례 (Winter 인체 계측): 넓적다리 0.245, 정강이 0.246, 위팔 0.186, 아래팔 0.146, 몸통 0.288
_SEG_RATIO = [((11, 13), 0.245), ((12, 14), 0.245), ((13, 15), 0.246), ((14, 16), 0.246),
              ((5, 7), 0.186), ((6, 8), 0.186), ((7, 9), 0.146), ((8, 10), 0.146),
              ((5, 11), 0.288), ((6, 12), 0.288)]


def height_px_from_pose(kps: list) -> float | None:
    """스켈레톤 마디 길이로 '키가 화면에서 몇 픽셀인지' 추정 (작업 크기 픽셀)
    마디는 카메라 쪽으로 기울면 짧아 보여서, 영상 전체에서 긴 쪽(90%) 길이를 씀"""
    est = []
    for (a, b), ratio in _SEG_RATIO:
        ls = [math.hypot(k[a, 0] - k[b, 0], k[a, 1] - k[b, 1]) for k in kps
              if k is not None and k[a, 2] >= 0.5 and k[b, 2] >= 0.5]
        if len(ls) >= 5:
            est.append(float(np.percentile(ls, 90)) / ratio)
    if len(est) < 2:
        return None
    return float(np.median(est))


# ───────────────────────── 렙 일관성 (동작이 무너진 지점) ─────────────────────────
#  렙마다 올라가는 구간을 0~100%로 맞춰 놓고, 모든 렙의 평균 동작과 비교
#  → 평균에서 가장 많이 벗어난 렙·지점 = 동작이 무너진 곳
_TOL = {'bar': 3.0, 'bar_rel': 6.0, 'angle': 8.0}  # 이만큼 벗어나면 "무너짐" (cm / ROM% / °)
_ANGLE_SETS = {
    'squat': ['knee', 'hip'], 'deadlift': ['hip', 'back'], 'bench': ['elbow'], 'db_bench': ['elbow'],
    'db_press': ['elbow'], 'dip': ['elbow'], 'dip_w': ['elbow'], 'pullup': ['elbow'], 'pullup_w': ['elbow'],
    'db_row': ['elbow'], 'db_curl': ['elbow'], 'other': ['knee', 'hip'],
    'barbell': ['knee', 'hip', 'elbow'], 'dumbbell': ['elbow'], 'kettlebell': ['hip', 'elbow'],
    'bodyweight': ['elbow'], 'machine': ['elbow'],
}


def _ang(a, b, c):
    v1, v2 = a[:2] - b[:2], c[:2] - b[:2]
    cs = float(np.dot(v1, v2) / (np.linalg.norm(v1) * np.linalg.norm(v2) + 1e-6))
    return math.degrees(math.acos(max(-1.0, min(1.0, cs))))


def joint_angle(k, name: str):
    """카메라 쪽(더 잘 보이는) 팔·다리의 각도. 못 구하면 None"""
    if k is None:
        return None
    left = k[11, 2] + k[13, 2] + k[15, 2] + k[5, 2] + k[7, 2] + k[9, 2]
    right = k[12, 2] + k[14, 2] + k[16, 2] + k[6, 2] + k[8, 2] + k[10, 2]
    sh, el, wr, hp, kn, an = (5, 7, 9, 11, 13, 15) if left >= right else (6, 8, 10, 12, 14, 16)
    need = {'knee': (hp, kn, an), 'hip': (sh, hp, kn), 'elbow': (sh, el, wr), 'back': (sh, hp)}[name]
    if any(k[j, 2] < 0.5 for j in need):
        return None
    if name == 'back':  # 몸통이 바닥과 이루는 각 (0 = 수평, 90 = 서 있음)
        dx, dy = abs(k[sh, 0] - k[hp, 0]), k[hp, 1] - k[sh, 1]
        return math.degrees(math.atan2(dy, dx))
    return _ang(k[need[0]], k[need[1]], k[need[2]])


def rep_consistency(reps: list, t: np.ndarray, bar_x: np.ndarray, bar_y: np.ndarray, kps: list,
                    exercise: str | None, rel: bool, use_angles: bool):
    """렙마다 평균 동작에서 얼마나 벗어났는지 + 가장 크게 무너진 곳
    bar_x, bar_y: 프레임별 바 위치 (m, 상대 모드면 영상높이 단위). 렙 dict 에 결과를 채움"""
    if len(reps) < 3:
        return None, None
    P = np.linspace(0, 1, 21)
    names = _ANGLE_SETS.get(exercise or 'other', ['knee', 'hip']) if use_angles else []
    curves = []  # 렙별 {metric: 21칸 값}
    for r in reps:
        idx = np.where((t >= r['t0']) & (t <= r['t1']))[0]
        if len(idx) < 4:
            curves.append(None)
            continue
        tt = (t[idx] - t[idx[0]]) / max(t[idx[-1]] - t[idx[0]], 1e-6)
        c = {}
        xs = bar_x[idx] - bar_x[idx[0]]
        ok = ~np.isnan(xs)
        if ok.sum() >= 4:
            v = np.interp(P, tt[ok], xs[ok])
            c['bar'] = v * 100 if not rel else v / max(r['rom'], 1e-6) * 100  # cm 또는 ROM%
        for nm in names:
            vals = [joint_angle(kps[i], nm) if i < len(kps) else None for i in idx]
            ok2 = [j for j, a in enumerate(vals) if a is not None]
            if len(ok2) >= 4:
                c[nm] = np.interp(P, tt[ok2], [vals[j] for j in ok2])
        curves.append(c)
    metrics = sorted({m for c in curves if c for m in c})
    usable = [m for m in metrics if sum(1 for c in curves if c and m in c) >= 3]
    if not usable:
        return None, None
    worst_all, scores = None, []
    for ri, (r, c) in enumerate(zip(reps, curves)):
        if not c:
            continue
        best = None
        rms_norm = []
        for m in usable:
            if m not in c:
                continue
            # 나를 뺀 나머지 렙들의 평균과 비교 (무너진 렙이 평균을 끌어당기지 않게)
            others = [cc[m] for j, cc in enumerate(curves) if j != ri and cc and m in cc]
            if len(others) < 2:
                continue
            d = c[m] - np.mean(others, axis=0)
            tol = (_TOL['bar_rel'] if rel else _TOL['bar']) if m == 'bar' else _TOL['angle']
            rms = float(np.sqrt(np.mean(d ** 2)))
            rms_norm.append(rms / tol)
            if m == 'bar':
                r['dev_bar'] = round(rms, 1)
            else:
                r.setdefault('dev_ang', {})[m] = round(rms, 1)
            k = int(np.argmax(np.abs(d)))
            sc = abs(float(d[k])) / tol
            if best is None or sc > best['score']:
                best = {'metric': m, 'phase': round(float(P[k]), 2), 'delta': round(float(d[k]), 1),
                        'unit': ('%' if rel else 'cm') if m == 'bar' else 'deg',
                        't': round(float(r['t0'] + P[k] * (r['t1'] - r['t0'])), 3), 'score': round(sc, 2)}
        if best:
            r['worst'] = best
            scores.append(float(np.mean(rms_norm)) if rms_norm else 0.0)
            if worst_all is None or best['score'] > worst_all['score']:
                worst_all = dict(best, n=r['n'])
    consistency = int(round(100 * math.exp(-float(np.mean(scores))))) if scores else None
    if worst_all and worst_all['score'] < 1.0:
        worst_all = None  # 기준보다 작게 벗어났으면 "무너짐" 없음
    return worst_all, consistency


def side_view_score(kps: list, ww: int, hw: int):
    """옆모습 정도: 어깨 너비 / 몸통 길이 (옆에서 찍으면 어깨가 겹쳐 작아짐). 중앙값"""
    vals = []
    for k in kps:
        if k is None or min(k[5, 2], k[6, 2], k[11, 2], k[12, 2]) < 0.4:
            continue
        sw = math.hypot((k[5, 0] - k[6, 0]), (k[5, 1] - k[6, 1]))
        ms = ((k[5, 0] + k[6, 0]) / 2, (k[5, 1] + k[6, 1]) / 2)
        mh = ((k[11, 0] + k[12, 0]) / 2, (k[11, 1] + k[12, 1]) / 2)
        tl = math.hypot(ms[0] - mh[0], ms[1] - mh[1])
        if tl > 1:
            vals.append(sw / tl)
    return float(np.median(vals)) if vals else None


# ───────────────────────── 전체 ─────────────────────────

def analyze(path: str, bar_x: float, bar_y: float, bar_t_ms: int = 0,
            plate_m: float = 0.45, want_pose: bool = True, log=print,
            bar_r: float | None = None, pose_model: str | None = None,
            exercise: str | None = None, camera: str | None = None,
            track: str | None = None, scale_mode: str | None = None,
            height_cm: float | None = None) -> Result:
    """bar_r: 원판 세로 반지름 (영상 높이 대비 비율). 사용자가 표시했으면 그대로 자로 씀"""
    cap = cv2.VideoCapture(path)
    if not cap.isOpened():
        raise RuntimeError('영상을 열 수 없어요.')
    fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    W = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    H = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    scale = WORK_SIZE / max(W, H) if max(W, H) > WORK_SIZE else 1.0
    frames_bgr, frames_gray, times = [], [], []
    while True:
        ok, f = cap.read()
        if not ok:
            break
        if scale != 1.0:
            f = cv2.resize(f, (int(W * scale), int(H * scale)), interpolation=cv2.INTER_AREA)
        frames_bgr.append(f)
        frames_gray.append(cv2.cvtColor(f, cv2.COLOR_BGR2GRAY))
        times.append(len(times) / fps)
        if len(times) > fps * 120:
            break  # 2분까지만
    cap.release()
    n = len(frames_gray)
    if n < 5:
        raise RuntimeError('영상이 너무 짧아요.')
    track = track or 'plate'
    scale_mode = scale_mode or ('plate' if track == 'plate' else 'relative')
    res = Result(fps=fps, width=W, height=H, exercise=exercise, camera=camera, track=track)
    log(f'프레임 {n}개, {W}x{H}, {fps:.1f}fps')

    # 바 추적
    start = min(n - 1, max(0, int(round(bar_t_ms / 1000 * fps))))
    hw, ww = frames_gray[0].shape
    seed = (bar_x * ww, bar_y * hw)
    if bar_r:
        r_work = float(bar_r) * hw
    else:
        found = _find_plate(frames_gray[start], seed[0], seed[1], max(hw, ww) * 0.07)
        if found:
            seed = (found[0], found[1])
            r_work = float(found[2])
        else:
            r_work = max(hw, ww) * 0.07
            res.warnings.append('원판 테두리를 찾지 못해 크기를 추정했어요. 속도 값이 덜 정확할 수 있어요.')
    # 원판이 아닌 것(덤벨·머리)은 지름을 모르니, 추적 한계 계산용으로만 약 20cm로 봄
    track_m = plate_m if track == 'plate' else 0.2  # point / dumbbell / body
    auto = track == 'auto'
    bar_point = None
    if auto:
        r_work = float(bar_r) * hw if bar_r else hw * 0.05
        if bar_r:  # 사용자가 지점을 찍었으면 그 지점도 후보
            bar_point = track_bar(frames_gray, start, seed, r_work, [], fps=fps, plate_m=0.2, free=True)
        bar = bar_point or [None] * n
    elif track == 'joint':
        r_work = hw * 0.05
        bar = [None] * n  # 스켈레톤을 구한 뒤에 채움
    else:
        bar = track_bar(frames_gray, start, seed, r_work, res.warnings, fps=fps, plate_m=track_m,
                        free=track != 'plate')
    tracked = sum(p is not None for p in bar)
    log(f'추적({track}) {tracked}/{n} 프레임, 표시한 원 반지름 {r_work:.1f}px')
    r_orig = r_work / scale
    res.plate_px = float(r_orig)

    # 스켈레톤: 켜고 끄기는 사용자 선택 (키 기준 자를 쓰면 표시 안 해도 내부적으로 씀)
    kps = [None] * n
    inferred = [None] * n
    # 원판·찍은 곳을 잠깐씩 놓쳤으면 손목으로 메우려고 스켈레톤도 돌림
    need_fill = track in ('plate', 'point') and tracked < n * 0.97
    need_pose = want_pose or scale_mode == 'height' or track in ('joint', 'auto') or need_fill
    if need_pose:
        model = _load_pose(pose_model)
        if model is None and auto:
            res.track = 'point' if bar_point else 'auto'
        if model is None:
            res.warnings.append('스켈레톤 분석 도구(ultralytics)가 없어 바 경로만 분석했어요.'
                                if track not in ('joint', 'auto') else
                                '스켈레톤 분석 도구(ultralytics)가 없어 관절을 따라갈 수 없어요.')
        else:
            # 스켈레톤을 보여 주지 않고 자만 만들 땐 4프레임마다만 (빠르게)
            every = (2 if fps > 40 else 1) if (want_pose or track in ('joint', 'auto') or need_fill) else 4
            refs = [np.array(p) if p else None for p in bar]
            # 누울 수 있는 종목은 영상을 돌려 보며 방향 고르기 (벤치, 덤벨 프레스 등)
            modes = {'bench': (1, 2), 'db_bench': (1, 2), 'dumbbell': (0, 1, 2), 'barbell': (0, 1, 2),
                     'machine': (0, 1, 2), 'other': (0, 1, 2)}.get(exercise or 'other', (0,))
            mode = choose_rotation(model, frames_bgr, refs, r_work * 3, log, modes)
            res.lying = mode != 0
            kps = pose_frames(model, frames_bgr, refs, every,
                              near_px=None if track == 'joint' or (auto and not bar_point) else r_work * 3,
                              mode=mode)
            if auto:
                jb, jname = joint_track(kps)
                qj = track_quality(jb) if jb else 0.0
                qp = track_quality(bar_point) if bar_point else 0.0
                # 비슷하면 사용자가 찍은 지점을 존중, 관절이 확실히 나으면 관절
                if jb and qj > qp + 0.05:
                    bar, res.track, res.joint = jb, 'joint', jname
                elif bar_point:
                    bar, res.track = bar_point, 'point'
                tracked = sum(p is not None for p in bar)
                log(f'자동 선택: 관절({jname}) {qj:.2f} vs 지점 {qp:.2f} → {res.track}')
            elif track == 'joint':
                jb, jname = joint_track(kps)
                if jb:
                    bar = jb
                    res.joint = jname
                    tracked = sum(p is not None for p in bar)
                    log(f'관절 자동 추적: {jname} ({tracked}/{n} 프레임)')
                else:
                    res.warnings.append('몸이 잘 안 보여 움직이는 관절을 찾지 못했어요. "움직이는 지점"으로 직접 찍어 주세요.')
            sv = side_view_score(kps, ww, hw)
            log(f'스켈레톤 완료 (옆모습 지수 {sv if sv is None else round(sv, 2)})')
            # 정확도 표시: 완전 측면 → 관절 각도 정확 / 완전 정면 → 좌우 대칭 정확 / 그 외 → 참고용
            if camera == 'side':
                res.accuracy = 'side' if (sv is None or sv <= 0.6) else 'ref'
                if res.accuracy == 'ref':
                    res.warnings.append('옆모습이 아닌 것 같아요. 정확히 옆에서 찍으면 관절 각도가 더 정확해요.')
            elif camera in ('front', 'back'):  # 정면·후면: 좌우 대칭이 정확
                res.accuracy = 'front' if (sv is None or sv >= 0.55) else 'ref'
                if res.accuracy == 'ref':
                    res.warnings.append('정면·후면이 아닌 것 같아요. 정확히 앞이나 뒤에서 찍으면 좌우 대칭 값이 더 정확해요.')
            elif camera is None:  # 예전 요청: 자동 판단
                res.accuracy = 'side' if (sv is None or sv < 0.45) else 'ref'
            else:
                res.accuracy = 'ref'
            res.side_view = res.accuracy == 'side'
            if res.side_view and want_pose:
                hand_bar = exercise in ('bench', 'deadlift') and track == 'plate'
                kps, inferred = infer_hidden(kps, refs, fps, hand_bar=hand_bar,
                                             legs=exercise not in ('bench', 'db_bench'))
                filled = sum(int(f.sum()) for f in inferred if f is not None)
                if filled:
                    log(f'가려진 관절 {filled}개 유추')

    # 원판(지점)을 놓친 구간: 손목 움직임으로 메움 (속도 자는 원판 그대로)
    bar_filled = [False] * n
    if need_fill and any(k is not None for k in kps):
        # 손목이 원판에서 멀면(다른 부위를 찍은 경우) 메우지 않음: 원판 지름의 3배까지만
        bar, bar_filled, secs = fill_gaps_with_wrist(bar, kps, fps, max_dist=r_work * 6)
        if secs > 0:
            tracked = sum(p is not None for p in bar)
            log(f'놓친 구간 {secs:.1f}초를 손목 움직임으로 메움')
            res.warnings = [w for w in res.warnings if not w.startswith('중간에 원판을 놓쳤어요')]
            res.warnings.append(f'원판을 놓친 구간 {secs:.1f}초는 손목 움직임으로 메웠어요.')
            if tracked < n * 0.85:
                res.warnings.append('중간에 원판을 놓쳤어요. 원판이 가려지지 않게 옆에서 찍어 주세요.')

    if auto and not any(bar):
        res.warnings.append('따라갈 곳을 찾지 못했어요. 영상에서 가장 크게 움직이는 곳을 찍고 다시 분석해 주세요.')

    # 속도 자 정하기
    m_per_px = None
    if scale_mode == 'plate' and track == 'plate' and r_orig > 0:
        m_per_px = plate_m / (2 * r_orig)
        res.scale = 'plate'
    elif scale_mode == 'height':
        hp = height_px_from_pose(kps)
        if not height_cm:
            res.warnings.append('선수 키 정보가 없어 상대 속도로 분석했어요. 신체 정보에 키를 적으면 m/s로 볼 수 있어요.')
        elif hp is None:
            res.warnings.append('몸이 잘 안 보여 키로 거리를 잴 수 없었어요. 상대 속도로 분석했어요.')
        else:
            m_per_px = (height_cm / 100) / (hp / scale)
            res.scale = 'height'
            log(f'키 기준 자: 화면 속 키 {hp / scale:.0f}px → {m_per_px * 1000:.2f}mm/px')
    if m_per_px is None:
        res.scale = 'relative'
    res.m_per_px = round(m_per_px, 6) if m_per_px else None
    rel = m_per_px is None
    # 상대 모드 단위 = 영상 높이 1. 기준값 환산은 표시한 원 지름을 약 20cm로 보고 대략 맞춤
    unit = (1 / H) if rel else m_per_px
    unit_per_m = (2 * r_orig / 0.2) / H if rel else 1.0

    # 렙·속도
    t = np.array(times)
    xs = np.array([p[0] / scale if p else np.nan for p in bar]) * unit
    ys = -np.array([p[1] / scale if p else np.nan for p in bar]) * unit  # 위쪽이 +
    if tracked > fps * 0.5:
        valid = ~np.isnan(ys)
        first, last = np.argmax(valid), len(valid) - np.argmax(valid[::-1])
        res.reps = find_reps(t[first:last], xs[first:last], ys[first:last], fps,
                             MIN_ROM.get(exercise or 'other', 0.12), unit_per_m=unit_per_m, rel=rel)
        if rel and not res.reps:
            # 지점 크기로 짐작한 기준이 안 맞을 때: 영상에서 실제로 움직인 위아래 범위의 30%
            yy = ys[first:last][~np.isnan(ys[first:last])]
            if len(yy) > 5:
                span = float(np.percentile(yy, 95) - np.percentile(yy, 5))
                if span > 0:
                    res.reps = find_reps(t[first:last], xs[first:last], ys[first:last], fps,
                                         0.3 * span / max(unit_per_m, 1e-9), unit_per_m=unit_per_m, rel=rel)
        res.reps, res.setup = select_working_reps(res.reps)
        if res.setup:
            res.warnings.append(f'자세 잡는 움직임 {len(res.setup)}개는 렙에서 뺐어요.')
        log(f'렙 {len(res.reps)}개 ({res.scale}), 준비 동작 {len(res.setup)}개 제외')
    if not res.reps:
        res.warnings.append('렙을 찾지 못했어요. 추적한 곳이 위아래로 움직이는 장면이 잘 보이게 찍어 주세요.')

    # 렙 일관성: 평균 동작에서 가장 크게 벗어난 렙·지점
    br, cons = rep_consistency(res.reps, t, xs, ys, kps, exercise, rel, use_angles=res.accuracy == 'side')
    res.breakdown, res.consistency = br, cons
    if br:
        log(f'가장 크게 무너진 곳: {br["n"]}렙 {int(br["phase"] * 100)}% 지점 {br["metric"]} {br["delta"]}{br["unit"]}')
    if not want_pose:
        kps = [None] * n  # 자를 만들려고만 돌린 스켈레톤은 저장 안 함
        inferred = [None] * n

    # 결과 (원본 비율 좌표, 소수 4자리)
    for i in range(n):
        p = bar[i]
        k = kps[i]
        res.frames.append({
            't': round(times[i], 3),
            'bar': [round(float(p[0]) / ww, 4), round(float(p[1]) / hw, 4)] if p else None,
            **({'fill': 1} if bar_filled[i] else {}),
            'kp': [[round(float(a) / ww, 4), round(float(b) / hw, 4), round(float(c), 2)]
                   + ([1] if inferred[i] is not None and inferred[i][j] else [])
                   for j, (a, b, c) in enumerate(k)] if k is not None else None,
        })
    return res


if __name__ == '__main__':
    # 내 PC에서 바로 시험: python analyze.py 영상.mp4 0.52 0.61 [ms] [원판지름m]
    if len(sys.argv) < 4:
        print('사용법: python analyze.py 영상.mp4 원판X비율 원판Y비율 [시작ms] [원판지름m]')
        sys.exit(1)
    r = analyze(sys.argv[1], float(sys.argv[2]), float(sys.argv[3]),
                int(sys.argv[4]) if len(sys.argv) > 4 else 0,
                float(sys.argv[5]) if len(sys.argv) > 5 else 0.45)
    out = sys.argv[1] + '.analysis.json'
    json.dump(r.to_json(), open(out, 'w', encoding='utf-8'), ensure_ascii=False)
    print('저장:', out)
    for rep in r.reps:
        print(rep)
    for w in r.warnings:
        print('⚠', w)
