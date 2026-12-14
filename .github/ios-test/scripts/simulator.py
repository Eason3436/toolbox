"""模擬器初始化：依 device.json 建立 iPhone 17 Pro Max、設語言／地區／時區、狀態列、外觀。

不會換成別的機型：runner 沒有這個機型就丟出錯誤，讓報告寫明原因。
runtime 沒有 27.3 時用版本最接近的，並記錄差異。
"""
from __future__ import annotations

import json
import platform
import re
import signal
import subprocess
import time
from pathlib import Path

from common import device_config, log, run, save_json, gh_annotation


class SetupError(RuntimeError):
    pass


def simctl_json(*args) -> dict:
    res = run(["xcrun", "simctl", "list", *args, "-j"], check=True)
    return json.loads(res.stdout)


def version_tuple(v: str) -> tuple[int, ...]:
    return tuple(int(x) for x in re.findall(r"\d+", v)[:3])


def ios_runtimes(runtimes: list[dict]) -> list[dict]:
    return [r for r in runtimes if r.get("isAvailable", True) and
            (r.get("platform") == "iOS" or r.get("name", "").startswith("iOS") or ".iOS-" in r.get("identifier", ""))]


def rank_runtimes(runtimes: list[dict], preferred: str) -> list[tuple[dict, bool]]:
    """所有可用的 iOS runtime，依和 preferred 的版本差排序（同距離取較新）。回傳 (runtime, 是否完全符合)。"""
    ios = ios_runtimes(runtimes)
    if not ios:
        raise SetupError("runner 上沒有任何可用的 iOS 模擬器 runtime")
    want = version_tuple(preferred)

    def exact(r):
        return version_tuple(r["version"])[:len(want)] == want

    def distance(r):
        v = version_tuple(r["version"]) + (0, 0, 0)
        w = want + (0, 0, 0)
        score = sum(abs(a - b) * k for a, b, k in zip(v[:3], w[:3], (10000, 100, 1)))
        return (0 if exact(r) else 1, score, tuple(-x for x in v[:3]))
    return [(r, exact(r)) for r in sorted(ios, key=distance)]


def pick_runtime(runtimes: list[dict], preferred: str) -> tuple[dict, bool]:
    """回傳 (runtime, 是否完全符合)。不符合時挑版本差最小的（同距離取較新）。"""
    return rank_runtimes(runtimes, preferred)[0]


def runtime_label(r: dict) -> str:
    return f'{r.get("name")}（{r.get("buildversion")}，{r.get("identifier", "").rsplit(".", 1)[-1]}）'


def supported_iphones(runtime: dict) -> list[str] | None:
    supported = runtime.get("supportedDeviceTypes")
    if supported is None:
        return None
    return [d.get("name") or d.get("identifier") for d in supported
            if "iPhone" in (d.get("name") or d.get("identifier") or "")]


def find_device_type(types: list[dict], name: str, identifier: str) -> dict:
    for t in types:
        if t.get("identifier") == identifier or t.get("name") == name:
            return t
    names = ", ".join(t["name"] for t in types if "iPhone" in t.get("name", ""))
    raise SetupError(f"這個 runner 的 Xcode 沒有「{name}」機型（{identifier}）。可用的 iPhone：{names}。"
                     f"依規定不改用其他機型。")


def runtime_supports(runtime: dict, device_type: dict) -> bool:
    supported = runtime.get("supportedDeviceTypes")
    if supported is None:
        return True
    return any(d.get("identifier") == device_type["identifier"] or d.get("name") == device_type.get("name")
               for d in supported)


def set_host_timezone(tz: str) -> str:
    """模擬器的時區跟著 Mac。CI runner 可以 sudo，開機前先改。"""
    for cmd in (["sudo", "systemsetup", "-settimezone", tz],
                ["sudo", "ln", "-sf", f"/usr/share/zoneinfo/{tz}", "/etc/localtime"]):
        res = run(cmd)
        if res.returncode == 0:
            break
    now = run(["date", "+%Z %z"]).stdout.strip()
    return now


def spawn_defaults(udid: str, domain: str, key: str, *value):
    run(["xcrun", "simctl", "spawn", udid, "defaults", "write", domain, key, *value], check=True)


def boot(udid: str, timeout=600):
    run(["xcrun", "simctl", "boot", udid])  # 已開機會回錯誤，不理會
    res = run(["xcrun", "simctl", "bootstatus", udid, "-b"], timeout=timeout)
    if res.returncode != 0:
        raise SetupError(f"模擬器開機失敗：{res.stderr.strip() or res.stdout.strip()}")


def device_prefs_dir(udid: str) -> Path:
    return Path.home() / "Library/Developer/CoreSimulator/Devices" / udid / "data/Library/Preferences"


