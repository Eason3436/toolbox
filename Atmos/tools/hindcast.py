#!/usr/bin/env python3
"""Atmos 階段 0：雷達外延短時降雨的回推驗證（hindcast）。

用中央氣象署公開 S3 的歷史雷達合成回波（O-A0059-001，每 10 分鐘一張，
history/Observation/<YYYYMMDDhhmm>compref_mosaic.xml），只用 HTTP Range
抓需要的那幾列（格點是固定 11 bytes 一格），在一個區域裡：

  1. 用 t-Δ 與 t 兩張圖做區塊比對，估計整區平均移動向量（格／10 分）
  2. 把 t 的回波沿向量平移，當作 t+10 … t+60 分的預報（純平移外延）
  3. 跟實際的 t+10 … t+60 觀測比：命中、漏報、誤報、CSI，
     以及「乾的點，60 分內會下雨」時，預估開始時間的誤差

基準線是「持續法」（未來都跟現在一樣）。只用標準函式庫。

用法：
  python3 -I hindcast.py --start 202612101400 --end 202612102040 \
      --lat 24.4 25.6 --lon 120.9 122.2 --out result.json
時間是台灣時間（檔名就是台灣時間）。
"""
import argparse
import concurrent.futures as cf
import datetime as dt
import json
import math
import sys
import time
import urllib.request

BASE = "https://cwaopendata.s3.ap-northeast-1.amazonaws.com/history/Observation/"
NX, NY = 921, 881
LON0, LAT0, RES = 115.0, 18.0, 0.0125
CELL = 11  # "-9.990E+02," 10 個字＋逗號
RAIN_DBZ = 25.0  # Z=200R^1.6 下約 1.3 mm/h；App 自訂門檻，不是官方定義


def fetch(url, rng=None):
    req = urllib.request.Request(url, headers={"User-Agent": "atmos-phase0"})
    if rng:
        req.add_header("Range", "bytes=%d-%d" % rng)
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return r.read()
        except OSError:
            if attempt == 4:
                raise
            time.sleep(1.5 * (attempt + 1))


def content_offset(url):
    head = fetch(url, (0, 4095)).decode("utf-8", "replace")
    i = head.index("<content>") + len("<content>")
    return len(head[:i].encode("utf-8"))


def load_frame(stamp, rows, cols, pool):
    url = BASE + stamp + "compref_mosaic.xml"
    off = content_offset(url)
    c0, c1 = cols

    def row(y):
        a = off + (y * NX + c0) * CELL
        b = off + (y * NX + c1) * CELL + CELL - 2  # 最後一格不含逗號
        txt = fetch(url, (a, b)).decode("ascii")
        return [float(v) for v in txt.split(",")]

    data = list(pool.map(row, range(rows[0], rows[1] + 1)))
    return data


def stamps(start, end):
    t = dt.datetime.strptime(start, "%Y%m%d%H%M")
    e = dt.datetime.strptime(end, "%Y%m%d%H%M")
    while t <= e:
        yield t.strftime("%Y%m%d%H%M")
        t += dt.timedelta(minutes=10)


def val(f, y, x):
    if 0 <= y < len(f) and 0 <= x < len(f[0]):
        v = f[y][x]
        # -999＝雷達範圍外或品管移除（缺值）；-99 文件寫「無效值」，但實測台灣陸地上
        # 大多數格點都是 -99，代表「沒有回波」，當成 0 dBZ（不下雨）
        if v <= -900:
            return None
        return v if v > -90 else 0.0
    return None


def motion(prev, cur, span=1, maxs=8):
    """在 prev→cur 之間找整數平移，回傳每 10 分鐘的 (dy, dx)。"""
    best = None
    H, W = len(cur), len(cur[0])
    for dy in range(-maxs, maxs + 1):
        for dx in range(-maxs, maxs + 1):
            s = n = 0
            for y in range(maxs, H - maxs, 2):
                for x in range(maxs, W - maxs, 2):
                    a = val(prev, y - dy, x - dx)
                    b = val(cur, y, x)
                    if a is None or b is None:
                        continue
                    a, b = max(a, 0.0), max(b, 0.0)
                    if a < 10 and b < 10:
                        continue
                    s += (a - b) ** 2
                    n += 1
            if n < 30:
                continue
            m = s / n
            if best is None or m < best[0]:
                best = (m, dy, dx)
    if best is None:
        return (0.0, 0.0)
    return (best[1] / span, best[2] / span)


