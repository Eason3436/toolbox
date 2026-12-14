"""智慧測試分流：從 git diff 判斷改了哪些 App、哪些功能，決定測試等級與要跑的測試。

等級（由小到大）：
  smoke      單元測試＋冒煙 UI 測試（只改文件等）
  targeted   單元測試＋受影響功能的 UI 測試＋冒煙（一般功能修改、Bug 修正）
  ui         targeted＋視覺回歸（淺色＋深色）
  animation  ui＋手勢／動畫測試與錄影
  full       全部 UI 測試＋手勢錄影＋淺深色視覺回歸（重大版本、共用元件、無法判斷時）
  release    full＋大字級視覺回歸（正式版本：main 上改了版本號）

原則：判斷不出影響範圍就擴大，不略過。
"""
from __future__ import annotations

import re
import subprocess

from common import ROOT, app_configs, match_any

LEVELS = ["smoke", "targeted", "ui", "animation", "full", "release"]

ANIMATION_RE = re.compile(
    r"withAnimation|\.animation\(|\.transition\(|matchedGeometryEffect|matchedTransitionSource|"
    r"navigationTransition|glassEffect|GlassEffectContainer|\.gesture\(|simultaneousGesture|highPriorityGesture|"
    r"DragGesture|MagnifyGesture|MagnificationGesture|RotateGesture|LongPressGesture|SpatialTapGesture|"
    r"onLongPressGesture|\.spring|interactiveSpring|phaseAnimator|keyframeAnimator|scrollTransition|"
    r"\.sheet\(|presentationDetents|fullScreenCover|\.popover\(|confirmationDialog|"
    r"scrollDismissesKeyboard|\.focused\(|FocusState|scrollPosition|ScrollViewReader|scrollTo\(|"
    r"contentTransition|symbolEffect|sensoryFeedback|UIViewPropertyAnimator|CABasicAnimation|CASpringAnimation"
)
BUGFIX_RE = re.compile(r"\b(fix|fixes|fixed|bug|hotfix|regression)\b|修正|修復|修好|修掉|修了|修 bug", re.I)
FRAMEWORK_GLOBS = [".github/ios-test/**", ".github/workflows/ios-test.yml", ".github/workflows/ios-test-app.yml"]
TEST_FUNC_RE = re.compile(r"^\s*(?:@MainActor\s+)?(?:override\s+)?func\s+(test\w*)\s*\(")
ANY_FUNC_RE = re.compile(r"^\s*(?:@\w+\s+)*(?:(?:private|fileprivate|internal|public|static|override|final|nonisolated)\s+)*func\s+(\w+)")
CLASS_RE = re.compile(r"^\s*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase")


def level_index(level: str) -> int:
    return LEVELS.index(level)


def max_level(a: str, b: str) -> str:
    return a if level_index(a) >= level_index(b) else b


# ---------- git ----------

def git(*args, check=True) -> str:
    res = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)
    if check and res.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} 失敗：{res.stderr.strip()}")
    return res.stdout


def resolve_base(head: str, before: str | None, base_branch: str = "main") -> str | None:
    """push 用 github.event.before；新分支或手動觸發用和 main 的 merge-base。"""
    zero = before is None or before == "" or set(before) == {"0"}
    if not zero and subprocess.run(["git", "cat-file", "-e", f"{before}^{{commit}}"], cwd=ROOT,
                                   capture_output=True).returncode == 0:
        return before
    for ref in (f"origin/{base_branch}", base_branch):
        res = subprocess.run(["git", "merge-base", ref, head], cwd=ROOT, capture_output=True, text=True)
        if res.returncode == 0:
            mb = res.stdout.strip()
            if mb and mb != git("rev-parse", head).strip():
                return mb
    # head 就是 main：跟上一個 commit 比
    res = subprocess.run(["git", "rev-parse", f"{head}~1"], cwd=ROOT, capture_output=True, text=True)
    return res.stdout.strip() or None


def changed_files(base: str | None, head: str) -> list[str]:
    if not base:
        return []
    return [l for l in git("diff", "--name-only", base, head).splitlines() if l.strip()]


