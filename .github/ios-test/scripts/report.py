"""統一測試報告：report.json（給 AI Hub／其他工具）＋ report.md（給人看，也是 GitHub step summary）。

編譯成功、單元測試成功、UI 測試成功、完整驗證成功分開寫，不會因為 job 是綠的就說全部通過。
"""
from __future__ import annotations

import datetime as dt
import os
import re
from pathlib import Path

from common import device_config, load_json, now_iso, read_status, save_json, taipei_now

SCHEMA = "toolbox-ios-test-report/v1"
STATUS_ZH = {"passed": "✅ 通過", "failed": "❌ 失敗", "error": "⚠️ 環境錯誤", "skipped": "⏭️ 略過",
             None: "—", "not_run": "—（這次沒跑）"}


def ctx() -> dict:
    e = os.environ
    server, repo, run_id = e.get("GITHUB_SERVER_URL", "https://github.com"), e.get("GITHUB_REPOSITORY", ""), e.get("GITHUB_RUN_ID")
    return {
        "git": {"commit": e.get("TOOLBOX_SHA") or e.get("GITHUB_SHA"), "branch": e.get("TOOLBOX_BRANCH") or e.get("GITHUB_REF_NAME"),
                "ref": e.get("GITHUB_REF"), "event": e.get("GITHUB_EVENT_NAME"), "app_ref": e.get("TOOLBOX_APP_REF") or None},
        "run": {"id": run_id, "attempt": e.get("GITHUB_RUN_ATTEMPT"), "workflow": e.get("GITHUB_WORKFLOW"),
                "job": e.get("GITHUB_JOB"), "actor": e.get("GITHUB_ACTOR"),
                "url": f"{server}/{repo}/actions/runs/{run_id}" if run_id else None,
                "started_at": e.get("TOOLBOX_JOB_STARTED")},
    }


def _passes(out: Path, plan: dict) -> list[dict]:
    names = ["unit"] + [f"ui-{v['name']}" for v in plan.get("variants", [])] + ["gesture"]
    seen, res = set(), []
    for n in names:
        if n in seen:
            continue
        seen.add(n)
        s = read_status(out, n)
        if s:
            res.append(s)
    return res


def _ok(statuses) -> bool | None:
    ran = [s for s in statuses if s and s.get("status") not in ("skipped", None)]
    if not ran:
        return None
    return all(s["status"] == "passed" for s in ran)


