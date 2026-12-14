#!/usr/bin/env python3
"""Toolbox iOS 共用測試框架的命令列入口。CI（ios-test-app.yml）和 Claude Code 都用它。

CI 依序：plan → setup → build → test → media → visual → report → (上傳 artifact) → artifacts → report → publish → gate
Claude Code：fetch（下載某次 run 的報告、截圖、Diff 與錄影關鍵畫面來看）

每一步都只寫狀態檔、不因為測試失敗就提早結束，最後由 gate 決定 job 成敗；所以失敗時截圖、錄影、log 一定會上傳。
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time
import traceback
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from common import (ROOT, Timings, app_config, device_config, gh_annotation, load_json, log, now_iso,  # noqa: E402
                    read_status, run, save_json, write_status)

DEFAULT_OUT = ROOT / "ios-test-out"


def out_dir(args) -> Path:
    p = Path(args.out or DEFAULT_OUT)
    p.mkdir(parents=True, exist_ok=True)
    return p


def gh_output(**kv):
    path = os.environ.get("GITHUB_OUTPUT")
    if not path:
        return
    with open(path, "a", encoding="utf-8") as f:
        for k, v in kv.items():
            f.write(f"{k}={v}\n")


def udid_of(out: Path) -> str | None:
    env = load_json(out / "env.json", {})
    return (env.get("device") or {}).get("udid")


# ---------- plan ----------

def cmd_plan(args):
    import plan as planner
    out = out_dir(args)
    tests = [t.strip() for t in (args.tests or "").split(",") if t.strip()] or None
    if args.repo:
        res = planner.plan_repo(head=args.head, before=args.before, event=args.event, ref=args.ref,
                                requested_level=args.level, only_app=None, explicit_tests=tests)
        print(json.dumps(res, ensure_ascii=False, indent=2))
        matrix = [a["app"] for a in res["apps"]]
        cfgs_all = __import__("common").app_configs()
        if args.event == "workflow_dispatch":
            # 手動：指定的 App，或全部已接入的
            matrix = sorted(cfgs_all) if args.app in (None, "", "all") else [args.app]
            gh_output(apps=json.dumps(matrix), any=str(bool(matrix)).lower())
            return 0
        if args.exclude_apps_changed_in_own_workflow:
            # 改到 App 自己資料夾時，該 App 的 workflow 會跑，這裡不重複
            cfgs = __import__("common").app_configs()
            own = {k for k, c in cfgs.items()
                   if any(planner.match_any(f, [f"{c['dir']}/**"]) for f in res["changed_files"])}
            matrix = [m for m in matrix if m not in own]
        gh_output(apps=json.dumps(matrix), any=str(bool(matrix)).lower())
        return 0
    with Timings(out).stage("分流") as st:
        res = planner.plan_repo(head=args.head, before=args.before, event=args.event, ref=args.ref,
                                requested_level=args.level, only_app=args.app, explicit_tests=tests)
        app_plan = next((a for a in res["apps"] if a["app"] == args.app), None)
        if app_plan is None:
            cfg = app_config(args.app)
            app_plan = planner.build_selection(cfg, "smoke", set(), False, ["沒有偵測到變更 → 冒煙測試"])
        res["app_plan"] = app_plan
        save_json(out / "plan.json", res)
        st["detail"] = app_plan["level"]
    log(f"分流：{args.app} → {app_plan['level']}")
    for r in app_plan["reasons"]:
        log(f"  - {r}")
    log(f"  UI：{app_plan['ui_tests']}")
    log(f"  手勢：{app_plan['gesture_tests']}")
    log(f"  變體：{[(v['name'], len(v['tests'])) for v in app_plan['variants']]}")
    gh_output(level=app_plan["level"])
    return 0


# ---------- setup / build ----------

def cmd_setup(args):
    import simulator
    out = out_dir(args)
    with Timings(out).stage("模擬器設定") as st:
        try:
            env = simulator.setup(out)
            write_status(out, "setup", {"status": "passed", "device": env["device"]})
        except Exception as exc:  # noqa: BLE001 — 任何錯都要寫進報告
            msg = str(exc)
            gh_annotation("error", f"模擬器設定失敗：{msg}")
            write_status(out, "setup", {"status": "failed", "error": msg, "trace": traceback.format_exc()[-2000:]})
            st["status"], st["detail"] = "failed", msg
    return 0


def cmd_build(args):
    import xctest
    out = out_dir(args)
    cfg = app_config(args.app)
    if read_status(out, "setup", {}).get("status") != "passed":
        write_status(out, "build", {"stage": "build", "status": "skipped", "reason": "模擬器沒有設定好"})
        return 0
    with Timings(out).stage("編譯（build-for-testing）") as st:
        if cfg.get("xcodegen"):
            res = run(["xcodegen", "generate"], cwd=ROOT / cfg["dir"], timeout=600)
            if res.returncode != 0:
                write_status(out, "build", {"stage": "build", "status": "failed", "category": "code",
                                            "errors": [res.stderr[-1500:] or res.stdout[-1500:]]})
                st["status"] = "failed"
                return 0
        status = xctest.build_for_testing(cfg, udid_of(out), out, derived_dir(out))
        st["status"] = status["status"]
    return 0


def derived_dir(out: Path) -> Path:
    return Path(os.environ.get("TOOLBOX_DERIVED_DATA") or (ROOT / "build-test"))


# ---------- test ----------

def cmd_test(args):
    import simulator
    import xctest
    out = out_dir(args)
    cfg = app_config(args.app)
    plan = load_json(out / "plan.json", {})["app_plan"]
    udid = udid_of(out)
    timings = Timings(out)
    device = device_config()

    def reboot(u):
        simulator.shutdown(u)
        simulator.boot(u)
        simulator.override_status_bar(u, device["status_bar"])

    only = set(args.only.split(",")) if args.only else None

    def want(name):
        return only is None or name in only

    if want("unit"):
        with timings.stage("單元測試") as st:
            s = xctest.run_pass(cfg, {"name": "unit", "kind": "unit", "tests": plan["unit_tests"]},
                                udid, out, derived_dir(out), simulator=reboot)
            st["status"] = s["status"]
    for v in plan["variants"]:
        name = f"ui-{v['name']}"
        if not want(name) and not want("ui"):
            continue
        with timings.stage(f"UI 測試（{v['name']}）") as st:
            if udid:
                simulator.set_appearance(udid, v.get("appearance", "light"))
                simulator.set_content_size(udid, v.get("content_size", device.get("content_size_default", "large")))
            s = xctest.run_pass(cfg, {"name": name, "kind": "ui", "variant": v["name"], "tests": v["tests"],
                                      "appearance": v.get("appearance"), "content_size": v.get("content_size")},
                                udid, out, derived_dir(out), simulator=reboot)
            st["status"] = s["status"]
        if udid:
            simulator.set_appearance(udid, "light")
            simulator.set_content_size(udid, device.get("content_size_default", "large"))
    if want("gesture"):
        with timings.stage("手勢與動畫（錄影）") as st:
            s = xctest.run_pass(cfg, {"name": "gesture", "kind": "gesture", "variant": "gesture",
                                      "tests": plan["gesture_tests"]},
                                udid, out, derived_dir(out),
                                recorder=simulator.Recorder if plan.get("record_gestures") else None,
                                simulator=reboot)
            st["status"] = s["status"]
    # 這次截圖的身分證：下一次拿來當 Before 時核對裝置
    env = load_json(out / "env.json", {})
    save_json(out / "screens" / "meta.json", {
        "app": cfg["app"], "version": plan.get("version"), "commit": os.environ.get("TOOLBOX_SHA") or os.environ.get("GITHUB_SHA"),
        "branch": os.environ.get("TOOLBOX_BRANCH") or os.environ.get("GITHUB_REF_NAME"), "run_id": os.environ.get("GITHUB_RUN_ID"),
        "created_at": now_iso(), "approved": False, "device": env.get("device"), "level": plan["level"]})
    return 0


# ---------- media / visual ----------

def cmd_media(args):
    import media
    out = out_dir(args)
    g = read_status(out, "gesture")
    if not g or not any(a.get("video") for a in g.get("attempts", [])):
        save_json(out / "media.json", {"sheets": [], "note": "這次沒有錄影"})
        return 0
    with Timings(out).stage("錄影關鍵畫面") as st:
        try:
            sheets = media.contact_sheets(out, g)
            save_json(out / "media.json", {"sheets": sheets})
            st["detail"] = f"{len(sheets)} 張"
        except Exception as exc:  # noqa: BLE001
            save_json(out / "media.json", {"sheets": [], "error": str(exc)})
            st["status"], st["detail"] = "error", str(exc)
    return 0


def cmd_visual(args):
    import media
    import store
    import visual
    out = out_dir(args)
    cfg = app_config(args.app)
    plan = load_json(out / "plan.json", {})["app_plan"]
    if not plan.get("visual") and not args.force:
        write_status(out, "visual", {"status": "skipped", "reason": f"等級 {plan['level']} 不跑視覺回歸"})
        return 0
    device = device_config()
    env = load_json(out / "env.json", {})
    with Timings(out).stage("視覺比對") as st:
        try:
            before_dir = Path(args.before_dir) if args.before_dir else out / "before"
            if args.before_dir:
                before = {"source": {"kind": "本機資料夾", "path": str(before_dir)}, "comparable": True}
            else:
                before = store.fetch_before(cfg["app"], before_dir, env,
                                            branch=os.environ.get("TOOLBOX_BRANCH") or os.environ.get("GITHUB_REF_NAME", ""),
                                            sha=os.environ.get("TOOLBOX_SHA") or os.environ.get("GITHUB_SHA", ""),
                                            run_id=os.environ.get("GITHUB_RUN_ID"),
                                            before_run_id=args.before_run or os.environ.get("TOOLBOX_BEFORE_RUN") or None)
            save_json(out / "before.json", before)
            log(f"Before：{before.get('source')} {before.get('reason') or ''}")
            after_root = out / "screens"
            pngs = [p for p in after_root.rglob("*.png") if "gesture" not in p.parts]
            ocr_a, ocr_b = {}, {}
            if not args.no_ocr and sys.platform == "darwin":
                ocr_a = media.run_ocr(out, pngs, device["screen_points"]["scale"], out / "ocr-after.json")
                if before.get("comparable"):
                    ocr_b = media.run_ocr(out, list(before_dir.rglob("*.png")), device["screen_points"]["scale"],
                                          out / "ocr-before.json")
            res = visual.compare_dirs(before_dir if before.get("comparable") else None, after_root, out / "visual",
                                      device, cfg, ocr_a, ocr_b)
            # 路徑改成相對 out，報告和 artifact 裡才看得懂
            text = json.dumps(res, ensure_ascii=False).replace(str(out) + "/", "")
            save_json(out / "visual" / "visual.json", json.loads(text))
            write_status(out, "visual", {"status": "passed", "counts": res["counts"]})
            st["detail"] = json.dumps(res["counts"], ensure_ascii=False)
        except Exception as exc:  # noqa: BLE001
            gh_annotation("warning", f"視覺比對出錯：{exc}")
            write_status(out, "visual", {"status": "error", "error": str(exc), "trace": traceback.format_exc()[-2000:]})
            st["status"], st["detail"] = "error", str(exc)
    return 0


# ---------- report / artifacts / publish / gate ----------

def cmd_report(args):
    import report
    out = out_dir(args)
    cfg = app_config(args.app)
    r = report.write(out, cfg)
    md = (out / "report" / "report.md").read_text()
    # 給 AI 看的重點圖片：變動的對照圖、總覽縮圖、錄影關鍵畫面、失敗截圖
    keep = out / "report" / "images"
    keep.mkdir(parents=True, exist_ok=True)
    import shutil
    for s in r["results"]["visual"].get("screens", []):
        if s.get("composite") and (out / s["composite"]).exists():
            shutil.copy(out / s["composite"], keep / Path(s["composite"]).name)
    for g in r["results"]["visual"].get("galleries", []):
        if (out / g).exists():
            shutil.copy(out / g, keep / Path(g).name)
    for sh in (r["results"].get("media") or {}).get("sheets", []):
        if (out / sh["contact_sheet"]).exists():
            shutil.copy(out / sh["contact_sheet"], keep / Path(sh["contact_sheet"]).name)
    for f in r["failures"]:
        if f.get("screenshot") and (out / f["screenshot"]).exists():
            shutil.copy(out / f["screenshot"], keep / f"{f['stage']}-{Path(f['screenshot']).name}")
    if args.summary and os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
            f.write(md[:900_000] + "\n")
    print(md)
    return 0


def cmd_artifacts(args):
    out = out_dir(args)
    arts = load_json(out / "artifacts.json", [])
    for spec in args.add or []:
        item = dict(kv.split("=", 1) for kv in spec.split("|") if "=" in kv)
        if not item.get("url"):
            continue
        arts = [a for a in arts if a["name"] != item["name"]] + [item]
    save_json(out / "artifacts.json", arts)
    return 0


def cmd_publish(args):
    import store
    out = out_dir(args)
    r = load_json(out / "report" / "report.json")
    md = (out / "report" / "report.md").read_text()
    links = store.publish_report(args.app, r, md, out)
    if links:
        log("報告已發佈：")
        for k, v in links.items():
            log(f"  {v}")
        if os.environ.get("GITHUB_STEP_SUMMARY"):
            with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
                f.write("\n### 結構化報告（公開網址）\n\n" + "\n".join(f"- {v}" for v in links.values()) + "\n")
    return 0


def cmd_gate(args):
    out = out_dir(args)
    r = load_json(out / "report" / "report.json")
    if not r:
        gh_annotation("error", "沒有產生報告")
        return 1
    v = r["verdict"]
    log(v["summary"])
    bad = []
    if not v["setup_ok"]:
        bad.append("模擬器設定失敗")
    if not v["build_ok"]:
        bad.append("編譯失敗")
    for key, label in (("unit_ok", "單元測試"), ("ui_ok", "UI 測試"), ("gesture_ok", "手勢測試")):
        if v[key] is False:
            bad.append(f"{label}失敗")
    if v["visual_status"] in ("changes", "anomalies"):
        gh_annotation("warning", "視覺回歸有變化或新的版面警告，需要人工確認（不會自動更新基準）")
    if v["flaky_tests"]:
        gh_annotation("warning", f"{v['flaky_tests']} 個測試第一次失敗、重試才過")
    if bad:
        gh_annotation("error", "、".join(bad) + "（截圖、錄影、log 都已上傳）")
        return 1
    return 0


# ---------- 給 Claude Code：下載結果 ----------

def cmd_fetch(args):
    """下載某次 run 的報告（＋選用的截圖、Diff、錄影）並列出要看的圖。"""
    import store
    app = args.app
    dest = Path(args.out or f"/tmp/ios-test-{app}")
    if args.run:
        run_id = args.run
    else:
        arts = store.artifacts_named(f"ios-test-{app}-report")
        if args.branch:
            arts = [a for a in arts if a["workflow_run"].get("head_branch") == args.branch]
        if not arts:
            print(f"找不到 {app} 的報告 artifact")
            return 1
        run_id = arts[0]["workflow_run"]["id"]
    wanted = {f"ios-test-{app}-report"}
    if args.with_visual or args.all:
        wanted.add(f"ios-test-{app}-visual")
    if args.all:
        wanted |= {f"ios-test-{app}-screens", f"ios-test-{app}-videos", f"ios-test-{app}-logs"}
    got = []
    for a in store.run_artifacts(run_id):
        if a["name"] in wanted and not a.get("expired"):
            store.download_artifact(a["id"], dest / a["name"])
            got.append(a["name"])
    print(f"run {run_id}：下載 {', '.join(got) or '（沒有）'} 到 {dest}")
    rep = dest / f"ios-test-{app}-report" / "report.md"
    if rep.exists():
        print(rep.read_text())
    imgs = sorted((dest / f"ios-test-{app}-report" / "images").glob("*.png"))
    if imgs:
        print("\n要看的圖（用 Read 開）：")
        for p in imgs:
            print(f"  {p}")
    return 0


def cmd_promote(args):
    """把某次 run 的截圖設成核准基準（只由使用者手動觸發的 workflow 呼叫）。"""
    import store
    tmp = out_dir(args) / "promote"
    arts = [a for a in store.run_artifacts(args.run) if a["name"] == f"ios-test-{args.app}-screens"]
    if not arts:
        print("那次 run 沒有截圖 artifact")
        return 1
    store.download_artifact(arts[0]["id"], tmp / "screens")
    meta = load_json(tmp / "screens" / "meta.json", {})
    meta.update(approved=True, approved_at=now_iso(), approved_by=os.environ.get("GITHUB_ACTOR"), source_run=args.run)
    save_json(tmp / "screens" / "meta.json", meta)
    import shutil
    zip_base = tmp / args.app
    shutil.make_archive(str(zip_base), "zip", tmp / "screens")
    if run(["gh", "release", "view", store.BASELINE_TAG, "-R", store.REPO]).returncode != 0:
        run(["gh", "release", "create", store.BASELINE_TAG, "-R", store.REPO, "--prerelease",
             "--title", "iOS 視覺回歸核准基準", "--notes", "只由使用者手動觸發 ios-test.yml（promote_run）更新。"], check=True)
    run(["gh", "release", "upload", store.BASELINE_TAG, "-R", store.REPO, "--clobber", f"{zip_base}.zip"], check=True)
    print(f"已把 run {args.run} 的截圖設為 {args.app} 的核准基準")
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--out", help="輸出資料夾（預設 repo 根目錄的 ios-test-out）")
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("plan", help="依 git diff 分流")
    s.add_argument("--app")
    s.add_argument("--repo", action="store_true", help="全 repo：輸出受影響 App 清單（GITHUB_OUTPUT apps）")
    s.add_argument("--exclude-apps-changed-in-own-workflow", action="store_true")
    s.add_argument("--head", default="HEAD")
    s.add_argument("--before", default=os.environ.get("TOOLBOX_BEFORE"))
    s.add_argument("--event", default=os.environ.get("GITHUB_EVENT_NAME", "push"))
    s.add_argument("--ref", default=os.environ.get("GITHUB_REF", ""))
    s.add_argument("--level", default="auto")
    s.add_argument("--tests", default="", help="逗號分隔，直接指定要跑的測試")
    s.set_defaults(fn=cmd_plan)

    for name, fn in (("setup", cmd_setup), ("media", cmd_media), ("publish", cmd_publish), ("gate", cmd_gate)):
        s = sub.add_parser(name)
        s.add_argument("--app")
        s.set_defaults(fn=fn)
    s = sub.add_parser("build")
    s.add_argument("--app", required=True)
    s.set_defaults(fn=cmd_build)
    s = sub.add_parser("test")
    s.add_argument("--app", required=True)
    s.add_argument("--only", help="只跑某幾輪：unit,ui,gesture,ui-dark…")
    s.set_defaults(fn=cmd_test)
    s = sub.add_parser("visual")
    s.add_argument("--app", required=True)
    s.add_argument("--before-dir")
    s.add_argument("--before-run")
    s.add_argument("--no-ocr", action="store_true")
    s.add_argument("--force", action="store_true")
    s.set_defaults(fn=cmd_visual)
    s = sub.add_parser("report")
    s.add_argument("--app", required=True)
    s.add_argument("--summary", action="store_true", help="同時寫進 GitHub step summary")
    s.set_defaults(fn=cmd_report)
    s = sub.add_parser("artifacts")
    s.add_argument("--add", action="append", help="name=…|url=…|retention_days=…|contents=…")
    s.set_defaults(fn=cmd_artifacts)
    s = sub.add_parser("fetch", help="（Claude Code 用）下載 run 的報告與圖片")
    s.add_argument("--app", required=True)
    s.add_argument("--run")
    s.add_argument("--branch")
    s.add_argument("--with-visual", action="store_true")
    s.add_argument("--all", action="store_true")
    s.set_defaults(fn=cmd_fetch)
    s = sub.add_parser("promote", help="（只限使用者手動觸發）把某次 run 的截圖設成核准基準")
    s.add_argument("--app", required=True)
    s.add_argument("--run", required=True)
    s.set_defaults(fn=cmd_promote)

    args = p.parse_args(argv)
    t0 = time.monotonic()
    code = args.fn(args)
    log(f"[{args.cmd}] {time.monotonic() - t0:.1f}s")
    return code


if __name__ == "__main__":
    sys.exit(main())
