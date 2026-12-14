"""xcodebuild：build-for-testing 一次，之後各輪 test-without-building；解析 log、分類失敗、必要時重試。

失敗分類：
  code         測試斷言失敗、App 當掉、編譯錯誤 → 要修程式或測試
  flaky        第一次失敗、重試通過 → 測試不穩定（報告標出來，不算通過也不算失敗）
  environment  模擬器開不了、test runner 連不上等 runner 問題 → 整輪自動重跑一次
"""
from __future__ import annotations

import re
import time
from pathlib import Path

from common import ROOT, gh_annotation, log, read_status, run_logged, strip_log_prefix, write_status

START_RE = re.compile(r"Test Case '-\[([\w.]+?)\.([\w]+) (\w+)\]' started")
END_RE = re.compile(r"Test Case '-\[([\w.]+?)\.([\w]+) (\w+)\]' (passed|failed|skipped) \(([\d.]+) seconds\)")
FAIL_RE = re.compile(r"^(.*?):(\d+): error: -\[([\w.]+?)\.([\w]+) (\w+)\] : (.*)$")
# Swift Testing（之後接入的 App 可能用）：✔ Test foo() passed after 0.1 seconds. / ✘ Test foo() failed after …
ST_END_RE = re.compile(r"^[✔✘] Test (?:\"(.+?)\"|(\S+?)) (passed|failed) after ([\d.]+) seconds")
ST_ISSUE_RE = re.compile(r"^✘ Test (?:\"(.+?)\"|(\S+?)) recorded an issue at (\S+?):(\d+):\d+: (.*)$")
EXECUTED_RE = re.compile(r"Executed (\d+) tests?, with (\d+) failures? \((\d+) unexpected\)")
MARK_RE = re.compile(r"TOOLBOX-MARK: (.*)$")
CRASH_RE = re.compile(r"crashed|Crash: |Test crashed with signal|Restarting after unexpected exit", re.I)

ENVIRONMENT_PATTERNS = [
    r"Failed to install or launch the test runner",
    r"Test runner never began executing tests",
    r"lost connection to the test manager service",
    r"Unable to boot (the )?(device|Simulator)",
    r"Simulator device failed to (boot|launch|install)",
    r"CoreSimulatorService connection (interrupted|became invalid)",
    r"Early unexpected exit, operation never finished bootstrapping",
    r"The test runner (encountered an error|exited with code|hung)",
    r"Timed out waiting for (the )?(simulator|device|automation session|AX)",
    r"Failed to (get|establish) (an )?automation session",
    r"No space left on device",
    r"Unable to find a destination matching",
    r"Mach error -308",
]
ENV_RE = re.compile("|".join(ENVIRONMENT_PATTERNS), re.I)


def parse_log(text: str) -> dict:
    """解析 xcodebuild 測試輸出。回傳 {tests: {id: {...}}, executed, environment_errors, crashes, marks}。"""
    tests: dict[str, dict] = {}
    current: dict[str, dict] = {}
    env_errors, crashes, marks = [], [], []
    executed = None
    for raw in text.splitlines():
        line = strip_log_prefix(raw)
        t_match = re.match(r"^\[\s*([\d.]+)\]", raw)
        t = float(t_match.group(1)) if t_match else None
        m = START_RE.search(line)
        if m:
            tid = f"{m.group(1)}/{m.group(2)}/{m.group(3)}"
            rec = tests.setdefault(tid, {"id": tid, "attempts": []})
            att = {"result": "running", "duration_s": None, "failures": [], "start_t": t, "end_t": None}
            rec["attempts"].append(att)
            current[tid] = att
            continue
        m = FAIL_RE.search(line)
        if m:
            tid = f"{m.group(3)}/{m.group(4)}/{m.group(5)}"
            att = current.get(tid)
            fail = {"file": _rel(m.group(1)), "line": int(m.group(2)), "message": m.group(6).strip()}
            if att is None:
                rec = tests.setdefault(tid, {"id": tid, "attempts": []})
                att = {"result": "failed", "duration_s": None, "failures": [], "start_t": t, "end_t": t}
                rec["attempts"].append(att)
                current[tid] = att
            att["failures"].append(fail)
            continue
        m = END_RE.search(line)
        if m:
            tid = f"{m.group(1)}/{m.group(2)}/{m.group(3)}"
            att = current.pop(tid, None)
            if att is None:
                att = {"failures": [], "start_t": None}
                tests.setdefault(tid, {"id": tid, "attempts": []})["attempts"].append(att)
            att.update(result=m.group(4), duration_s=float(m.group(5)), end_t=t)
            continue
        m = ST_ISSUE_RE.search(line)
        if m:
            name = m.group(1) or m.group(2)
            rec = tests.setdefault(f"swift-testing/{name}", {"id": f"swift-testing/{name}", "attempts": [
                {"result": "running", "duration_s": None, "failures": [], "start_t": t, "end_t": None}]})
            rec["attempts"][-1]["failures"].append({"file": _rel(m.group(3)), "line": int(m.group(4)),
                                                    "message": m.group(5)})
            continue
        m = ST_END_RE.search(line)
        if m:
            name = m.group(1) or m.group(2)
            rec = tests.setdefault(f"swift-testing/{name}", {"id": f"swift-testing/{name}", "attempts": [
                {"result": "running", "duration_s": None, "failures": [], "start_t": t, "end_t": None}]})
            rec["attempts"][-1].update(result=m.group(3), duration_s=float(m.group(4)), end_t=t)
            continue
        m = EXECUTED_RE.search(line)
        if m:
            executed = {"tests": int(m.group(1)), "failures": int(m.group(2))}
        m = MARK_RE.search(line)
        if m:
            marks.append({"t": t, "label": m.group(1).strip()})
        if ENV_RE.search(line):
            env_errors.append(line.strip()[:400])
        elif CRASH_RE.search(line) and "Test Case" not in line:
            crashes.append(line.strip()[:400])
    # 還在 running 的（例如 runner 中途掛掉）算失敗
    for att in current.values():
        if att["result"] == "running":
            att["result"] = "failed"
            att["failures"].append({"file": None, "line": None, "message": "測試沒有結束（runner 中斷或逾時）"})
    for rec in tests.values():
        rec.update(classify_test(rec))
    return {"tests": tests, "executed": executed, "environment_errors": _uniq(env_errors),
            "crashes": _uniq(crashes), "marks": marks}