def build_report(out: Path, cfg: dict) -> dict:
    plan_all = load_json(out / "plan.json", {})
    plan = plan_all.get("app_plan", {})
    env = load_json(out / "env.json", {})
    setup = read_status(out, "setup", {})
    build = read_status(out, "build", {})
    passes = _passes(out, plan)
    unit = next((p for p in passes if p["stage"] == "unit"), None)
    uis = [p for p in passes if p["stage"].startswith("ui-")]
    gesture = next((p for p in passes if p["stage"] == "gesture"), None)
    visual = load_json(out / "visual" / "visual.json")
    before = load_json(out / "before.json", {})
    media = load_json(out / "media.json", {})
    artifacts = load_json(out / "artifacts.json", [])
    c = ctx()

    def results(p):
        if not p:
            return {"status": "not_run"}
        return {"status": p["status"], "category": p.get("category"), **(p.get("totals") or {}),
                "duration_s": p.get("duration_s"), "reason": p.get("reason"), "selected": p.get("selected"),
                "pass_rerun": p.get("pass_rerun"), "variant": p.get("variant")}

    ui_totals = {"total": 0, "passed": 0, "failed": 0, "skipped": 0, "flaky": 0}
    for p in uis:
        for k in ui_totals:
            ui_totals[k] += (p.get("totals") or {}).get(k, 0)

    failures = []
    for p in passes + ([build] if build.get("status") == "failed" else []):
        if p.get("stage") == "build":
            failures.append({"stage": "build", "category": p.get("category"), "test": None,
                             "message": "; ".join(p.get("errors", [])[:5]) or "編譯失敗", "log": p.get("log")})
            continue
        if p.get("status") == "error":
            att = p["attempts"][-1]
            failures.append({"stage": p["stage"], "category": "environment", "test": None,
                             "message": "; ".join(att.get("environment_errors") or ["沒有任何測試執行"])[:500],
                             "log": att.get("log")})
        last = (p.get("attempts") or [{}])[-1]
        for rec in (last.get("tests") or {}).values():
            if rec["status"] not in ("failed", "flaky"):
                continue
            method = rec["id"].split("/")[-1]
            shot = Path(out / p.get("screens_dir", "")) / f"zz-failed-{method}.png"
            fails = [f for a in rec["attempts"] for f in a["failures"]]
            failures.append({
                "stage": p["stage"], "variant": p.get("variant"), "test": rec["id"], "status": rec["status"],
                "category": rec["category"],
                "message": "; ".join(f["message"] for f in fails)[:600] or "（log 沒有失敗訊息）",
                "location": next((f"{f['file']}:{f['line']}" for f in fails if f.get("file")), None),
                "attempts": len(rec["attempts"]),
                "screenshot": str(shot.relative_to(out)) if shot.exists() else None,
                "element_tree": str(shot.with_suffix(".tree.json").relative_to(out)) if shot.with_suffix(".tree.json").exists() else None,
                "log": last.get("log"), "crashes": last.get("crashes")})

    # 判定
    setup_ok = setup.get("status") == "passed"
    build_ok = build.get("status") == "passed"
    unit_ok = _ok([unit])
    ui_ok = _ok(uis)
    gesture_ok = _ok([gesture])
    flaky = sum((p.get("totals") or {}).get("flaky", 0) for p in passes)
    visual_ok, visual_status = None, "not_run"
    if plan.get("visual"):
        if not visual:
            visual_status = "error" if read_status(out, "visual", {}).get("status") == "error" else "not_run"
        elif not before.get("comparable"):
            visual_status = "no_baseline"
        else:
            changed = visual["counts"].get("changed", 0) + visual["counts"].get("missing", 0)
            new_warn = visual["anomalies"]["new_warnings"]
            visual_status = "changes" if changed else ("anomalies" if new_warn else "passed")
            visual_ok = visual_status == "passed"
    hard_ok = setup_ok and build_ok and unit_ok is not False and ui_ok is not False and gesture_ok is not False
    full = bool(hard_ok and visual_ok is True and flaky == 0)
    summary = _summary(setup_ok, build_ok, unit_ok, ui_ok, gesture_ok, visual_status, flaky, plan, visual, full)

    open_issues = [f"{f['test'] or f['stage']}：{f['message'][:160]}" for f in failures if f.get("status") != "flaky"]
    if flaky:
        open_issues.append(f"{flaky} 個測試第一次失敗、重試才通過（不穩定，要查原因）")
    if visual_status == "changes":
        open_issues.append(f"{visual['counts'].get('changed', 0)} 張畫面有改變、{visual['counts'].get('missing', 0)} 張缺少，需要人工確認是不是預期的")
    if visual_status == "no_baseline":
        open_issues.append(f"視覺回歸沒有可比較的 Before：{before.get('reason')}")
    if visual and visual["anomalies"]["new_warnings"]:
        open_issues.append(f"版面檢查有 {visual['anomalies']['new_warnings']} 個新警告（截斷、重疊、安全區域、鍵盤）")
    if env.get("device", {}).get("runtime_difference"):
        open_issues.append(env["device"]["runtime_difference"])

    timings = load_json(out / "timings.json", [])
    total_s = sum(t["duration_s"] for t in timings)
    wall_s = None
    try:
        from datetime import datetime as _dt
        spans = [(_dt.fromisoformat(t["started_at"]).timestamp(), t["duration_s"]) for t in timings if t.get("started_at")]
        if spans:
            wall_s = max(a + d for a, d in spans) - min(a for a, _ in spans)
    except (ValueError, TypeError):
        wall_s = None
    expires = []
    for a in artifacts:
        if a.get("retention_days"):
            a["expires_at"] = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=int(a["retention_days"]))).date().isoformat()
        expires.append(a)

    report = {
        "schema": SCHEMA,
        "generated_at": now_iso(),
        "generated_at_taipei": taipei_now(),
        "app": {"key": cfg["app"], "name": cfg.get("name"), "version": plan.get("version")},
        **c,
        "plan_level": plan.get("level"),
        "plan": {k: plan.get(k) for k in ("level", "reasons", "unit_tests", "ui_tests", "gesture_tests", "visual", "variants")},
        "base_commit": plan_all.get("base"),
        "changed_files": (plan_all.get("changed_files") or [])[:80],
        "environment": {
            "simulator": True,
            "device": env.get("device"), "requested": env.get("requested"), "host": env.get("host"),
            "applied": env.get("applied"), "timezone_host": env.get("timezone_host"),
            "probe": load_json(_probe(out)), "setup_error": setup.get("error"),
        },
        "stages": timings,
        "results": {
            "setup": {"status": setup.get("status", "not_run"), "error": setup.get("error")},
            "build": {"status": build.get("status", "not_run"), "category": build.get("category"),
                      "duration_s": build.get("duration_s"), "errors": build.get("errors", [])[:20]},
            "unit": results(unit),
            "ui": {"status": "not_run" if ui_ok is None else ("passed" if ui_ok else "failed"), **ui_totals,
                   "passes": [results(p) for p in uis]},
            "gesture": results(gesture),
            "visual": {"status": visual_status, "before": before, "counts": (visual or {}).get("counts"),
                       "anomalies": (visual or {}).get("anomalies", {}).get("new_warnings"),
                       "screens": [s for s in (visual or {}).get("screens", []) if s["status"] != "unchanged"][:80],
                       "galleries": (visual or {}).get("galleries", [])},
            "media": media,
        },
        "verdict": {"setup_ok": setup_ok, "build_ok": build_ok, "unit_ok": unit_ok, "ui_ok": ui_ok,
                    "gesture_ok": gesture_ok, "visual_ok": visual_ok, "visual_status": visual_status,
                    "flaky_tests": flaky, "full_verification": full, "summary": summary},
        "failures": failures,
        "artifacts": expires,
        "duration": {"stages_total_s": round(total_s, 1), "wall_s": round(wall_s, 1) if wall_s else None,
                     "cost_note": "公開 repo 用 GitHub 標準 macOS runner 不收費；私人 repo 的 macOS 分鐘數會以 10 倍計算"},
        "needs_real_device": device_config()["needs_real_device"] + cfg.get("needs_real_device", []),
        "simulator_disclaimer": "以上都是 iPhone 17 Pro Max 模擬器的結果，不是實機測試；動畫流暢度、效能、耗電、發熱要在實機確認。",
        "open_issues": open_issues,
    }
    report["aihub"] = aihub_block(report, cfg)
    return report


