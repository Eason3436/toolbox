"""全 repo 技術債審計：產生 docs/quality/baseline.json 與 baseline.md。

只讀不改。結果是「現況基準」，給人和 AI 看趨勢、排優先順序；PR 檢查不拿它擋人
（PR 檢查只看這次新增的行，見 check.py）。

外部工具（swift-format、jscpd、gitleaks、actionlint、zizmor、ruff）有裝就用，
沒裝就在報告寫「未執行」，不會假裝有結果。
"""

from __future__ import annotations

import collections
import json
import re
import subprocess
import tempfile
from pathlib import Path

from common import (
    APPS, DOC_PATH_SKIP, IDENTIFIER, ROOT, SYNCED_COPIES, App, app_for, doc_path_problems, git, is_test,
    is_vendored, read_text, swift_code_only, tracked_files, which,
)

LARGE_FILE = 500
VERY_LARGE_FILE = 800

# 只算非測試程式碼；數字是「出現幾次」，不是「幾個問題」。
RISK_PATTERNS: dict[str, tuple[str, str]] = {
    "force_try": (r"\btry!", "try!：失敗就當掉"),
    "force_cast": (r"\bas!", "as!：轉型失敗就當掉"),
    "fatal_error": (r"\bfatalError\(", "fatalError()"),
    "unchecked_sendable": (r"@unchecked\s+Sendable", "@unchecked Sendable：自己保證執行緒安全"),
    "nonisolated_unsafe": (r"nonisolated\(unsafe\)", "nonisolated(unsafe)"),
    "dispatch_queue": (r"\bDispatchQueue\.", "GCD（swiftui-pro 建議改 Swift Concurrency）"),
    "task_detached": (r"\bTask\.detached\b", "Task.detached（要確認是必要的）"),
    "sleep_nanoseconds": (r"sleep\(nanoseconds:", "Task.sleep(nanoseconds:)（舊 API）"),
    "foreground_color": (r"\.foregroundColor\(", ".foregroundColor()（已棄用）"),
    "string_format": (r"\bString\(format:", "String(format:)（swiftui-pro 建議 FormatStyle）"),
    "print": (r"(?<![\w.])print\(", "print()（正式版不該留）"),
}

COMPOSITION_ROOTS = {"App", "(根目錄)", "Debug"}
UI_LAYERS = {"Views", "Features", "UI", "DesignSystem", "Widget", "ShareExtension"}
LOWER_LAYERS = {
    "Models", "Services", "Data", "Core", "AI", "Audio", "Speech", "Engine", "Operations",
    "Drive", "Streaming", "Metadata", "Auth", "Util", "Shared", "Footprint",
}
# 系統用反射或 metadata 找到的型別：沒有在程式裡被引用不代表沒用。
SYSTEM_DISCOVERED = re.compile(
    r"@main|:\s*[^{]*\b(App|AppIntent|AppShortcutsProvider|AppEntity|AppEnum|EntityQuery|"
    r"Widget|WidgetBundle|ControlWidget|TimelineProvider|AppIntentTimelineProvider|"
    r"PreviewProvider|ActivityAttributes|UIApplicationDelegate|SetValueIntent|"
    r"LiveActivityIntent|AudioPlaybackIntent|ForegroundContinuableIntent|TipKit|Tip)\b"
)
TOP_LEVEL_DECL = re.compile(
    r"^(?:@[\w.]+(?:\([^)]*\))?\s+)*(?:(?:public|internal|package|final|open|nonisolated|indirect)\s+)*"
    r"(struct|class|enum|actor|protocol|typealias)\s+([A-Z]\w*)",
    re.M,
)
PRIVATE_DECL = re.compile(
    r"\b(?:private|fileprivate)\s+(?:(?:static|class|final|lazy|weak|override|nonisolated|"
    r"mutating|@\w+(?:\([^)]*\))?)\s+)*(func|var|let|struct|class|enum|actor|typealias)\s+([A-Za-z_]\w*)"
)


# ---------------------------------------------------------------- helpers


def swift_sources() -> list[str]:
    return [p for p in tracked_files() if p.endswith(".swift") and not is_vendored(p)]


def count_lines(text: str) -> tuple[int, int]:
    code = swift_code_only(text)
    code_lines = sum(1 for line in code.splitlines() if line.strip())
    return len(text.splitlines()), code_lines


