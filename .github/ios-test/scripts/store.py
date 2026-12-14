"""GitHub 上的測試資料：找 Before 截圖（核准基準或之前的 run）、下載 artifact、發佈報告 JSON。

全部走 `gh api`（REST），CI 和 Claude Code 沙盒都能用。
"""
from __future__ import annotations

import io
import json
import shutil
import os
import subprocess
import zipfile
from pathlib import Path

from common import load_json, log, run

REPO = os.environ.get("GITHUB_REPOSITORY", "Eason3436/toolbox")
BASELINE_TAG = "ios-visual-baseline"
REPORTS_TAG = "ios-test-reports"


def gh_json(path: str, *fields) -> dict | list:
    res = run(["gh", "api", "-H", "Accept: application/vnd.github+json", path, *fields])
    if res.returncode != 0:
        raise RuntimeError(f"gh api {path} 失敗：{res.stderr.strip()[:300]}")
    return json.loads(res.stdout or "null")


def gh_bytes(path: str, accept="application/octet-stream") -> bytes:
    res = subprocess.run(["gh", "api", "-H", f"Accept: {accept}", path], capture_output=True)
    if res.returncode != 0:
        raise RuntimeError(f"gh api {path} 失敗：{res.stderr.decode(errors='replace')[:300]}")
    return res.stdout


def extract_zip(data: bytes, dest: Path):
    dest.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        for member in z.infolist():
            target = (dest / member.filename).resolve()
            if not str(target).startswith(str(dest.resolve())):   # 不解壓到資料夾外
                continue
            z.extract(member, dest)


def artifacts_named(name: str) -> list[dict]:
    data = gh_json(f"repos/{REPO}/actions/artifacts?name={name}&per_page=100")
    arts = [a for a in data.get("artifacts", []) if not a.get("expired")]
    arts.sort(key=lambda a: a["created_at"], reverse=True)
    return arts


def run_artifacts(run_id: str | int) -> list[dict]:
    return gh_json(f"repos/{REPO}/actions/runs/{run_id}/artifacts?per_page=100").get("artifacts", [])


def run_event(run_id) -> str | None:
    try:
        return gh_json(f"repos/{REPO}/actions/runs/{run_id}").get("event")
    except RuntimeError:
        return None


def download_artifact(artifact_id: int, dest: Path):
    extract_zip(gh_bytes(f"repos/{REPO}/actions/artifacts/{artifact_id}/zip", "application/vnd.github+json"), dest)


def release_asset(tag: str, name: str) -> bytes | None:
    try:
        rel = gh_json(f"repos/{REPO}/releases/tags/{tag}")
    except RuntimeError:
        return None
    for asset in rel.get("assets", []):
        if asset["name"] == name:
            return gh_bytes(f"repos/{REPO}/releases/assets/{asset['id']}")
    return None


def device_key(env: dict) -> dict:
    d = (env or {}).get("device", {})
    return {"type": d.get("type"), "runtime_version": d.get("runtime_version")}


def describe_device(k: dict) -> str:
    if not k.get("type"):
        return "沒有裝置資訊（那次模擬器沒有設定成功、沒有截圖）"
    return f"{k['type']} / iOS {k.get('runtime_version')}"


def _usable(dest: Path, want: dict) -> tuple[bool, str, dict]:
    """這份 Before 能不能比：要有截圖、裝置和 runtime 要一樣。"""
    meta = load_json(dest / "meta.json", {})
    have = device_key(meta.get("env") or {"device": meta.get("device") or {}})
    if not any(dest.rglob("*.png")):
        return False, "沒有截圖", meta
    if have != want:
        return False, f"裝置 {describe_device(have)} 和這次 {describe_device(want)} 不同", meta
    return True, "", meta