def _probe(out: Path) -> Path:
    for p in sorted((out / "screens").glob("*/env-probe.json")):
        return p
    return out / "screens" / "none.json"


def _summary(setup_ok, build_ok, unit_ok, ui_ok, gesture_ok, visual_status, flaky, plan, visual, full) -> str:
    if not setup_ok:
        return "模擬器設定失敗，沒有執行任何測試"
    parts = ["編譯成功" if build_ok else "編譯失敗"]
    if build_ok:
        parts.append({True: "單元測試通過", False: "單元測試失敗", None: "單元測試沒跑"}[unit_ok])
        parts.append({True: "UI 測試通過", False: "UI 測試失敗", None: "UI 測試沒跑"}[ui_ok])
        if gesture_ok is not None:
            parts.append("手勢測試通過" if gesture_ok else "手勢測試失敗")
        parts.append({"passed": "視覺回歸無變化", "changes": "視覺回歸有變化待確認", "no_baseline": "視覺回歸沒有 Before 可比",
                      "anomalies": "視覺回歸有新的版面警告", "not_run": "這次沒跑視覺回歸", "error": "視覺比對出錯"}[visual_status])
    if flaky:
        parts.append(f"{flaky} 個不穩定測試")
    parts.append("完整驗證成功" if full else "完整驗證未完成")
    return "，".join(parts) + f"（分流等級 {plan.get('level')}）"


