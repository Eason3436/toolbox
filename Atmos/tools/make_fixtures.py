#!/usr/bin/env python3
"""從中央氣象署公開資料抓樣本，裁成小檔放進 AtmosCore 測試的 Fixtures。

資料來源：中央氣象署開放資料（政府資料開放授權條款－第 1 版），
經由 CWA 公開 S3（cwaopendata）取得。裁切只刪減測站／鄉鎮數量，欄位與格式原樣保留。

用法：python3 -I make_fixtures.py <輸出資料夾>
"""
import json
import os
import sys
import time
import urllib.request

S3 = "https://cwaopendata.s3.ap-northeast-1.amazonaws.com/"


def get(path, rng=None):
    req = urllib.request.Request(S3 + path, headers={"User-Agent": "atmos-phase0"})
    if rng:
        req.add_header("Range", "bytes=%d-%d" % rng)
    for attempt in range(4):
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return r.read()
        except OSError:
            if attempt == 3:
                raise
            time.sleep(2 ** attempt)


def save(out, name, obj):
    with open(os.path.join(out, name), "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, indent=1)


def trim_stations(path, keep_ids, extra=2):
    d = json.loads(get(path))
    st = d["cwaopendata"]["dataset"]["Station"]
    picked = [s for s in st if s["StationId"] in keep_ids]
    # 另外挑幾個有缺值（-99）的測站，測缺值處理
    bad = [s for s in st if "-99" in json.dumps(s["WeatherElement" if "WeatherElement" in s else "RainfallElement"])]
    picked += [s for s in bad if s not in picked][:extra]
    d["cwaopendata"]["dataset"]["Station"] = picked
    return d


def trim_towns(path, names):
    d = json.loads(get(path))
    locs = d["cwaopendata"]["Dataset"]["Locations"]
    locs["Location"] = [l for l in locs["Location"] if l["LocationName"] in names]
    return d


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    # 局屬測站（有 UV、能見度）：臺北、基隆、板橋
    save(out, "O-A0003-001.json", trim_stations("Observation/O-A0003-001.json", {"466920", "466940", "466881"}))
    # 自動氣象站
    save(out, "O-A0001-001.json", trim_stations("Observation/O-A0001-001.json", {"C0A9C0", "C0AC70", "C0A980"}))
    # 自動雨量站
    save(out, "O-A0002-001.json", trim_stations("Observation/O-A0002-001.json", {"C0A9C0", "C0AC70", "466920", "C0A980"}))
    # 鄉鎮預報：臺北市 3 天（逐 1／3 小時）與 1 週（逐 12 小時）
    save(out, "F-D0047-061.json", trim_towns("Forecast/F-D0047-061.json", {"大安區", "信義區"}))
    save(out, "F-D0047-063.json", trim_towns("Forecast/F-D0047-063.json", {"大安區", "信義區"}))
    # 警特報（全檔，約 9 KB）
    save(out, "W-C0033-001.json", json.loads(get("Warning/W-C0033-001.json")))
    # 格點檔只留檔頭：測 content 起點與參數解析
    for name in ("Forecast/F-B0046-001.json", "Observation/O-B0045-001.json", "Observation/O-A0059-001.json"):
        head = get(name, (0, 1499)).decode("utf-8", "ignore")
        with open(os.path.join(out, os.path.basename(name).replace(".json", ".head.txt")), "w", encoding="utf-8") as f:
            f.write(head)


if __name__ == "__main__":
    main()