def project_settings(app: App) -> dict:
    text = read_text(app.project) if app.project else None
    if not text:
        return {}

    def first(pattern: str) -> str | None:
        m = re.search(pattern, text, re.M)
        return m.group(1) if m else None

    packages = []
    block = re.search(r"^packages:\n((?:[ #].*\n|\n)*)", text, re.M)
    if block:
        for m in re.finditer(r"^  ([\w.-]+):\n((?:    .*\n|[ \t]*#.*\n)*)", block.group(1), re.M):
            body = m.group(2)
            url = re.search(r"url:\s*(\S+)", body)
            if not url:
                continue
            pin = "branch" if "branch:" in body else "revision" if "revision:" in body else "version"
            packages.append({"name": m.group(1), "url": url.group(1), "pin": pin})
    return {
        "swift_version": first(r'SWIFT_VERSION:\s*"?([\d.]+)'),
        "strict_concurrency": first(r"SWIFT_STRICT_CONCURRENCY:\s*(\w+)"),
        "deployment_target": first(r'iOS:\s*"?([\d.]+)'),
        "marketing_version": first(r'MARKETING_VERSION:\s*"?([\d.]+)'),
        "remote_packages": packages,
    }


def run(cmd: list[str], **kwargs) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, check=False, **kwargs)


# ---------------------------------------------------------------- analyses


def inventory(files: list[str]) -> dict:
    per_app: dict[str, dict] = {}
    for app in APPS:
        per_app[app.name] = {
            "files": 0, "test_files": 0, "lines": 0, "code_lines": 0, "test_lines": 0,
            "test_cases": 0, "large_files": [], "risks": collections.Counter(),
            "settings": project_settings(app),
        }
    risk_regex = {k: re.compile(v[0]) for k, v in RISK_PATTERNS.items()}
    for path in files:
        app = app_for(path)
        text = read_text(path)
        if not app or text is None:
            continue
        entry = per_app[app.name]
        total, code_lines = count_lines(text)
        if is_test(path):
            entry["test_files"] += 1
            entry["test_lines"] += total
            entry["test_cases"] += len(re.findall(r"\bfunc test\w*\(|@Test\b", text))
            continue
        entry["files"] += 1
        entry["lines"] += total
        entry["code_lines"] += code_lines
        if total >= LARGE_FILE:
            entry["large_files"].append({"path": path, "lines": total})
        code = swift_code_only(text)
        for key, regex in risk_regex.items():
            entry["risks"][key] += len(regex.findall(code))
    for entry in per_app.values():
        entry["large_files"].sort(key=lambda f: (-f["lines"], f["path"]))
        entry["risks"] = dict(sorted(entry["risks"].items()))
    return per_app


def swift_format_findings(files: list[str]) -> dict:
    tool = which("swift-format")
    if not tool:
        return {"status": "未執行：找不到 swift-format（Swift 6 工具鏈內建）"}
    config = ROOT / ".swift-format"
    sources = [p for p in files if not is_test(p)]
    counts: dict[str, collections.Counter] = collections.defaultdict(collections.Counter)
    rules = ("NeverForceUnwrap", "NeverUseForceTry", "NeverUseImplicitlyUnwrappedOptionals")
    for i in range(0, len(sources), 200):
        result = run([tool, "lint", "--configuration", str(config), "--parallel", *sources[i:i + 200]])
        for line in (result.stdout + result.stderr).splitlines():
            m = re.match(r"(.+?):\d+:\d+: \w+: \[(\w+)\]", line)
            if m and m.group(2) in rules:
                app = app_for(m.group(1))
                counts[app.name if app else "?"][m.group(2)] += 1
    return {"status": "ok", "per_app": {k: dict(sorted(v.items())) for k, v in sorted(counts.items())}}