def shifted(f, v, k, y, x):
    sy = y - v[0] * k
    sx = x - v[1] * k
    return val(f, int(round(sy)), int(round(sx)))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--start", required=True)
    p.add_argument("--end", required=True)
    p.add_argument("--lat", nargs=2, type=float, default=[24.4, 25.6])
    p.add_argument("--lon", nargs=2, type=float, default=[120.9, 122.2])
    p.add_argument("--span", type=int, default=3, help="估計移動用 t-span*10 分")
    p.add_argument("--out")
    a = p.parse_args()

    rows = (int((a.lat[0] - LAT0) / RES), int((a.lat[1] - LAT0) / RES))
    cols = (int((a.lon[0] - LON0) / RES), int((a.lon[1] - LON0) / RES))
    st = list(stamps(a.start, a.end))
    frames = {}
    nbytes = 0
    with cf.ThreadPoolExecutor(8) as pool:
        for s in st:
            try:
                frames[s] = load_frame(s, rows, cols, pool)
                nbytes += (rows[1] - rows[0] + 1) * ((cols[1] - cols[0] + 1) * CELL - 1)
            except Exception as e:  # 缺檔就跳過
                print("skip", s, e, file=sys.stderr)
    print("frames", len(frames), "bytes", nbytes, file=sys.stderr)

    leads = range(1, 7)
    tab = {k: {"adv": [0, 0, 0, 0], "per": [0, 0, 0, 0]} for k in leads}  # hit miss fa cn
    onset_err = []
    margin = 10
    vectors = []
    for i, s in enumerate(st):
        if i < a.span or i + 6 >= len(st):
            continue
        cur, prev = frames.get(s), frames.get(st[i - a.span])
        fut = [frames.get(st[i + k]) for k in leads]
        if cur is None or prev is None or any(f is None for f in fut):
            continue
        v = motion(prev, cur, span=a.span, maxs=6 * a.span)
        vectors.append((s, v))
        H, W = len(cur), len(cur[0])
        for y in range(margin, H - margin):
            for x in range(margin, W - margin):
                pred_first = obs_first = None
                for k in leads:
                    o = val(fut[k - 1], y, x)
                    pa = shifted(cur, v, k, y, x)
                    pp = val(cur, y, x)
                    if o is None or pa is None or pp is None:
                        continue
                    orain = o >= RAIN_DBZ
                    for name, pv in (("adv", pa), ("per", pp)):
                        prain = pv >= RAIN_DBZ
                        t = tab[k][name]
                        t[0 if prain and orain else 1 if orain else 2 if prain else 3] += 1
                    if pa >= RAIN_DBZ and pred_first is None:
                        pred_first = k
                    if orain and obs_first is None:
                        obs_first = k
                now = val(cur, y, x)
                if now is not None and now < RAIN_DBZ and obs_first is not None:
                    onset_err.append(None if pred_first is None else (pred_first - obs_first) * 10)

    out = {"frames": len(frames), "bytes_per_frame": nbytes // max(len(frames), 1),
           "threshold_dbz": RAIN_DBZ, "vectors": vectors, "leads": {}}
    for k in leads:
        out["leads"][k * 10] = {}
        for name in ("adv", "per"):
            h, m, f, c = tab[k][name]
            csi = h / (h + m + f) if h + m + f else None
            pod = h / (h + m) if h + m else None
            far = f / (h + f) if h + f else None
            out["leads"][k * 10][name] = {"hit": h, "miss": m, "false": f,
                                          "csi": csi, "pod": pod, "far": far}
    found = [e for e in onset_err if e is not None]
    out["onset"] = {
        "cases": len(onset_err),
        "predicted": len(found),
        "within_10min": sum(1 for e in found if abs(e) <= 10),
        "exact": sum(1 for e in found if e == 0),
        "mean_error_min": (sum(found) / len(found)) if found else None,
    }
    txt = json.dumps(out, ensure_ascii=False, indent=1)
    if a.out:
        open(a.out, "w").write(txt)
    print(txt)


if __name__ == "__main__":
    main()