def aihub_block(r: dict, cfg: dict) -> dict:
    """給 Claude Code／其他 AI 寫進 AI Hub 任務 checkpoint 的摘要；不含原始 log。"""
    app = cfg["app"]
    lines = [r["verdict"]["summary"]]
    res = r["results"]
    if res["unit"].get("total") is not None:
        lines.append(f"單元測試 {res['unit'].get('passed', 0)}/{res['unit'].get('total', 0)} 通過")
    if res["ui"].get("total"):
        lines.append(f"UI 測試 {res['ui']['passed']}/{res['ui']['total']} 通過、{res['ui']['failed']} 失敗、{res['ui']['flaky']} 不穩定")
    suggested = []
    for f in r["failures"]:
        if not f.get("test") or f.get("category") != "code" or f.get("status") == "flaky":
            continue
        method = f["test"].split("/")[-1]
        slug = re.sub(r"(?<!^)(?=[A-Z])", "-", method).lower()
        suggested.append({
            "dedupe_key": f"ai-hub:collab:ios:{app}:uitest-{slug}",
            "title": f"{cfg.get('name')}｜測試失敗：{method}",
            "description": f"{f['message'][:300]}（{f.get('location') or ''}）。報告：{r['run'].get('url')}。"
                           f"先 list_tasks 確認沒有同 key 的任務，模擬器結果不是實機。"})
    return {
        "dedupe_key": f"ai-hub:collab:ios:{app}:automated-tests",
        "test_results": lines,
        "resources": [x for x in [{"title": "GitHub Actions run", "url": r["run"].get("url")}] if x["url"]] +
                     [{"title": a["name"], "url": a.get("url")} for a in r.get("artifacts", []) if a.get("url")][:6],
        "open_issues": r["open_issues"][:10],
        "suggested_tasks": suggested[:10],
        "note": "CI 沒有 AI Hub 憑證，不會自己寫入；由 Claude Code 等有授權的 AI 讀這段後 update_task。",
    }


# ---------- Markdown ----------

def _fmt_s(s):
    if s is None:
        return "—"
    s = float(s)
    return f"{int(s // 60)} 分 {int(s % 60)} 秒" if s >= 60 else f"{s:.0f} 秒"