def classify_test(rec: dict) -> dict:
    results = [a["result"] for a in rec["attempts"]]
    final = results[-1] if results else "failed"
    msgs = [f["message"] for a in rec["attempts"] for f in a["failures"]]
    if final == "passed" and "failed" in results:
        status, category = "flaky", "flaky"
    elif final == "passed":
        status, category = "passed", None
    elif final == "skipped":
        status, category = "skipped", None
    else:
        status = "failed"
        category = "environment" if msgs and all(ENV_RE.search(m) for m in msgs) else "code"
    dur = sum(a["duration_s"] or 0 for a in rec["attempts"])
    return {"status": status, "category": category, "duration_s": round(dur, 2),
            "retries": max(0, len(results) - 1)}


def totals(tests: dict) -> dict:
    out = {"total": 0, "passed": 0, "failed": 0, "skipped": 0, "flaky": 0}
    for rec in tests.values():
        out["total"] += 1
        out[rec["status"]] = out.get(rec["status"], 0) + 1
    return out


def _rel(path: str | None) -> str | None:
    if not path:
        return path
    p = str(path)
    root = str(ROOT) + "/"
    if p.startswith(root):
        return p[len(root):]
    m = re.search(r"/work/[^/]+/[^/]+/(.*)$", p)   # GitHub runner 的 checkout 路徑
    return m.group(1) if m else p


def _uniq(items):
    seen, out = set(), []
    for x in items:
        if x not in seen:
            seen.add(x)
            out.append(x)
    return out[:20]


# ---------- 執行 ----------

def xcode_base(cfg: dict, derived: Path) -> list[str]:
    return ["xcodebuild", "-project", cfg["project"], "-scheme", cfg["scheme"], "-derivedDataPath", str(derived)]


def build_for_testing(cfg: dict, out_dir: Path, derived: Path) -> dict:
    log_path = out_dir / "logs" / "build-for-testing.log"
    t0 = time.monotonic()
    cmd = xcode_base(cfg, derived)[:1] + ["build-for-testing"] + xcode_base(cfg, derived)[1:] + [
        # 通用模擬器目的地＋只編 arm64（runner 是 Apple 晶片），產物給 test-without-building 指定模擬器用
        "-destination", "generic/platform=iOS Simulator", "ARCHS=arm64", "ONLY_ACTIVE_ARCH=NO",
        "CODE_SIGNING_ALLOWED=NO", "COMPILER_INDEX_STORE_ENABLE=NO"]
    code = run_logged(cmd, log_path, cwd=ROOT / cfg["dir"], timeout=60 * 40)
    text = log_path.read_text(errors="replace")
    errors = _uniq([strip_log_prefix(l).strip() for l in text.splitlines() if " error: " in l or l.strip().startswith("error:")])
    env = [l for l in errors if ENV_RE.search(l)]
    status = {"stage": "build", "status": "passed" if code == 0 else "failed", "exit_code": code,
              "duration_s": round(time.monotonic() - t0, 1), "errors": errors[:40],
              "category": None if code == 0 else ("environment" if env and len(env) == len(errors) else "code"),
              "log": str(log_path.relative_to(out_dir))}
    write_status(out_dir, "build", status)
    if code != 0:
        gh_annotation("error", f"build-for-testing 失敗：{(errors or ['見 log'])[0]}")
    return status