def fetch_before(app: str, dest: Path, env: dict, *, branch: str, sha: str, run_id: str | None,
                 before_run_id: str | None = None, base_branch="main", max_candidates=6) -> dict:
    """找 Before：1. 指定 run；2. 使用者核准的基準（release）；3. main 上最近幾次；4. 這個分支之前的 run（不同 commit）。
    3、4 依時間由新到舊試，沒截圖或裝置不同的跳過（記在 skipped）。"""
    info = {"source": None, "comparable": False, "reason": None, "path": str(dest), "skipped": []}
    want = device_key(env)
    name = f"ios-test-{app}-screens"

    def finish(meta, source):
        info["source"] = source
        info["meta"] = {k: meta.get(k) for k in ("commit", "branch", "run_id", "version", "created_at", "approved", "device")}
        info["comparable"] = True
        return info

    def reset():
        if dest.exists():
            shutil.rmtree(dest)

    reset()
    try:
        if before_run_id:
            arts = [a for a in run_artifacts(before_run_id) if a["name"] == name and not a.get("expired")]
            if not arts:
                info["reason"] = f"run {before_run_id} 沒有 {name}"
                return info
            download_artifact(arts[0]["id"], dest)
            ok, why, meta = _usable(dest, want)
            if not ok:
                info["reason"] = f"指定的 run {before_run_id} 不能比：{why}，依規定不比對"
                return info
            return finish(meta, {"kind": "指定的 run", "run_id": before_run_id,
                                 "branch": meta.get("branch"), "commit": (meta.get("commit") or "")[:7] or None})

        data = release_asset(BASELINE_TAG, f"{app}.zip")
        if data:
            extract_zip(data, dest)
            ok, why, meta = _usable(dest, want)
            if ok:
                return finish(meta, {"kind": "使用者核准的基準", "release": BASELINE_TAG})
            info["skipped"].append(f"核准基準（release {BASELINE_TAG}）：{why}")
            reset()

        arts = [a for a in artifacts_named(name) if str(a["workflow_run"]["id"]) != str(run_id)]
        main = [a for a in arts if a["workflow_run"].get("head_branch") == base_branch]
        same = [a for a in arts if a["workflow_run"].get("head_branch") == branch
                and a["workflow_run"].get("head_sha") != sha]
        for pick in (main + same)[:max_candidates]:
            wr = pick["workflow_run"]
            label = f"run {wr['id']}（{wr.get('head_branch')} {(wr.get('head_sha') or '')[:7]}）"
            # 自動挑的 Before 只用 push 觸發的 run：手動觸發可能用 app_ref 換過別的版本的程式碼
            event = run_event(wr["id"])
            if event != "push":
                info["skipped"].append(f"{label}：{event or '未知'} 觸發（可能換過程式碼版本），要比請用 before_run 指定")
                continue
            download_artifact(pick["id"], dest)
            ok, why, meta = _usable(dest, want)
            if ok and meta.get("app_ref"):
                ok, why = False, f"這次 run 用的是 {meta['app_ref']} 的程式碼"
            if ok:
                return finish(meta, {"kind": f"{'main' if pick in main else '這個分支'}之前 run 的截圖（未經人工核准）",
                                     "run_id": wr["id"], "branch": wr.get("head_branch"),
                                     "commit": (wr.get("head_sha") or "")[:7], "created_at": pick["created_at"]})
            info["skipped"].append(f"{label}：{why}")
            reset()
        info["reason"] = ("還沒有可比較的截圖（沒有核准基準，之前的 run 也沒有同裝置的截圖）"
                          + (f"；跳過：{'；'.join(info['skipped'])}" if info["skipped"] else ""))
        return info
    except RuntimeError as exc:
        info["reason"] = f"下載 Before 失敗：{exc}"
        return info


def publish_report(app: str, report: dict, md: str, out_dir: Path, keep=60):
    """把報告 JSON／Markdown 放到 release ios-test-reports（公開網址，任何 AI 都讀得到）。"""
    files = out_dir / "publish"
    files.mkdir(parents=True, exist_ok=True)
    history = []
    old = release_asset(REPORTS_TAG, f"{app}-history.json")
    if old:
        try:
            history = json.loads(old)
        except json.JSONDecodeError:
            history = []
    entry = {k: report.get(k) for k in ("generated_at", "verdict", "app", "git", "run", "plan_level")}
    entry["summary"] = report.get("verdict", {}).get("summary")
    history = [h for h in history if h.get("run", {}).get("id") != report["run"].get("id")]
    history.insert(0, entry)
    (files / f"{app}-history.json").write_text(json.dumps(history[:keep], ensure_ascii=False, indent=1))
    (files / f"{app}-latest.json").write_text(json.dumps(report, ensure_ascii=False, indent=1))
    (files / f"{app}-latest.md").write_text(md)
    names = [f"{app}-latest.json", f"{app}-latest.md", f"{app}-history.json"]
    if report["git"].get("branch") == "main":
        (files / f"{app}-main.json").write_text(json.dumps(report, ensure_ascii=False, indent=1))
        names.append(f"{app}-main.json")
    exists = run(["gh", "release", "view", REPORTS_TAG, "-R", REPO]).returncode == 0
    if not exists:
        run(["gh", "release", "create", REPORTS_TAG, "-R", REPO, "--prerelease", "--title", "iOS 測試報告（自動更新）",
             "--notes", "各 App 最新的模擬器測試報告。<app>-latest.json＝最近一次（任何分支），<app>-main.json＝main，"
                        "<app>-history.json＝最近 60 次摘要。格式見 .github/ios-test/README.md。"
                        "這些都是 iPhone 17 Pro Max 模擬器結果，不是實機測試。"])
    res = run(["gh", "release", "upload", REPORTS_TAG, "-R", REPO, "--clobber", *[str(files / n) for n in names]])
    if res.returncode != 0:
        log(f"發佈報告失敗：{res.stderr.strip()[:500]}")
        return None
    return {n: f"https://github.com/{REPO}/releases/download/{REPORTS_TAG}/{n}" for n in names}