def duplicates() -> dict:
    tool = which("jscpd")
    if not tool:
        return {"status": "未執行：找不到 jscpd"}
    with tempfile.TemporaryDirectory() as out:
        run([
            tool, "--silent", "--format", "swift", "--min-lines", "10", "--min-tokens", "80",
            "--ignore", "**/Vendor/**,**/.build/**,LedgerMagnet/**,.agents/**",
            "--reporters", "json", "--output", out, ".",
        ])
        report = Path(out) / "jscpd-report.json"
        if not report.exists():
            return {"status": "jscpd 沒有產生報告"}
        data = json.loads(report.read_text(encoding="utf-8"))
    synced = {p for group in SYNCED_COPIES for p in group}
    clones = []
    for c in data.get("duplicates", []):
        a, b = c["firstFile"]["name"], c["secondFile"]["name"]
        if a in synced and b in synced:
            continue  # 規範要求的逐字副本，另外檢查
        clones.append({
            "lines": c["lines"], "a": f"{a}:{c['firstFile']['start']}", "b": f"{b}:{c['secondFile']['start']}",
        })
    clones.sort(key=lambda c: (-c["lines"], c["a"]))
    total = data["statistics"]["total"]
    return {
        "status": "ok",
        "scope": "Swift，不含 LedgerMagnet（整包複製，另列）與 vendor；最少 10 行／80 token",
        "lines": total["lines"], "duplicated_lines": total["duplicatedLines"],
        "percentage": total["percentage"], "clones": len(clones), "top": clones[:15],
    }


def fork_drift() -> dict:
    """Ledger 與 LedgerMagnet 是整包複製的兩個 App，記錄分叉後各自改了幾個檔案（只看 git 追蹤的檔案）。"""
    a, b = ROOT / "Ledger/Ledger", ROOT / "LedgerMagnet/Ledger"
    tracked = [p for p in tracked_files() if p.endswith(".swift") and (ROOT / p).is_file()]
    files_a = {p.removeprefix("Ledger/Ledger/") for p in tracked if p.startswith("Ledger/Ledger/")}
    files_b = {p.removeprefix("LedgerMagnet/Ledger/") for p in tracked if p.startswith("LedgerMagnet/Ledger/")}
    differ = sorted(p for p in files_a & files_b if (a / p).read_bytes() != (b / p).read_bytes())
    shared_lines = sum(len((a / p).read_text(errors="replace").splitlines()) for p in files_a & files_b)
    return {
        "shared_swift_files": len(files_a & files_b), "shared_lines": shared_lines,
        "differ": differ, "only_ledger": sorted(files_a - files_b), "only_magnet": sorted(files_b - files_a),
    }


def unused_candidates(files: list[str]) -> dict:
    """沒被引用的宣告（候選）：private 只在宣告那一行出現；頂層型別整個 App 只出現一次。

    純文字比對，會有誤報（例如只被 Interface Builder、反射、#selector 字串用到），
    所以只列候選，刪之前要人工或用編譯器確認。
    """
    private_hits: list[str] = []
    by_app_text: dict[str, list[tuple[str, str]]] = collections.defaultdict(list)
    for path in files:
        text = read_text(path)
        app = app_for(path)
        if text is None or not app:
            continue
        code = swift_code_only(text)
        by_app_text[app.name].append((path, code))
        if is_test(path):
            continue
        words = collections.Counter(IDENTIFIER.findall(code))
        for m in PRIVATE_DECL.finditer(code):
            name = m.group(2)
            if name in {"CodingKeys", "body", "init"} or words[name] > 1:
                continue
            line = code.count("\n", 0, m.start()) + 1
            private_hits.append(f"{path}:{line} {m.group(1)} {name}")
    type_hits: list[str] = []
    config_words: dict[str, set[str]] = collections.defaultdict(set)
    for path in tracked_files():
        app = app_for(path)
        if app and path.endswith((".yml", ".plist", ".entitlements", ".storyboard", ".intentdefinition")):
            config_words[app.name].update(IDENTIFIER.findall(read_text(path) or ""))
    for app_name, entries in by_app_text.items():
        words = collections.Counter()
        for _, code in entries:
            words.update(IDENTIFIER.findall(code))
        for path, code in entries:
            if is_test(path):
                continue
            for m in TOP_LEVEL_DECL.finditer(code):
                name = m.group(2)
                line_text = code[m.start():code.find("\n", m.start())]
                if words[name] > 1 or SYSTEM_DISCOVERED.search(line_text) or name in config_words[app_name]:
                    continue
                line = code.count("\n", 0, m.start()) + 1
                type_hits.append(f"{path}:{line} {m.group(1)} {name}")
    return {
        "private_unused": len(private_hits), "private_examples": sorted(private_hits)[:30],
        "type_unused": len(type_hits), "type_examples": sorted(type_hits)[:30],
    }