def preseed_prefs(udid: str, global_prefs: dict, pref_prefs: dict):
    d = device_prefs_dir(udid)
    d.mkdir(parents=True, exist_ok=True)
    for name, prefs in ((".GlobalPreferences", global_prefs), ("com.apple.Preferences", pref_prefs)):
        for k, v in prefs.items():
            run(["defaults", "write", str(d / name), k, *v])


def applied_languages(udid: str) -> list[str]:
    out = run(["xcrun", "simctl", "spawn", udid, "defaults", "read", "-g", "AppleLanguages"]).stdout
    return re.findall(r'"?([A-Za-z]{2,3}(?:-[A-Za-z0-9]+)*)"?\s*,?\s*\n', out)


def shutdown(udid: str):
    run(["xcrun", "simctl", "shutdown", udid])


def set_appearance(udid: str, appearance: str):
    run(["xcrun", "simctl", "ui", udid, "appearance", appearance], check=True)


def set_content_size(udid: str, size: str):
    run(["xcrun", "simctl", "ui", udid, "content_size", size], check=True)


def override_status_bar(udid: str, sb: dict):
    args = []
    for k, v in sb.items():
        args += [f"--{k}", str(v)]
    res = run(["xcrun", "simctl", "status_bar", udid, "override", *args])
    if res.returncode != 0:
        gh_annotation("warning", f"狀態列覆寫失敗（截圖比對仍會遮掉狀態列）：{res.stderr.strip()}")


def setup(out_dir: Path) -> dict:
    """建立並設定模擬器，回傳環境資訊（也寫到 out/env.json）。"""
    cfg = device_config()
    env: dict = {"requested": {
        "device_type": cfg["device_type"], "runtime": cfg["runtime"]["preferred"],
        "language": cfg["language"], "locale": cfg["locale"], "region": cfg["region"],
        "timezone": cfg["timezone"]}}
    env["host"] = host_info()
    env["timezone_host"] = set_host_timezone(cfg["timezone"])
    run(["defaults", "write", "com.apple.iphonesimulator", "ConnectHardwareKeyboard", "-bool", "false"])

    types = simctl_json("devicetypes")["devicetypes"]
    runtimes = simctl_json("runtimes")["runtimes"]
    env["available_runtimes"] = [f'{r.get("name")} ({r.get("buildversion")}, {r.get("identifier")})'
                                 for r in runtimes if r.get("isAvailable", True)]
    env["available_iphones"] = [f'{t["name"]} ({t.get("identifier")})' for t in types if "iPhone" in t.get("name", "")]
    env["runtime_support"] = {runtime_label(r): supported_iphones(r) for r in ios_runtimes(runtimes)}
    save_json(out_dir / "env.json", env)  # 先存一份：後面失敗也看得到 runner 有什麼

    dtype = find_device_type(types, cfg["device_type"], cfg["device_type_identifier"])
    ranked = rank_runtimes(runtimes, cfg["runtime"]["preferred"])
    # 依版本接近程度，挑第一個列出支援這個機型的 runtime；都沒列出時仍試最接近的，以 simctl create 的結果為準
    chosen = next(((r, ex) for r, ex in ranked if runtime_supports(r, dtype)), None)
    if chosen is None:
        env["runtime_support_note"] = (f"沒有任何 runtime 的 supportedDeviceTypes 列出 {dtype['name']}，"
                                       f"直接試 simctl create（以它的結果為準）")
        gh_annotation("warning", env["runtime_support_note"])
        chosen = ranked[0]
    runtime, exact = chosen
    if chosen != ranked[0]:
        env["runtime_skipped"] = (f"{runtime_label(ranked[0][0])} 沒有列出 {dtype['name']}（多半是只給特定新機型的 runtime），"
                                  f"改用支援這個機型、版本最接近的 {runtime_label(runtime)}")
        gh_annotation("warning", env["runtime_skipped"])
    env["device"] = {"type": dtype["name"], "type_identifier": dtype["identifier"],
                     "runtime": runtime["name"], "runtime_version": runtime["version"],
                     "runtime_build": runtime.get("buildversion"), "runtime_identifier": runtime["identifier"],
                     "runtime_matches_preferred": exact}
    if not exact:
        msg = (f"runner 沒有 iOS {cfg['runtime']['preferred']} runtime，改用最接近的 {runtime['name']}"
               f"（{runtime.get('buildversion')}）。結果和實機 iOS {cfg['runtime']['preferred']} 可能不同。")
        env["device"]["runtime_difference"] = msg
        gh_annotation("warning", msg)
    save_json(out_dir / "env.json", env)

    # 同名的舊模擬器先刪掉，每次都是乾淨的裝置
    devices = simctl_json("devices")["devices"]
    for lst in devices.values():
        for d in lst:
            if d["name"] == cfg["simulator_name"]:
                run(["xcrun", "simctl", "delete", d["udid"]])
    res = run(["xcrun", "simctl", "create", cfg["simulator_name"], dtype["identifier"], runtime["identifier"]])
    if res.returncode != 0:
        raise SetupError(f"simctl create {dtype['name']} / {runtime['name']} 失敗：{res.stderr.strip()}"
                         f"。依規定不改用其他機型（runner 上的 runtime 與機型見 env.json）")
    udid = res.stdout.strip()
    env["device"]["udid"] = udid
    log(f"建立模擬器 {cfg['simulator_name']}：{dtype['name']} / {runtime['name']} / {udid}")

    steps: list[dict] = []
    env["setup_steps"] = steps

    def step(name, fn, *a):
        t0 = time.monotonic()
        try:
            return fn(*a)
        finally:
            dt = round(time.monotonic() - t0, 1)
            steps.append({"step": name, "seconds": dt})
            log(f"  {name}：{dt}s")

    langs = cfg["languages"]
    global_prefs = {"AppleLanguages": ("-array", *langs), "AppleLocale": ("-string", cfg["locale"]),
                    "AppleKeyboards": ("-array", *cfg["keyboards"]), "AppleKeyboardsExpanded": ("-int", "1")}
    pref_prefs = {k: ("-bool", "NO") for k in ("KeyboardAutocorrection", "KeyboardPrediction", "KeyboardCheckSpelling")}
    pref_prefs.update({"DidShowContinuousPathIntroduction": ("-bool", "YES"),
                       "KeyboardDidShowProductivityTutorial": ("-bool", "YES")})

    # 開機前直接寫進裝置的偏好設定檔，第一次開機就是繁中／台灣，省一次重開機（約數分鐘）
    step("開機前寫入語言與鍵盤設定", preseed_prefs, udid, global_prefs, pref_prefs)
    step("開機", boot, udid)
    if applied_languages(udid)[:1] == langs[:1]:
        env["preferences_method"] = "開機前寫入（一次開機）"
    else:
        # 沒生效（模擬器第一次開機蓋掉了）：開機後再寫一次，重開機
        env["preferences_method"] = "開機後寫入並重開機"
        for k, v in global_prefs.items():
            spawn_defaults(udid, "-g", k, *v)
        for k, v in pref_prefs.items():
            spawn_defaults(udid, "com.apple.Preferences", k, *v)
        step("關機", shutdown, udid)
        step("重開機（語言生效）", boot, udid)
    log(f"  語言設定方式：{env['preferences_method']}")
    t0 = time.monotonic()
    set_appearance(udid, "light")
    set_content_size(udid, cfg.get("content_size_default", "large"))
    override_status_bar(udid, cfg["status_bar"])
    steps.append({"step": "外觀、字級、狀態列", "seconds": round(time.monotonic() - t0, 1)})

    check = run(["xcrun", "simctl", "spawn", udid, "defaults", "read", "-g", "AppleLanguages"]).stdout
    env["applied"] = {
        "AppleLanguages": applied_languages(udid) or check.strip(),
        "AppleLocale": run(["xcrun", "simctl", "spawn", udid, "defaults", "read", "-g", "AppleLocale"]).stdout.strip(),
        "appearance": "light（各變體會切換）",
        "content_size": cfg.get("content_size_default", "large"),
        "status_bar": cfg["status_bar"],
        "hardware_keyboard": "關閉（軟體鍵盤會出現）",
    }
    save_json(out_dir / "env.json", env)
    return env