def file_diff(base: str, head: str, path: str) -> str:
    return git("diff", "-U0", base, head, "--", path, check=False)


def commit_messages(base: str | None, head: str) -> str:
    """只取每個 commit 的標題行：內文常提到「修正循環」之類的字，會誤判成 Bug 修正。"""
    if not base:
        return git("log", "-1", "--format=%s", head, check=False)
    return git("log", "--format=%s", f"{base}..{head}", check=False)


def file_at(rev: str, path: str) -> str | None:
    res = subprocess.run(["git", "show", f"{rev}:{path}"], cwd=ROOT, capture_output=True, text=True)
    return res.stdout if res.returncode == 0 else None


# ---------- 判斷 ----------

def marketing_version(text: str | None, key="MARKETING_VERSION") -> str | None:
    if not text:
        return None
    m = re.search(rf"{key}\s*[:=]\s*\"?([0-9][0-9.]*)\"?", text)
    return m.group(1) if m else None


def version_change(old: str | None, new: str | None) -> str | None:
    """回傳 'major'（第一或第二碼變了）、'patch' 或 None。"""
    if not old or not new or old == new:
        return None
    o = (old.split(".") + ["0", "0"])[:2]
    n = (new.split(".") + ["0", "0"])[:2]
    return "major" if o != n else "patch"