def coupling(files: list[str]) -> dict:
    """每個 App 內，資料夾（Views、Services…）之間的型別引用方向與循環。"""
    results = {}
    for app in APPS:
        decl_folder: dict[str, set[str]] = collections.defaultdict(set)
        file_folder: dict[str, str] = {}
        codes: dict[str, str] = {}
        for path in files:
            if app_for(path) is not app or is_test(path):
                continue
            folder = source_folder(app, path)
            if not folder:
                continue
            text = read_text(path)
            if text is None:
                continue
            code = swift_code_only(text)
            codes[path], file_folder[path] = code, folder
            for m in TOP_LEVEL_DECL.finditer(code):
                decl_folder[m.group(2)].add(folder)
        owner = {name: next(iter(f)) for name, f in decl_folder.items() if len(f) == 1}
        refs: dict[tuple[str, str], set[str]] = collections.defaultdict(set)
        for path, code in codes.items():
            src = file_folder[path]
            for name in set(IDENTIFIER.findall(code)):
                dst = owner.get(name)
                if dst and dst != src:
                    refs[(src, dst)].add(name)
        if not refs:
            continue
        edges = collections.Counter({k: len(v) for k, v in refs.items()})
        # App（組合根）本來就會跟各層互相引用，不算進循環
        layered = collections.Counter({k: v for k, v in edges.items() if not set(k) & COMPOSITION_ROOTS})
        cycles = [sorted(c) for c in strongly_connected(layered) if len(c) > 1]
        upward = sorted(
            f"{a} → {b}（{'、'.join(sorted(refs[(a, b)])[:4])}）" for (a, b) in refs
            if a in LOWER_LAYERS and b in UI_LAYERS
        )
        results[app.name] = {
            "edges": {f"{a} → {b}": n for (a, b), n in sorted(edges.items())},
            "cycles": sorted(cycles), "lower_to_ui": upward,
        }
    return results


# 各 App 原始碼的根目錄：底下第一層資料夾（Views、Services…）當成一層。
LAYER_ROOTS: dict[str, tuple[str, ...]] = {
    "Toolbox": ("Toolbox/",),
    "Screenshots": ("Screenshots/Screenshots/", "Screenshots/"),
    "Recap": ("Recap/Recap/", "Recap/"),
    "Ledger": ("Ledger/Ledger/",),
    "LedgerMagnet": ("LedgerMagnet/Ledger/",),
    "EnRecall": ("EnRecall/EnRecall/",),
    "Sweep": ("Sweep/Sweep/",),
    "DrivePlayer": ("DrivePlayer/App/",),
    "Atmos": ("Atmos/Atmos/",),
    "AIHub": ("AIHub/AIHub/",),
}


def source_folder(app: App, path: str) -> str | None:
    """App 原始碼下的第一層資料夾，例如 Recap/Recap/Views/X.swift → Views。"""
    for root in LAYER_ROOTS.get(app.name, ()):
        if path.startswith(root):
            rest = path[len(root):]
            folder = rest.split("/")[0] if "/" in rest else "(根目錄)"
            return None if folder in {"Packages", "Vendor"} else folder
    return None


def strongly_connected(edges: collections.Counter) -> list[list[str]]:
    graph: dict[str, list[str]] = collections.defaultdict(list)
    for a, b in edges:
        graph[a].append(b)
        graph.setdefault(b, [])
    index, low, stack, on_stack, result = {}, {}, [], set(), []
    counter = [0]

    def visit(v: str) -> None:
        index[v] = low[v] = counter[0]
        counter[0] += 1
        stack.append(v)
        on_stack.add(v)
        for w in graph[v]:
            if w not in index:
                visit(w)
                low[v] = min(low[v], low[w])
            elif w in on_stack:
                low[v] = min(low[v], index[w])
        if low[v] == index[v]:
            comp = []
            while True:
                w = stack.pop()
                on_stack.discard(w)
                comp.append(w)
                if w == v:
                    break
            result.append(comp)

    for v in sorted(graph):
        if v not in index:
            visit(v)
    return result