def run_pass(cfg: dict, spec: dict, udid: str, out_dir: Path, derived: Path, *, recorder=None,
             simulator=None) -> dict:
    """跑一輪測試（unit / ui-<variant> / gesture）。環境錯誤時重開模擬器再跑一次。"""
    name = spec["name"]
    tests = spec["tests"]
    status = {"stage": name, "kind": spec["kind"], "variant": spec.get("variant"),
              "appearance": spec.get("appearance"), "content_size": spec.get("content_size"),
              "selected": tests, "attempts": []}
    if not tests:
        status.update(status="skipped", reason="這次分流沒有選到測試")
        write_status(out_dir, name, status)
        return status
    build = read_status(out_dir, "build", {})
    if build.get("status") != "passed":
        status.update(status="skipped", reason="編譯失敗，沒有可以測的產物")
        write_status(out_dir, name, status)
        return status
    if not udid:
        status.update(status="skipped", reason="模擬器沒有設定好（見 setup 狀態與 env.json）")
        write_status(out_dir, name, status)
        return status

    shots = out_dir / "screens" / (spec.get("variant") or name)
    shots.mkdir(parents=True, exist_ok=True)
    t_total = time.monotonic()
    for attempt in (1, 2):
        suffix = "" if attempt == 1 else "-rerun"
        log_path = out_dir / "logs" / f"{name}{suffix}.log"
        xcresult = out_dir / "xcresult" / f"{name}{suffix}.xcresult"
        cmd = ["xcodebuild", "test-without-building"] + xcode_base(cfg, derived)[1:] + [
            "-destination", f"id={udid}", "-resultBundlePath", str(xcresult),
            *[f"-only-testing:{t}" for t in tests], "CODE_SIGNING_ALLOWED=NO"]
        if spec["kind"] != "unit":
            # 單一測試最多重試一次：第一次失敗、第二次通過 → 報告標成 flaky
            cmd[2:2] = ["-retry-tests-on-failure", "-test-iterations", "2"]
        env = {"TEST_RUNNER_SCREENSHOT_DIR": str(shots), "TEST_RUNNER_TOOLBOX_VARIANT": spec.get("variant") or name}
        video = None
        if recorder is not None:
            video = out_dir / "videos" / f"{name}{suffix}.mp4"
            rec = recorder(udid, video).start()
        t0 = time.monotonic()
        code = run_logged(cmd, log_path, env=env, cwd=ROOT / cfg["dir"], timeout=60 * 60)
        video_offset = None
        if recorder is not None:
            video_offset = round(t0 - rec.started, 2)
            ok = rec.stop()
            if not ok:
                video = None
        parsed = parse_log(log_path.read_text(errors="replace"))
        att = {"attempt": attempt, "exit_code": code, "duration_s": round(time.monotonic() - t0, 1),
               "log": str(log_path.relative_to(out_dir)), "xcresult": str(xcresult.relative_to(out_dir)),
               "executed": parsed["executed"], "environment_errors": parsed["environment_errors"],
               "crashes": parsed["crashes"], "tests": parsed["tests"], "marks": parsed["marks"],
               "video": str(video.relative_to(out_dir)) if video else None, "video_offset_s": video_offset}
        status["attempts"].append(att)
        env_failure = code != 0 and parsed["environment_errors"] and \
            not any(r["status"] == "failed" and r["category"] == "code" for r in parsed["tests"].values())
        no_tests = code != 0 and not parsed["tests"]
        if (env_failure or no_tests) and attempt == 1:
            gh_annotation("warning", f"{name}：看起來是 runner／模擬器環境問題，重開模擬器後重跑一次。"
                                     f"{(parsed['environment_errors'] or ['沒有任何測試開始執行'])[0]}")
            if simulator:
                simulator(udid)
            continue
        break

    final = status["attempts"][-1]
    tests_map = final["tests"]
    tot = totals(tests_map)
    if final["exit_code"] == 0 and tot["failed"] == 0:
        result = "passed"
    elif tot["failed"] == 0 and (final["environment_errors"] or not tests_map):
        result = "error"
    else:
        result = "failed"
    category = None
    if result == "error":
        category = "environment"
    elif result == "failed":
        cats = {r["category"] for r in tests_map.values() if r["status"] == "failed"}
        category = "code" if "code" in cats or not cats else cats.pop()
    status.update(status=result, category=category, totals=tot, exit_code=final["exit_code"],
                  duration_s=round(time.monotonic() - t_total, 1), screens_dir=str(shots.relative_to(out_dir)),
                  pass_rerun=len(status["attempts"]) > 1)
    write_status(out_dir, name, status)
    for rec in tests_map.values():
        if rec["status"] == "failed":
            msg = "; ".join(f["message"] for a in rec["attempts"] for f in a["failures"])[:300]
            gh_annotation("error", f"{name}｜{rec['id']}：{msg}")
        elif rec["status"] == "flaky":
            gh_annotation("warning", f"{name}｜{rec['id']} 第一次失敗、重試通過（不穩定）")
    log(f"{name}：{result} {tot}")
    return status
