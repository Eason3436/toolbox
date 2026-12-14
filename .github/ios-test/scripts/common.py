"""共用小工具：路徑、JSON、時間、指令執行、階段計時。只用標準函式庫。"""
from __future__ import annotations

import datetime as _dt
import json
import os
import re
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent
FRAMEWORK = SCRIPTS.parent                     # .github/ios-test
ROOT = FRAMEWORK.parent.parent                 # repo 根目錄
TAIPEI = _dt.timezone(_dt.timedelta(hours=8), "Asia/Taipei")


def load_json(path, default=None):
    p = Path(path)
    if not p.exists():
        return default
    with p.open(encoding="utf-8") as f:
        return json.load(f)


def save_json(path, data):
    p = Path(path)
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_suffix(p.suffix + ".tmp")
    with tmp.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=False)
        f.write("\n")
    tmp.replace(p)


def device_config() -> dict:
    return load_json(FRAMEWORK / "device.json")


def app_configs() -> dict[str, dict]:
    """找出所有接入的 App：<App 資料夾>/ios-test.json。"""
    found = {}
    for cfg_path in sorted(ROOT.glob("*/ios-test.json")):
        cfg = load_json(cfg_path)
        cfg["_path"] = str(cfg_path.relative_to(ROOT))
        found[cfg["app"]] = cfg
    return found


def app_config(key: str) -> dict:
    cfgs = app_configs()
    if key not in cfgs:
        raise SystemExit(f"找不到 App 設定：{key}（已接入：{', '.join(cfgs) or '無'}）")
    return cfgs[key]


def now_iso() -> str:
    return _dt.datetime.now(_dt.timezone.utc).isoformat(timespec="seconds")


def taipei_now() -> str:
    return _dt.datetime.now(TAIPEI).strftime("%Y-%m-%d %H:%M")


def log(msg: str):
    print(msg, flush=True)


def gh_annotation(kind: str, msg: str):
    """GitHub Actions annotation（error/warning/notice）。不在 Actions 裡就只印出來。"""
    msg = msg.replace("%", "%25").replace("\r", "").replace("\n", "%0A")
    print(f"::{kind}::{msg}", flush=True)


def run(cmd, *, check=False, capture=True, timeout=None, env=None, cwd=None) -> subprocess.CompletedProcess:
    """跑一個指令並回傳結果（stdout/stderr 是文字）。"""
    merged = None
    if env:
        merged = dict(os.environ)
        merged.update(env)
    res = subprocess.run(cmd, capture_output=capture, text=True, timeout=timeout, env=merged, cwd=cwd)
    if check and res.returncode != 0:
        raise RuntimeError(f"指令失敗（{res.returncode}）：{' '.join(map(str, cmd))}\n{res.stdout}\n{res.stderr}")
    return res


def run_logged(cmd, log_path: Path, *, env=None, cwd=None, timeout=None, on_line=None) -> int:
    """跑長指令：每行加上相對秒數寫進 log，on_line(秒數, 行) 可即時處理（例如影片章節）。"""
    log_path = Path(log_path)
    log_path.parent.mkdir(parents=True, exist_ok=True)
    merged = dict(os.environ)
    if env:
        merged.update(env)
    start = time.monotonic()
    with log_path.open("a", encoding="utf-8", errors="replace") as out:
        out.write(f"$ {' '.join(map(str, cmd))}\n")
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                errors="replace", env=merged, cwd=cwd, bufsize=1)
        try:
            for line in proc.stdout:
                t = time.monotonic() - start
                out.write(f"[{t:9.2f}] {line}")
                if on_line:
                    on_line(t, line.rstrip("\n"))
            proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            proc.kill()
            out.write("[timeout] 指令逾時，已中止\n")
            return 124
    return proc.returncode


def strip_log_prefix(line: str) -> str:
    """去掉 run_logged 加的 [  12.34] 前綴。"""
    return re.sub(r"^\[\s*[\d.]+\]\s?", "", line)


class Timings:
    """各階段的開始時間與耗時，存在 out/timings.json，報告會讀。"""

    def __init__(self, out_dir: Path):
        self.path = Path(out_dir) / "timings.json"

    def _load(self):
        return load_json(self.path, [])

    def record(self, name, started_at, duration, status, detail=None):
        # 模擬器設定和編譯同時跑，兩個行程會同時寫：用檔案鎖
        import fcntl
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with open(self.path.with_suffix(".lock"), "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            data = [s for s in self._load() if s["name"] != name]
            data.append({"name": name, "started_at": started_at, "duration_s": round(duration, 1),
                         "status": status, "detail": detail})
            save_json(self.path, data)

    @contextmanager
    def stage(self, name):
        started = now_iso()
        t0 = time.monotonic()
        box = {"status": "passed", "detail": None}
        try:
            yield box
        except Exception as exc:  # 階段內未處理的錯誤也要留下紀錄
            box["status"] = "error"
            box["detail"] = f"{type(exc).__name__}: {exc}"
            self.record(name, started, time.monotonic() - t0, box["status"], box["detail"])
            raise
        self.record(name, started, time.monotonic() - t0, box["status"], box["detail"])


def status_path(out_dir, stage) -> Path:
    return Path(out_dir) / "status" / f"{stage}.json"


def write_status(out_dir, stage, data: dict):
    save_json(status_path(out_dir, stage), data)


def read_status(out_dir, stage, default=None):
    return load_json(status_path(out_dir, stage), default)


def glob_to_regex(pattern: str) -> re.Pattern:
    """支援 ** 的路徑 glob：`**/` 可以是零層或多層資料夾，`*` 不跨資料夾。"""
    i, out = 0, ""
    while i < len(pattern):
        c = pattern[i]
        if pattern.startswith("**/", i):
            out += "(?:.*/)?"
            i += 3
        elif pattern.startswith("**", i):
            out += ".*"
            i += 2
        elif c == "*":
            out += "[^/]*"
            i += 1
        elif c == "?":
            out += "[^/]"
            i += 1
        else:
            out += re.escape(c)
            i += 1
    return re.compile("^" + out + "$")


def match_any(path: str, patterns) -> bool:
    return any(glob_to_regex(p).match(path) for p in patterns or [])


def eprint(*a):
    print(*a, file=sys.stderr, flush=True)