def workflows() -> dict:
    out = {}
    for path in sorted((ROOT / ".github/workflows").glob("*.yml")):
        text = path.read_text(encoding="utf-8")
        lines = text.splitlines()
        triggers = [t for t in ("push", "pull_request", "pull_request_target", "workflow_dispatch", "schedule",
                                "workflow_call") if re.search(rf"^\s+{t}:|^\s+{t}\s*$", text, re.M)]
        perms = re.search(r"^permissions:[ \t]*(\S.*)?\n((?:[ \t]+\S.*\n)*)", text, re.M)
        publish_any_branch = False
        for i, line in enumerate(lines):
            if "gh release create" not in line:
                continue
            # 分支限制可以寫在 step 的 if，也可以寫在整個 job 的 if
            guard = "\n".join(lines[_step_start(lines, i):i]) + "\n" + _job_header(lines, i)
            if "refs/heads/main" not in guard:
                publish_any_branch = True
        tests_soft = []
        for i, line in enumerate(lines):
            if re.match(r"\s*continue-on-error:\s*true", line):
                tests_soft.append(lines[_step_start(lines, i)].split(":", 1)[1].strip())
        unpinned = [u for u in re.findall(r"uses:\s*([^\s#]+)", text) if not re.search(r"@[0-9a-f]{40}$", u)]
        out[path.name] = {
            "triggers": triggers,
            "permissions": " ".join(((perms.group(1) or "") + " " + perms.group(2)).split()) if perms else "（未宣告）",
            "publishes_from_any_branch": publish_any_branch,
            "soft_fail_steps": tests_soft,
            "unpinned_actions": len(unpinned),
        }
    return out


def external_tool_counts() -> dict:
    result: dict[str, object] = {}
    tool = which("actionlint")
    if tool:
        cfg = ROOT / ".github/actionlint.yaml"
        args = [tool, "-oneline", "-no-color"] + (["-config-file", str(cfg)] if cfg.exists() else [])
        proc = run(args + sorted(str(p) for p in (ROOT / ".github/workflows").glob("*.yml")))
        result["actionlint"] = len([line for line in proc.stdout.splitlines() if line.strip()])
    else:
        result["actionlint"] = "未執行"
    tool = which("zizmor")
    if tool:
        proc = run([tool, "--offline", "--format", "json", ".github/workflows"])
        try:
            data = json.loads(proc.stdout or "[]")
            counts = collections.Counter(f"{f['ident']}（{f['determinations']['severity']}）" for f in data)
            result["zizmor"] = dict(sorted(counts.items()))
        except json.JSONDecodeError:
            result["zizmor"] = "輸出無法解析"
    else:
        result["zizmor"] = "未執行"
    tool = which("ruff")
    if tool:
        py = [p for p in tracked_files() if p.endswith(".py")]
        proc = run([tool, "check", "--output-format", "concise", "--quiet", *py])
        counts = collections.Counter(
            m.group(1) for m in re.finditer(r":\d+:\d+: ([A-Z]+\d+)", proc.stdout)
        )
        result["ruff"] = dict(sorted(counts.items()))
    else:
        result["ruff"] = "未執行"
    tool = which("gitleaks")
    if tool:
        with tempfile.TemporaryDirectory() as tmp:
            report = Path(tmp) / "gl.json"
            run([tool, "dir", ".", "--redact", "--no-banner", "--report-format", "json",
                 "--report-path", str(report)])
            data = json.loads(report.read_text(encoding="utf-8") or "[]") if report.exists() else []
        result["gitleaks"] = sorted(f"{f['RuleID']} {f['File']}:{f['StartLine']}" for f in data)
    else:
        result["gitleaks"] = "未執行"
    return result


def _step_start(lines: list[str], i: int) -> int:
    """第 i 行所在 step 的第一行（「- name:」「- uses:」「- run:」…）。"""
    return max((j for j in range(i + 1) if re.match(r"\s*- [\w-]+:", lines[j])), default=0)


def _job_header(lines: list[str], i: int) -> str:
    """第 i 行所在 job 從 job id 到 steps: 之前的文字（job 層級的 if 在這裡）。"""
    start = max((j for j in range(i + 1) if re.match(r"  [\w-]+:\s*(#.*)?$", lines[j])), default=0)
    end = next((j for j in range(start, i + 1) if re.match(r"\s+steps:", lines[j])), i)
    return "\n".join(lines[start:end])