def host_info() -> dict:
    def out(cmd):
        try:
            return run(cmd, timeout=60).stdout.strip()
        except Exception:
            return ""
    xcode = out(["xcodebuild", "-version"]).replace("\n", " ")
    return {
        "macos": f'{out(["sw_vers", "-productVersion"])} ({out(["sw_vers", "-buildVersion"])})',
        "xcode": xcode,
        "xcode_path": out(["xcode-select", "-p"]),
        "arch": platform.machine(),
        "cpu_count": out(["sysctl", "-n", "hw.ncpu"]),
        "memory_gb": round(int(out(["sysctl", "-n", "hw.memsize"]) or 0) / 2**30, 1),
        "runner_image": f'{__import__("os").environ.get("ImageOS", "")} {__import__("os").environ.get("ImageVersion", "")}'.strip(),
    }


class Recorder:
    """simctl io recordVideo：Popen 開始，SIGINT 結束（影片才會正確寫完）。"""

    def __init__(self, udid: str, path: Path):
        self.udid, self.path = udid, Path(path)
        self.proc = None
        self.started = None

    def start(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.proc = subprocess.Popen(
            ["xcrun", "simctl", "io", self.udid, "recordVideo", "--codec=h264", "--force", str(self.path)],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        time.sleep(2)  # 等錄影真的開始
        self.started = time.monotonic()
        return self

    def stop(self) -> bool:
        if not self.proc:
            return False
        self.proc.send_signal(signal.SIGINT)
        try:
            self.proc.wait(timeout=60)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        return self.path.exists() and self.path.stat().st_size > 0