def changed_test_methods(diff_text: str, new_source: str | None) -> tuple[set[str], bool]:
    """從 -U0 diff 的新檔行號，找出被改到的 test 方法。改到非 test 的 helper → 第二個值 True（整個檔案都要跑）。"""
    if new_source is None:
        return set(), True
    lines = new_source.splitlines()
    owner = [None] * (len(lines) + 2)   # 行號 → (class, func)
    cls, func = None, None
    for i, line in enumerate(lines, start=1):
        m = CLASS_RE.match(line)
        if m:
            cls, func = m.group(1), None
        m = ANY_FUNC_RE.match(line)
        if m:
            func = m.group(1)
        owner[i] = (cls, func)
    touched, helper = set(), False
    for m in re.finditer(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@", diff_text, re.M):
        start, count = int(m.group(1)), int(m.group(2) or "1")
        rng = range(start, start + max(count, 1))
        for ln in rng:
            if 1 <= ln <= len(lines):
                c, f = owner[ln]
                if f and f.startswith("test") and c:
                    touched.add(f"{c}/{f}")
                else:
                    helper = True
    return touched, helper


def _tests_for_feature(cfg, feature) -> list[str]:
    return list(cfg.get("features", {}).get(feature, {}).get("ui_tests", []))


def plan_for_app(cfg: dict, files: list[str], *, diff_of=None, source_of=None, messages: str = "",
                 event: str = "push", ref: str = "", requested_level: str = "auto",
                 version_old=None, version_new=None, framework_changed=False, explicit_tests=None) -> dict:
    """純函式：給檔案清單與 diff，回傳這個 App 的測試計畫。diff_of(path)、source_of(path) 由呼叫端提供。"""
    diff_of = diff_of or (lambda p: "")
    source_of = source_of or (lambda p: None)
    reasons: list[str] = []
    level = "smoke"
    affected: set[str] = set()
    expand_all = False
    animation = False
    ui_touched = False
    features_hit: set[str] = set()
    buckets: dict[str, list[str]] = {k: [] for k in ("shared", "test_helper", "tests", "unit", "expand", "unknown")}

    app_files = [f for f in files if match_any(f, cfg.get("paths", [])) or match_any(f, cfg.get("shared_paths", []))]
    test_dirs = cfg.get("test_globs", [])
    ui_test_dirs = cfg.get("ui_test_globs", [])

    for f in app_files:
        matched = False
        if match_any(f, cfg.get("shared_paths", [])):
            buckets["shared"].append(f)
            expand_all = True
            matched = True
        if match_any(f, ui_test_dirs):
            matched = True
            if not f.endswith(".swift"):
                continue
            touched, helper = changed_test_methods(diff_of(f), source_of(f))
            target = cfg.get("ui_test_target")
            if helper:
                cls = re.sub(r"\.swift$", "", f.rsplit("/", 1)[-1])
                affected.add(f"{target}/{cls}")
                buckets["test_helper"].append(cls)
            for t in sorted(touched):
                affected.add(f"{target}/{t}")
            buckets["tests"].extend(sorted(touched))
            level = max_level(level, "targeted")
        elif match_any(f, test_dirs):
            matched = True
            level = max_level(level, "smoke")
            buckets["unit"].append(f)
        for name, feat in cfg.get("features", {}).items():
            if match_any(f, feat.get("paths", [])):
                matched = True
                features_hit.add(name)
                affected.update(_tests_for_feature(cfg, name))
                level = max_level(level, "targeted")
        if match_any(f, cfg.get("expand_globs", [])):
            matched = True
            expand_all = True
            buckets["expand"].append(f)
        if match_any(f, cfg.get("ui_globs", [])):
            ui_touched = True
        if match_any(f, cfg.get("docs_globs", [])):
            matched = True
        if not matched:
            expand_all = True
            buckets["unknown"].append(f)
        if f.endswith(".swift") and ANIMATION_RE.search(_changed_lines(diff_of(f))):
            animation = True

    def ex(items):
        items = sorted(set(items))
        return "、".join(items[:3]) + (f" 等 {len(items)} 個" if len(items) > 3 else "")
    if buckets["shared"]:
        reasons.append(f"改到跨 App 共用的檔案（{ex(buckets['shared'])}）→ 這個 App 全部 UI 測試")
    if buckets["expand"]:
        reasons.append(f"改到會影響整個 App 的檔案（{ex(buckets['expand'])}）→ 全部 UI 測試")
    if buckets["unknown"]:
        reasons.append(f"有檔案對不到任何功能（{ex(buckets['unknown'])}）→ 無法判斷影響範圍，擴大成全部 UI 測試")
    if buckets["test_helper"]:
        reasons.append(f"UI 測試的共用輔助函式有改 → 跑整個 {ex(buckets['test_helper'])}")
    if buckets["tests"]:
        reasons.append(f"改到的 UI 測試：{ex(buckets['tests'])}")
    if buckets["unit"]:
        reasons.append(f"改到單元測試（{ex(buckets['unit'])}）")
    if features_hit:
        reasons.append(f"受影響功能：{', '.join(sorted(features_hit))}")
    if ui_touched:
        level = max_level(level, "ui")
        reasons.append("介面檔案有改 → 視覺回歸")
    if animation:
        level = max_level(level, "animation")
        reasons.append("改到動畫／手勢／面板／鍵盤相關程式 → 手勢測試＋錄影")
    if BUGFIX_RE.search(messages or ""):
        level = max_level(level, "targeted")
        reasons.append("commit 訊息是 Bug 修正 → 跑受影響功能的回歸測試")
    if expand_all:
        level = max_level(level, "full" if ui_touched else "targeted")
    vc = version_change(version_old, version_new)
    if vc == "major":
        level = max_level(level, "full")
        reasons.append(f"版本 {version_old} → {version_new}（大版本或新功能）→ 完整測試")
    if vc and event == "push" and ref in ("refs/heads/main", "main"):
        level = "release"
        reasons.append(f"main 上的版本更新 {version_old} → {version_new} → 正式版本：完整測試＋視覺驗證")
    if framework_changed:
        level = max_level(level, "animation")
        reasons.append("測試框架本身有改 → 驗證截圖、視覺比對、錄影流程")
    if not app_files and not framework_changed:
        reasons.append("沒有改到這個 App（手動觸發或共用設定）→ 冒煙測試")

    if requested_level and requested_level != "auto":
        if requested_level not in LEVELS:
            raise SystemExit(f"不認得的等級：{requested_level}")
        reasons.append(f"手動指定等級：{requested_level}")
        level = requested_level

    return build_selection(cfg, level, affected, expand_all, reasons, explicit_tests)


def _changed_lines(diff_text: str) -> str:
    return "\n".join(l[1:] for l in diff_text.splitlines()
                     if (l.startswith("+") or l.startswith("-")) and not l.startswith(("+++", "---")))


def build_selection(cfg, level, affected, expand_all, reasons, explicit_tests=None) -> dict:
    smoke = list(cfg.get("smoke_tests", []))
    all_ui = list(cfg.get("ui_tests", []))
    gesture_all = list(cfg.get("gesture_tests", []))
    visual = list(cfg.get("visual_tests", []))
    gesture_prefixes = tuple(gesture_all)

    if explicit_tests:
        ui = [t for t in explicit_tests if not t.startswith(gesture_prefixes)]
        gesture = [t for t in explicit_tests if t.startswith(gesture_prefixes)]
        reasons.append(f"手動指定測試：{', '.join(explicit_tests)}")
    else:
        if level in ("full", "release") or expand_all:
            ui = all_ui
        else:
            ui = _dedupe(smoke + sorted(t for t in affected if not t.startswith(gesture_prefixes)))
        gesture = sorted(t for t in affected if t.startswith(gesture_prefixes))
        if level in ("full", "release") or (level == "animation" and not gesture):
            gesture = gesture_all

    variants = []
    for v in cfg.get("variants", [{"name": "light", "appearance": "light"}]):
        if v.get("levels") and level not in v["levels"]:
            continue
        if v["name"] == "light":
            variants.append({**v, "tests": ui})       # 淺色就是主要那一輪，截圖直接用
            continue
        if level in ("smoke", "targeted"):
            continue
        if v.get("tests"):
            tests = list(v["tests"])
        elif level in ("full", "release"):
            tests = visual
        else:
            tests = [t for t in visual if _covers(ui, t)] or [t for t in visual if _covers(smoke, t)] or visual[:1]
        variants.append({**v, "tests": tests})

    return {
        "app": cfg["app"],
        "name": cfg.get("name", cfg["app"]),
        "level": level,
        "reasons": _dedupe(reasons),
        "unit_tests": list(cfg.get("unit_tests", [])),
        "ui_tests": ui,
        "gesture_tests": gesture,
        "record_gestures": bool(gesture),
        "visual": level not in ("smoke", "targeted"),
        "variants": variants,
    }


def _covers(selected: list[str], test: str) -> bool:
    """selected 裡有 test 本身，或有包含它的 class／target。"""
    return any(test == s or test.startswith(s + "/") for s in selected)


def _dedupe(items):
    seen, out = set(), []
    for x in items:
        if x not in seen:
            seen.add(x)
            out.append(x)
    return out


def plan_repo(head="HEAD", before=None, event="push", ref="", requested_level="auto", only_app=None,
              explicit_tests=None) -> dict:
    """整個 repo：找出受影響的 App，各自的計畫。"""
    base = resolve_base(head, before)
    files = changed_files(base, head)
    msgs = commit_messages(base, head)
    framework_changed = any(match_any(f, FRAMEWORK_GLOBS) for f in files)
    apps = []
    for key, cfg in app_configs().items():
        if only_app and only_app not in ("all", key):
            continue
        touches = any(match_any(f, cfg.get("paths", []) + cfg.get("shared_paths", [])) for f in files)
        if not (touches or framework_changed or only_app):
            continue
        vfile = cfg.get("version", {}).get("file")
        old = marketing_version(file_at(base, vfile)) if (base and vfile) else None
        new = marketing_version(file_at(head, vfile)) if vfile else None
        p = plan_for_app(
            cfg, files,
            diff_of=lambda f: file_diff(base, head, f) if base else "",
            source_of=lambda f: file_at(head, f),
            messages=msgs, event=event, ref=ref, requested_level=requested_level,
            version_old=old, version_new=new, framework_changed=framework_changed,
            explicit_tests=explicit_tests)
        p["version"] = new
        apps.append(p)
    return {"base": base, "head": git("rev-parse", head).strip(), "changed_files": files,
            "framework_changed": framework_changed, "apps": apps}