def synced_copies() -> list[dict]:
    """檔案不見了（刪除或改名）列在 missing，不會讓審計當掉。"""
    out = []
    for group in SYNCED_COPIES:
        missing = [p for p in group if not (ROOT / p).is_file()]
        canonical = (ROOT / group[0]).read_bytes() if group[0] not in missing else None
        differ = [p for p in group[1:] if p not in missing and canonical is not None
                  and (ROOT / p).read_bytes() != canonical]
        out.append({"canonical": group[0], "copies": len(group) - 1, "differ": differ, "missing": missing})
    return out


def stale_doc_paths() -> list[str]:
    files = tracked_files()
    stale = []
    for doc in (p for p in files if p.endswith(".md") and not p.startswith(DOC_PATH_SKIP)):
        for line, token in doc_path_problems(read_text(doc) or "", files):
            stale.append(f"{doc}:{line} `{token}`")
    return sorted(set(stale))


# ---------------------------------------------------------------- report


def build() -> dict:
    files = swift_sources()
    head = git("rev-parse", "--short", "HEAD").strip()
    dirty = bool(git("status", "--porcelain", "--untracked-files=no").strip())
    return {
        "schema": 1,
        "source_commit": head + ("+dirty" if dirty else ""),
        "apps": inventory(files),
        "swift_format": swift_format_findings(files),
        "duplicates": duplicates(),
        "ledger_fork": fork_drift(),
        "unused": unused_candidates(files),
        "coupling": coupling(files),
        "workflows": workflows(),
        "tools": external_tool_counts(),
        "synced_copies": synced_copies(),
        "stale_doc_paths": stale_doc_paths(),
    }