def render_md(r: dict) -> str:
    v, res, envd = r["verdict"], r["results"], r["environment"]
    dev = envd.get("device") or {}
    host = envd.get("host") or {}
    L = []
    L.append(f"# {r['app']['name']} iOS 測試報告")
    L.append("")
    L.append(f"> {v['summary']}")
    L.append("")
    L.append(f"- App：{r['app']['name']} {r['app'].get('version') or ''}　Commit：`{(r['git'].get('commit') or '')[:7]}`　分支：`{r['git'].get('branch')}`"
             + (f"　App 原始碼取自：`{r['git']['app_ref']}`（版本號仍讀目前分支的 project.yml）" if r['git'].get('app_ref') else ""))
    L.append(f"- Run：{r['run'].get('url') or '本機'}　產生時間：{r['generated_at_taipei']}（台北）")
    L.append(f"- 分流等級：**{r['plan_level']}**　原因：{'；'.join(r['plan'].get('reasons') or [])}")
    L.append("")
    L.append("## 結果")
    L.append("")
    L.append("| 項目 | 結果 | 細節 |")
    L.append("|---|---|---|")
    L.append(f"| 模擬器 | {STATUS_ZH.get(res['setup']['status'], res['setup']['status'])} | {res['setup'].get('error') or ''} |")
    L.append(f"| 編譯 | {STATUS_ZH.get(res['build']['status'], res['build']['status'])} | {_fmt_s(res['build'].get('duration_s'))} |")
    u = res["unit"]
    L.append(f"| 單元測試 | {STATUS_ZH.get(u['status'], u['status'])} | {u.get('passed', 0)}/{u.get('total', 0)} 通過，{u.get('failed', 0)} 失敗，{u.get('skipped', 0)} 略過 |")
    ui = res["ui"]
    L.append(f"| UI 測試 | {STATUS_ZH.get(ui['status'], ui['status'])} | {ui.get('passed', 0)}/{ui.get('total', 0)} 通過，{ui.get('failed', 0)} 失敗，{ui.get('flaky', 0)} 不穩定，{ui.get('skipped', 0)} 略過（{', '.join(p.get('variant') or '' for p in ui.get('passes', []))}） |")
    g = res["gesture"]
    L.append(f"| 手勢／動畫 | {STATUS_ZH.get(g['status'], g['status'])} | {g.get('passed', 0)}/{g.get('total', 0)} 通過，{g.get('failed', 0)} 失敗 |")
    vz = {"passed": "✅ 無變化", "changes": "🟡 有變化待確認", "no_baseline": "— 沒有 Before", "anomalies": "🟡 新的版面警告",
          "not_run": "—（這次沒跑）", "error": "⚠️ 出錯"}
    counts = res["visual"].get("counts") or {}
    L.append(f"| 視覺回歸 | {vz.get(v['visual_status'], v['visual_status'])} | {', '.join(f'{k} {n}' for k, n in counts.items())} |")
    L.append(f"| **完整驗證** | {'✅ 成功' if v['full_verification'] else '❌ 未完成'} | 編譯、單元、UI、手勢都過，而且視覺比對無未確認變化、沒有不穩定測試才算 |")
    L.append("")
    L.append("## 測試環境")
    L.append("")
    L.append(f"- 裝置：{dev.get('type', '（沒有建立）')}，{dev.get('runtime', '')}（{dev.get('runtime_build', '')}）"
             + ("" if dev.get("runtime_matches_preferred", True) else f"　⚠️ {dev.get('runtime_difference')}"))
    req = envd.get("requested") or {}
    probe = envd.get("probe") or {}
    L.append(f"- 語言／地區／時區：要求 {req.get('language')}／{req.get('region')}／{req.get('timezone')}；"
             f"模擬器內實測 {probe.get('preferredLanguages', ['?'])[0] if probe else '?'}／{probe.get('locale', '?')}／{probe.get('timeZone', '?')}")
    L.append(f"- 外觀：淺色、深色（各變體）；狀態列固定 09:41、滿電")
    L.append(f"- macOS {host.get('macos', '?')}，{host.get('xcode', '?')}，{host.get('arch', '')}，{host.get('cpu_count', '?')} 核 / {host.get('memory_gb', '?')} GB，runner {host.get('runner_image', '')}")
    L.append(f"- {r['simulator_disclaimer']}")
    L.append("")
    if r["failures"]:
        L.append("## 失敗與原因")
        L.append("")
        cat_zh = {"code": "程式／測試錯誤", "flaky": "測試不穩定", "environment": "runner 環境錯誤", None: ""}
        for f in r["failures"]:
            L.append(f"- **{f.get('test') or f['stage']}**" + (f"［{f['variant']}］" if f.get("variant") else "")
                     + f"（{cat_zh.get(f.get('category'), f.get('category'))}"
                     + (f"，試了 {f['attempts']} 次" if f.get("attempts") else "") + f"）：{f['message']}")
            extra = [x for x in [f.get("location"), f.get("screenshot"), f.get("element_tree"), f.get("log")] if x]
            if extra:
                L.append(f"  - {'　'.join(f'`{x}`' for x in extra)}")
        L.append("")
    vis = res["visual"]
    if r["plan"].get("visual"):
        L.append("## 視覺回歸")
        L.append("")
        b = vis.get("before") or {}
        src = b.get("source") or {}
        L.append(f"- Before：{src.get('kind', '無')}" + (f"（run {src.get('run_id')}，{src.get('branch')} `{src.get('commit')}`）" if src.get("run_id") else "")
                 + (f"　{b.get('reason')}" if b.get("reason") else ""))
        if b.get("skipped") and b.get("comparable"):
            L.append(f"- 跳過的候選：{'；'.join(b['skipped'])}")
        L.append("- 遮掉的區域：狀態列（時間、電量）。比對門檻與遮罩在 `.github/ios-test/device.json`")
        for s in vis.get("screens", [])[:40]:
            if s["status"] == "changed":
                ec = (s.get("elements") or {}).get("counts", {})
                L.append(f"- 🟡 `{s['name']}` 變動 {s.get('diff_ratio', 0):.2%}，{len(s.get('regions', []))} 個區域；元素 移動 {ec.get('moved', 0)}、尺寸 {ec.get('resized', 0)}、新增 {ec.get('added', 0)}、移除 {ec.get('removed', 0)}　對照圖 `{_rel(s.get('composite'))}`")
                t = s.get("text") or {}
                if t.get("added") or t.get("removed"):
                    L.append(f"  - 文字 新增 {t.get('added', [])[:6]}　移除 {t.get('removed', [])[:6]}")
                if t.get("font_size"):
                    L.append(f"  - 字級可能改變：{t['font_size'][:4]}")
                if t.get("color"):
                    L.append(f"  - 文字顏色可能改變：{t['color'][:4]}")
            elif s["status"] == "glass_only":
                L.append(f"- ⚪ `{s['name']}` 只有浮動玻璃列（分頁列／工具列）有次像素差異、列上文字沒變，不算畫面變化　對照圖 `{_rel(s.get('composite'))}`")
            elif s["status"] in ("missing", "size_mismatch"):
                L.append(f"- ⚠️ `{s['name']}` {s['status']}：{s.get('note', '')}")
        news = [s for s in vis.get("screens", []) if s["status"] == "new"]
        if news:
            L.append(f"- 新畫面（沒有 Before）：{len(news)} 張")
        warn = []
        for s in vis.get("screens", []):
            for a in s.get("anomalies", []):
                if a["severity"] in ("warning", "error"):
                    warn.append((not a.get("new", True), s["name"], a))
        if warn:
            L.append("")
            L.append("**版面檢查**（新出現的在前）")
            for old, name, a in sorted(warn, key=lambda x: x[0])[:30]:
                L.append(f"- {'原本就有' if old else '新'}｜`{name}`｜{a['message']}")
        if vis.get("galleries"):
            L.append(f"- 全部畫面縮圖：{'、'.join(f'`{_rel(g)}`' for g in vis['galleries'])}")
        L.append("")
    media = res.get("media") or {}
    if media.get("sheets"):
        L.append("## 動畫與手勢錄影")
        L.append("")
        L.append("模擬器錄影只能看版面與狀態是否正確，不代表實機的流暢度或效能。")
        for s in media["sheets"]:
            L.append(f"- `{s['test'].split('/')[-1]}`（{s['result']}）影片 `{s['video']}` {s['start']:.1f}–{s['end']:.1f}s，關鍵畫面 `{s['contact_sheet']}`")
        L.append("")
    L.append("## 各階段時間")
    L.append("")
    L.append("| 階段 | 結果 | 耗時 |")
    L.append("|---|---|---|")
    for t in r["stages"]:
        L.append(f"| {t['name']} | {t['status']} | {_fmt_s(t['duration_s'])} |")
    L.append(f"| 各階段加總 | | {_fmt_s(r['duration']['stages_total_s'])} |")
    if r["duration"].get("wall_s"):
        L.append(f"| 實際經過（模擬器設定與編譯同時進行） | | {_fmt_s(r['duration']['wall_s'])} |")
    L.append("")
    L.append(f"成本：{r['duration']['cost_note']}。")
    L.append("")
    if r["artifacts"]:
        L.append("## Artifacts")
        L.append("")
        for a in r["artifacts"]:
            L.append(f"- [{a['name']}]({a.get('url')})：{a.get('contents', '')}（保留到 {a.get('expires_at', '?')}）")
        L.append("")
    L.append("## 需要實機測試")
    L.append("")
    for x in r["needs_real_device"]:
        L.append(f"- {x}")
    L.append("")
    if r["open_issues"]:
        L.append("## 尚未解決")
        L.append("")
        for x in r["open_issues"]:
            L.append(f"- {x}")
        L.append("")
    return "\n".join(L)


def _rel(p):
    if not p:
        return p
    m = re.search(r"ios-test-out/(.*)$", str(p))
    return m.group(1) if m else p


def write(out: Path, cfg: dict) -> dict:
    report = build_report(out, cfg)
    md = render_md(report)
    rdir = out / "report"
    save_json(rdir / "report.json", report)
    (rdir / "report.md").write_text(md, encoding="utf-8")
    return report