def markdown(data: dict, date: str) -> str:
    out = [
        "# 技術債基準（自動產生）",
        "",
        f"由 `python3 scripts/quality/quality.py audit --write` 產生；量測的 commit：`{data['source_commit']}`，"
        f"日期：{date}。不要手改，要更新就重跑。人寫的分析與處理計畫在 `docs/quality/tech-debt.md`。",
        "",
        "## 各 App 規模與測試",
        "",
        "| App | Swift 檔 | 行數（不含測試） | 程式行 | 測試檔 | 測試案例 | ≥500 行的檔 | Swift | 最低 iOS | 嚴格併發 |",
        "|---|---:|---:|---:|---:|---:|---:|---|---|---|",
    ]
    for name, a in data["apps"].items():
        if not a["files"]:
            continue
        s = a["settings"]
        out.append(
            f"| {name} | {a['files']} | {a['lines']:,} | {a['code_lines']:,} | {a['test_files']} | "
            f"{a['test_cases']} | {len(a['large_files'])} | {s.get('swift_version') or '-'} | "
            f"{s.get('deployment_target') or '-'} | {s.get('strict_concurrency') or '-'} |"
        )
    out += ["", "測試案例＝`func test…` 與 `@Test` 的數量（含 SwiftPM 套件）。", "", "## 風險寫法（非測試程式，出現次數）", ""]
    keys = list(RISK_PATTERNS)
    out.append("| App | " + " | ".join(f"`{k}`" for k in keys) + " |")
    out.append("|---|" + "---:|" * len(keys))
    for name, a in data["apps"].items():
        if a["files"]:
            out.append(f"| {name} | " + " | ".join(str(a["risks"].get(k, 0)) for k in keys) + " |")
    out += [""] + [f"- `{k}`：{v[1]}" for k, v in RISK_PATTERNS.items()]
    sf = data["swift_format"]
    out += ["", "### swift-format（AST 判斷）", ""]
    if sf.get("status") == "ok":
        out.append("| App | 強制解包／轉型 | try! | 隱式解包型別 |")
        out.append("|---|---:|---:|---:|")
        for name, c in sf["per_app"].items():
            out.append(f"| {name} | {c.get('NeverForceUnwrap', 0)} | {c.get('NeverUseForceTry', 0)} | "
                       f"{c.get('NeverUseImplicitlyUnwrappedOptionals', 0)} |")
    else:
        out.append(sf["status"])
    out += ["", "## 大檔案（≥800 行，非測試）", ""]
    big = sorted(
        (f["lines"], f["path"]) for a in data["apps"].values() for f in a["large_files"] if f["lines"] >= VERY_LARGE_FILE
    )
    out += [f"- `{p}`：{n} 行" for n, p in reversed(big)] or ["- 無"]
    d = data["duplicates"]
    out += ["", "## 重複程式碼", ""]
    if d.get("status") == "ok":
        out += [f"{d['scope']}：{d['duplicated_lines']:,}／{d['lines']:,} 行（{d['percentage']}%），{d['clones']} 組。", ""]
        out += [f"- {c['lines']} 行：`{c['a']}` ↔ `{c['b']}`" for c in d["top"]]
    else:
        out.append(d["status"])
    f = data["ledger_fork"]
    out += [
        "", "### Ledger ↔ LedgerMagnet（整包複製）", "",
        f"共用 {f['shared_swift_files']} 個 Swift 檔、約 {f['shared_lines']:,} 行；分叉後內容不同的檔案 {len(f['differ'])} 個，"
        f"只有 Ledger 有的 {len(f['only_ledger'])} 個，只有 LedgerMagnet 有的 {len(f['only_magnet'])} 個。",
        "",
    ]
    out += [f"- 只有 Ledger：`{p}`" for p in f["only_ledger"]]
    out += [f"- 內容不同：`{p}`" for p in f["differ"]]
    u = data["unused"]
    out += [
        "", "## 可能沒用到的宣告（候選，要人工確認）", "",
        f"- `private`／`fileprivate` 宣告在檔案裡只出現一次：{u['private_unused']} 個",
        f"- 頂層型別在整個 App 只出現一次（已排除 App Intents、Widget 等系統會自己找的型別）：{u['type_unused']} 個",
        "",
    ]
    out += [f"  - `{x}`" for x in u["private_examples"][:15] + u["type_examples"][:15]]
    out += ["", "## 資料夾之間的依賴", "", "同一個 App 內，資料夾之間的型別引用（同一個 Swift 模組，循環不會編譯失敗，但代表分層不清楚、改一處牽動多處）。循環不算 `App`（組合根，本來就引用各層）；「下層 → 介面層」＝Models／Services 之類引用 Views 的型別（括號是被引用的型別）。", ""]
    for name, c in data["coupling"].items():
        cycles = "；".join(" ⇄ ".join(cy) for cy in c["cycles"]) or "無"
        upward = "；".join(c["lower_to_ui"]) or "無"
        out.append(f"- **{name}**：循環（不含 App 組合層）{cycles}。下層 → 介面層：{upward}")
    out += ["", "## CI workflow", "", "| workflow | 觸發 | 權限 | 任何分支都會發佈 | 失敗不擋的步驟 | 未釘 SHA 的 action |", "|---|---|---|---|---|---:|"]
    for name, w in data["workflows"].items():
        out.append(
            f"| `{name}` | {', '.join(w['triggers'])} | {w['permissions']} | {'是' if w['publishes_from_any_branch'] else '否'} | "
            f"{'、'.join(w['soft_fail_steps']) or '-'} | {w['unpinned_actions']} |"
        )
    t = data["tools"]
    out += ["", "## 其他工具", ""]
    out.append(f"- actionlint：{t['actionlint']} 個問題（`xcode-27`、`macos-26` 是自訂 runner 標籤，設定在 `.github/actionlint.yaml`）")
    zz = t["zizmor"]
    out.append("- zizmor（workflow 資安）：" + ("、".join(f"{k} {v}" for k, v in zz.items()) if isinstance(zz, dict) else zz))
    rf = t["ruff"]
    out.append("- ruff（Python）：" + (("、".join(f"{k} {v}" for k, v in rf.items()) or "0") if isinstance(rf, dict) else rf))
    gl = t["gitleaks"]
    out.append("- gitleaks（目前檔案，不含歷史）：" + (f"{len(gl)} 個" + ("：" + "、".join(f"`{x}`" for x in gl) if gl else "") if isinstance(gl, list) else gl))
    out += ["", "## 規範要求一模一樣的副本", ""]
    for c in data["synced_copies"]:
        problems = [f"不一致：{'、'.join(f'`{p}`' for p in c['differ'])}"] if c["differ"] else []
        problems += [f"不見了：{'、'.join(f'`{p}`' for p in c['missing'])}"] if c.get("missing") else []
        out.append(f"- `{c['canonical']}` 與 {c['copies']} 份副本：{'；'.join(problems) or '一致'}")
    out += ["", "## 文件裡指向不存在的路徑", ""]
    out += [f"- {s}" for s in data["stale_doc_paths"]] or ["- 無"]
    return "\n".join(out) + "\n"
