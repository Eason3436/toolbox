"""PR 品質檢查：只檢查這次「新增或修改的行」，歷史問題不擋。

規則代號與說明在 docs/quality/README.md。每條規則都是純函式（輸入檔案內容與新增的行號，
輸出 Finding），方便單元測試；git、外部工具的部分集中在檔案後半。

例外：在那一行或上一行寫 `quality-ignore: <代號> <原因>`（原因必填），例如
    let url = URL(string: "https://example.com")!  // quality-ignore: SW303 常數網址
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import tempfile
from collections.abc import Iterable
from dataclasses import dataclass, field
from pathlib import Path

from common import (
    APPS, DOC_PATH_SKIP, ROOT, SYNCED_COPIES, app_for, doc_path_problems, git, is_test, is_vendored,
    read_text, swift_code_only, tracked_files, which,
)

ERROR, WARNING, NOTICE = "error", "warning", "notice"

# 代號 → (等級, 簡述)。等級是預設值；說明與處理方式在 docs/quality/README.md。
RULES: dict[str, tuple[str, str]] = {
    "Q101": (ERROR, "合併衝突標記"),
    "Q102": (ERROR, "行尾空白"),
    "Q103": (ERROR, "用 Tab 縮排"),
    "Q104": (WARNING, "檔案結尾沒有換行"),
    "R201": (ERROR, "提交了產生出來的檔案（.xcodeproj、IPA、build、xcuserdata）"),
    "R202": (WARNING, "大檔案（超過 2 MB）"),
    "R203": (ERROR, "提交了機密設定檔（Secrets.xcconfig、憑證、.env）"),
    "SW301": (ERROR, "try!"),
    "SW302": (WARNING, "as! 強制轉型"),
    "SW303": (WARNING, "強制解包 !"),
    "SW304": (ERROR, "隱式解包型別（Type!）"),
    "SW305": (ERROR, "SwiftData 用了預設存放位置"),
    "SW306": (WARNING, "@unchecked Sendable／nonisolated(unsafe) 沒寫原因"),
    "SW307": (WARNING, "舊 API 或不建議的寫法"),
    "SW308": (ERROR, "顏色沒有用 App 的配色檔"),
    "SW309": (WARNING, "檔案太大"),
    "D401": (ERROR, "新增第三方套件沒有 ADR"),
    "D402": (WARNING, "套件釘在分支（不可重現）"),
    "D403": (ERROR, "App 名稱不是 ASCII（SideStore 不接受）"),
    "D404": (WARNING, "改了最低 iOS、Swift 語言模式或 Bundle ID"),
    "D405": (WARNING, "新增 extension target（SideStore App ID 額度）"),
    "C501": (ERROR, "規範要求一模一樣的副本不一致"),
    "V601": (WARNING, "改了 App 程式但沒有更新日誌／版本號"),
    "W701": (ERROR, "workflow 用了 pull_request_target"),
    "W702": (ERROR, "新 workflow 沒有宣告 permissions"),
    "W703": (ERROR, "第三方 action 沒有釘在 commit SHA"),
    "W704": (ERROR, "actionlint"),
    "W705": (WARNING, "zizmor（workflow 資安）"),
    "PY801": (ERROR, "ruff"),
    "DOC901": (WARNING, "文件指向不存在的路徑"),
    "DOC902": (ERROR, "AGENTS.md 超過 32 KiB（Codex 只讀前 32 KiB）"),
    "DUP951": (WARNING, "新增的程式跟既有程式重複"),
    "SEC991": (ERROR, "疑似金鑰或機密（gitleaks）"),
    "TOOL999": (NOTICE, "外部工具沒有安裝，略過"),
}


@dataclass(order=True)
class Finding:
    path: str
    line: int
    rule: str
    message: str
    level: str = field(default="", compare=False)

    def __post_init__(self) -> None:
        if not self.level:
            self.level = RULES[self.rule][0]


@dataclass
class Change:
    path: str
    status: str  # A（新增）、M（修改）、R（改名）
    added: set[int]
    text: str | None = None

    @property
    def is_new(self) -> bool:
        return self.status == "A"


# ---------------------------------------------------------------- 純規則

_TEXT_EXT = (".swift", ".yml", ".yaml", ".py", ".json", ".md", ".ts", ".sh", ".toml", ".xcconfig",
             ".plist", ".entitlements", ".strings", ".txt", ".sql", ".css", ".html", ".js")
_INDENT_STRICT = (".swift", ".yml", ".yaml", ".py", ".toml")
_IGNORE = re.compile(r"quality-ignore:\s*([A-Z]+\d+(?:\s*,\s*[A-Z]+\d+)*)(?:\s+(\S.*))?")


def lines_of(text: str) -> list[str]:
    return text.split("\n")


def text_rules(change: Change) -> list[Finding]:
    path, text = change.path, change.text or ""
    suffix = Path(path).suffix
    if path.endswith((".patch", ".diff")) or suffix and not path.endswith(_TEXT_EXT):
        return []
    out = []
    lines = lines_of(text)
    for n in sorted(change.added):
        if n > len(lines):
            continue
        line = lines[n - 1]
        if re.match(r"(<{7}|>{7}) ", line) or (line == "=======" and not path.endswith(".md")):
            out.append(Finding(path, n, "Q101", "合併衝突標記，解完衝突再提交"))
        if not path.endswith(".md") and re.search(r"[ \t]+$", line):
            out.append(Finding(path, n, "Q102", "行尾有空白"))
        if path.endswith(_INDENT_STRICT) and line.startswith("\t"):
            out.append(Finding(path, n, "Q103", "用 4 個空白縮排（見 .editorconfig）"))
    if text and not text.endswith("\n"):
        out.append(Finding(path, len(lines), "Q104", "檔案結尾要有換行"))
    return out


_GENERATED = re.compile(r"(\.xcodeproj/|\.xcworkspace/|xcuserdata/|(^|/)build/|(^|/)Payload/|\.ipa$|\.DS_Store$)")
_SECRET_FILES = re.compile(r"(Secrets\.xcconfig|\.p12|\.mobileprovision|\.pem|\.key|(^|/)\.env(\..*)?)$")


def repo_rules(change: Change, size: int) -> list[Finding]:
    out = []
    if not change.is_new:
        return out
    if _GENERATED.search(change.path):
        out.append(Finding(change.path, 1, "R201", "這是產生出來的檔案，不要提交（XcodeGen 會重產專案檔）"))
    if _SECRET_FILES.search(change.path):
        out.append(Finding(change.path, 1, "R203", "機密設定由 CI 從 Actions Secrets 產生或存在鑰匙圈，不能進公開 repo"))
    if size > 2 * 1024 * 1024:
        out.append(Finding(change.path, 1, "R202", f"檔案 {size / 1024 / 1024:.1f} MB，確認真的需要放進 repo"))
    return out


_APP_COLOR_RULES = (
    # (畫面程式的路徑, 例外檔案, 等級, 說明)
    (("EnRecall/EnRecall/Features/", "EnRecall/EnRecall/DesignSystem/"), ("EnRecall/EnRecall/DesignSystem/Theme.swift",),
     ERROR, "EnRecall 的顏色只用 Color.er.*（Assets colorset），畫面程式不准有 hex、Color.white、Color.black"),
    (("Recap/Recap/Views/",), ("Recap/Recap/Views/Theme.swift",),
     WARNING, "Recap 的顏色只寫在 Views/Theme.swift，畫面用 Theme.*"),
)
_COLOR_CODE = re.compile(
    r"\bColor\.(white|black)\b|\b(UI)?Color\(\s*(hex|red)\s*:|"
    r"\.(foregroundStyle|foregroundColor|background|fill|tint|stroke)\(\s*\.(white|black)\b"
)
_HEX_STRING = re.compile(r'"#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?"')


def _balanced(code: str, start: int) -> str:
    """從 start 的「(」取到對應的「)」。"""
    depth = 0
    for i in range(start, min(len(code), start + 2000)):
        if code[i] == "(":
            depth += 1
        elif code[i] == ")":
            depth -= 1
            if depth == 0:
                return code[start:i + 1]
    return code[start:start + 2000]


def swift_rules(change: Change) -> list[Finding]:
    path, text = change.path, change.text or ""
    if not path.endswith(".swift") or is_vendored(path):
        return []
    test = is_test(path)
    raw = lines_of(text)
    code = swift_code_only(text)
    code_lines = lines_of(code)
    offsets = [0]
    for line in code_lines:
        offsets.append(offsets[-1] + len(line) + 1)
    out: list[Finding] = []

    def has_reason_comment(n: int) -> bool:
        return any("//" in raw[i] for i in (n - 1, n - 2) if 0 <= i < len(raw))

    for n in sorted(change.added):
        if n > len(code_lines):
            continue
        line = code_lines[n - 1]
        if not test and re.search(r"\btry!", line):
            out.append(Finding(path, n, "SW301", "try! 失敗會讓 App 當掉：改用 do/catch 或 try?；真的不可能失敗就用 quality-ignore 寫原因"))
        if not test and re.search(r"\bas!\s", line):
            out.append(Finding(path, n, "SW302", "as! 轉型失敗會當掉：改用 as? 加 guard"))
        for m in re.finditer(r"\.modelContainer\(\s*for:|\bModelConfiguration\(", line):
            call = _balanced(code, offsets[n - 1] + line.index("(", m.start()))
            if "url:" not in call and "isStoredInMemoryOnly" not in call:
                out.append(Finding(path, n, "SW305",
                                   "SwiftData 一律用 ModelConfiguration(schema:url:) 指到 App 自己 Application Support 裡有 App 名稱的檔案"
                                   "（預設位置在 LiveContainer 裡會跟其他 App 共用，見 docs/architecture.md）"))
        if re.search(r"@unchecked\s+Sendable|nonisolated\(unsafe\)", line) and not has_reason_comment(n):
            out.append(Finding(path, n, "SW306", "寫一行註解說明為什麼這裡執行緒安全"))
        if not test:
            for pattern, hint in (
                (r"\bDispatchQueue\.", "用 Swift Concurrency（async/await、Task、actor）取代 GCD"),
                (r"sleep\(nanoseconds:", "用 Task.sleep(for:)"),
                (r"\.foregroundColor\(", "用 .foregroundStyle()"),
                (r"(?<![\w.])print\(", "正式程式用 Logger（os），不要留 print()"),
            ):
                if re.search(pattern, line):
                    out.append(Finding(path, n, "SW307", hint))
        for prefixes, exempt, level, hint in _APP_COLOR_RULES:
            if path.startswith(prefixes) and path not in exempt and not test:
                raw_line = raw[n - 1] if n <= len(raw) else ""
                code_part = raw_line.split("//")[0]
                if _COLOR_CODE.search(line) or _HEX_STRING.search(code_part):
                    out.append(Finding(path, n, "SW308", hint, level=level))
    return out


def size_rule(change: Change, base_lines: int | None) -> list[Finding]:
    if not change.path.endswith(".swift") or is_test(change.path) or is_vendored(change.path):
        return []
    lines = len((change.text or "").splitlines())
    if change.is_new and lines > 500:
        return [Finding(change.path, 1, "SW309", f"新檔案 {lines} 行：先想想是不是放了不相關的東西；不要為了行數硬拆")]
    if base_lines is not None and base_lines <= 800 < lines:
        return [Finding(change.path, 1, "SW309", f"這次讓檔案超過 800 行（{base_lines} → {lines}）：新增的部分能不能放到自己的檔案")]
    return []


_PACKAGE_URL = re.compile(r"^\s*url:\s*(\S+)|\.package\(\s*url:\s*\"([^\"]+)\"")


def dependency_rules(change: Change, adr_text: str) -> list[Finding]:
    path, text = change.path, change.text or ""
    name = Path(path).name
    if name not in ("project.yml", "Package.swift"):
        return []
    lines = lines_of(text)
    out = []
    in_packages = False
    section_of: dict[int, bool] = {}
    for i, line in enumerate(lines, 1):
        if re.match(r"^packages:", line):
            in_packages = True
        elif re.match(r"^\S", line):
            in_packages = False
        section_of[i] = in_packages or name == "Package.swift"
    for n in sorted(change.added):
        if n > len(lines):
            continue
        line = lines[n - 1]
        m = _PACKAGE_URL.search(line)
        if m and section_of.get(n):
            url = (m.group(1) or m.group(2)).rstrip("/").removesuffix(".git")
            repo = "/".join(url.split("/")[-2:])
            if repo.lower() not in adr_text.lower():
                out.append(Finding(path, n, "D401",
                                   f"新增套件 {repo}：專案規則是不加第三方套件，要先問使用者，同意後在 docs/adr/ 寫一份 ADR（內文寫 {repo}）"))
        if section_of.get(n) and re.match(r"^\s*branch:", line):
            out.append(Finding(path, n, "D402", "套件釘在分支，每次建置可能拿到不同程式碼；改用 revision: <commit> 或版本號"))
        m = re.match(r"^\s*(CFBundleDisplayName|CFBundleName|PRODUCT_NAME):\s*\"?([^\"#]*)", line)
        if m and not m.group(2).strip().isascii():
            out.append(Finding(path, n, "D403", "SideStore 不接受非 ASCII 的 App 名稱，用英文"))
        if re.match(r"^\s*(iOS:|SWIFT_VERSION:|SWIFT_STRICT_CONCURRENCY:|PRODUCT_BUNDLE_IDENTIFIER:)", line):
            out.append(Finding(path, n, "D404", "最低 iOS、Swift 語言模式、Bundle ID 是使用者的決定，PR 說明要寫使用者同意了"))
        if re.match(r"^\s*type:\s*app-extension", line):
            out.append(Finding(path, n, "D405", "SideStore 免費帳號每 7 天 10 個 App ID，extension 也算一個，PR 說明要寫使用者同意了"))
    return out


def synced_copy_rules(changed: set[str], read: callable) -> list[Finding]:
    out = []
    for group in SYNCED_COPIES:
        if not changed & set(group):
            continue
        canonical = read(group[0])
        for copy in group[1:]:
            if read(copy) != canonical:
                out.append(Finding(copy, 1, "C501",
                                   f"這份要跟 {group[0]} 一模一樣（改了就全部一起改）；目前不同"))
    return out


def changelog_rules(changes: dict[str, Change]) -> list[Finding]:
    out = []
    for app in APPS:
        if not app.changelog:
            continue
        code_changed = [p for p in changes if p.endswith(".swift") and app_for(p) is app
                        and not is_test(p) and p != app.changelog]
        if not code_changed:
            continue
        version_changed = app.project in changes and any(
            "MARKETING_VERSION" in lines_of(changes[app.project].text or "")[n - 1]
            for n in changes[app.project].added if n <= len(lines_of(changes[app.project].text or ""))
        )
        if app.changelog not in changes or not version_changed:
            out.append(Finding(code_changed[0], 1, "V601",
                               f"{app.name} 每次更新要在 {app.changelog} 加一筆，並同步改 {app.project} 的 MARKETING_VERSION"
                               "（只改測試或重構不發版就忽略）"))
    return out


_FIRST_PARTY_ACTION = re.compile(r"^(actions|github)/")


def workflow_rules(change: Change) -> list[Finding]:
    path, text = change.path, change.text or ""
    if not (path.startswith(".github/workflows/") and path.endswith((".yml", ".yaml"))):
        return []
    lines = lines_of(text)
    out = []
    for n in sorted(change.added):
        if n > len(lines):
            continue
        line = lines[n - 1]
        if re.match(r"^\s*pull_request_target\s*:?", line):
            out.append(Finding(path, n, "W701",
                               "pull_request_target 會讓 fork 的程式碼拿到可寫入的 token 和 secrets；用 pull_request（見 docs/quality/README.md 的 fork PR 流程）"))
        m = re.match(r"^\s*-?\s*uses:\s*([^\s#]+)", line)
        if m and not m.group(1).startswith(("./", "docker://")):
            ref = m.group(1)
            if not _FIRST_PARTY_ACTION.match(ref) and not re.search(r"@[0-9a-f]{40}$", ref):
                out.append(Finding(path, n, "W703", f"{ref}：第三方 action 要釘在完整 commit SHA（後面註解寫版本）"))
    if change.is_new and not re.search(r"^permissions:", text, re.M):
        out.append(Finding(path, 1, "W702", "在最上層宣告 permissions（預設 contents: read，只有需要的 job 才給 write）"))
    return out


AGENTS_MD_LIMIT = 32 * 1024  # Codex 的 project_doc_max_bytes 預設值


def doc_rules(change: Change, files: list[str]) -> list[Finding]:
    if not change.path.endswith(".md") or is_vendored(change.path) or change.path.startswith(DOC_PATH_SKIP):
        return []
    out = [Finding(change.path, n, "DOC901", f"`{token}` 不存在：改成正確路徑，或東西已刪就更新文件")
           for n, token in doc_path_problems(change.text or "", files) if n in change.added]
    size = len((change.text or "").encode())
    if change.path == "AGENTS.md" and size > AGENTS_MD_LIMIT:
        out.append(Finding(change.path, 1, "DOC902",
                           f"{size} bytes：App 的細節移到 docs/apps/，跨 App 的說明移到 docs/，這份只留共用規則"))
    return out


def apply_ignores(findings: list[Finding], texts: dict[str, str]) -> tuple[list[Finding], list[Finding]]:
    """quality-ignore 註解：回傳（保留的、被忽略的）。原因沒寫的不算數。"""
    kept, ignored = [], []
    for f in findings:
        raw = lines_of(texts.get(f.path, "") or "")
        hit = None
        for i in (f.line - 1, f.line - 2):
            if 0 <= i < len(raw):
                m = _IGNORE.search(raw[i])
                if m and f.rule in re.split(r"\s*,\s*", m.group(1)):
                    hit = m
                    break
        if hit and hit.group(2):
            ignored.append(f)
        else:
            if hit:
                f.message += "（quality-ignore 要寫原因）"
            kept.append(f)
    return kept, ignored


# ---------------------------------------------------------------- git 與外部工具


def resolve_base(base: str | None) -> str:
    """比較基準＝基準分支與 HEAD 的分岔點（PR 落後 main 時，main 的新改動不算這次的）。"""
    if base and set(base) != {"0"}:
        git("rev-parse", "--verify", base + "^{commit}")
        return git("merge-base", base, "HEAD").strip()
    for ref in ("origin/main", "main"):
        if git("rev-parse", "--verify", "--quiet", ref, check=False).strip():
            return git("merge-base", "HEAD", ref).strip()
    raise SystemExit("找不到比較基準：用 --base <commit> 指定")


def collect_changes(base: str) -> dict[str, Change]:
    """比較基準到工作目錄（含還沒 commit 的修改與新檔案）之間，每個檔案新增或修改了哪幾行。"""
    changes: dict[str, Change] = {}
    old_name: dict[str, str] = {}
    for line in git("diff", "--name-status", "-M", "--no-ext-diff", base).splitlines():
        parts = line.split("\t")
        status, path = parts[0][0], parts[-1]
        if status in "AMR":
            changes[path] = Change(path, status, set())
            if status == "R":
                old_name[path] = parts[1]
    untracked = set(git("ls-files", "--others", "--exclude-standard").splitlines())
    for path in untracked:
        changes[path] = Change(path, "A", set())
    for path, change in changes.items():
        change.text = read_text(path)
        if change.text is None:
            continue
        if path in untracked:
            change.added = set(range(1, len(lines_of(change.text)) + 1))
            continue
        paths = [old_name[path], path] if path in old_name else [path]
        diff = git("diff", "-U0", "-M", "--no-color", "--no-ext-diff", base, "--", *paths)
        for m in re.finditer(r"^@@ -\S+ \+(\d+)(?:,(\d+))? @@", diff, re.M):
            start, count = int(m.group(1)), int(m.group(2) or "1")
            change.added.update(range(start, start + count))
    return changes


def base_line_count(base: str, path: str) -> int | None:
    result = subprocess.run(["git", "show", f"{base}:{path}"], cwd=ROOT, capture_output=True, check=False)
    return len(result.stdout.decode("utf-8", "replace").splitlines()) if result.returncode == 0 else None


def tool_missing(name: str, why: str) -> Finding:
    return Finding("(tools)", 0, "TOOL999", f"{name} 沒有安裝，略過{why}；CI 會跑")


def swift_format_findings(changes: dict[str, Change]) -> list[Finding]:
    files = [p for p, c in changes.items() if p.endswith(".swift") and c.text and not is_vendored(p) and not is_test(p)]
    if not files:
        return []
    tool = which("swift-format")
    if not tool:
        return [tool_missing("swift-format", "強制解包與隱式解包型別檢查")]
    result = subprocess.run([tool, "lint", "--configuration", str(ROOT / ".swift-format"), *files],
                            cwd=ROOT, capture_output=True, text=True, check=False)
    out = []
    for line in (result.stdout + result.stderr).splitlines():
        m = re.match(r"(.+?):(\d+):\d+: \w+: \[(\w+)\] (.*)", line)
        if not m:
            continue
        path, n, rule = m.group(1), int(m.group(2)), m.group(3)
        path = os.path.relpath(path, ROOT) if os.path.isabs(path) else path
        if path in changes and n in changes[path].added:
            if rule == "NeverForceUnwrap":
                out.append(Finding(path, n, "SW303", "強制解包會讓 App 當掉：用 if let／guard let／??；常數網址之類確定不會失敗的寫 quality-ignore 原因"))
            elif rule == "NeverUseImplicitlyUnwrappedOptionals":
                out.append(Finding(path, n, "SW304", "不要用 Type!：用一般 Optional 或在 init 給值"))
    return out


def actionlint_findings(changes: dict[str, Change]) -> list[Finding]:
    files = [p for p in changes if p.startswith(".github/workflows/") and p.endswith((".yml", ".yaml")) and changes[p].text]
    if not files:
        return []
    tool = which("actionlint")
    if not tool:
        return [tool_missing("actionlint", " workflow 檢查")]
    result = subprocess.run([tool, "-oneline", "-no-color", "-config-file", str(ROOT / ".github/actionlint.yaml"), *files],
                            cwd=ROOT, capture_output=True, text=True, check=False)
    out = []
    for line in result.stdout.splitlines():
        m = re.match(r"(.+?):(\d+):\d+: (.*)", line)
        if m and m.group(1) in changes and int(m.group(2)) in changes[m.group(1)].added:
            out.append(Finding(m.group(1), int(m.group(2)), "W704", m.group(3)))
    return out


def zizmor_findings(changes: dict[str, Change]) -> list[Finding]:
    files = [p for p in changes if p.startswith(".github/workflows/") and p.endswith((".yml", ".yaml")) and changes[p].text]
    if not files:
        return []
    tool = which("zizmor")
    if not tool:
        return [tool_missing("zizmor", " workflow 資安檢查")]
    result = subprocess.run([tool, "--offline", "--format", "json", "--config", str(ROOT / ".github/zizmor.yml"), *files],
                            cwd=ROOT, capture_output=True, text=True, check=False)
    try:
        data = json.loads(result.stdout or "[]")
    except json.JSONDecodeError:
        return [Finding("(tools)", 0, "W705", "zizmor 輸出無法解析：" + result.stderr.strip()[:200])]
    out = []
    for f in data:
        for loc in f.get("locations", []):
            if loc.get("symbolic", {}).get("kind") != "Primary":
                continue
            path = _zizmor_path(loc)
            n = loc["concrete"]["location"]["start_point"]["row"] + 1
            if path in changes and n in changes[path].added:
                severity = f["determinations"]["severity"]
                level = ERROR if f["ident"] in ("dangerous-triggers", "template-injection") and severity == "High" else WARNING
                out.append(Finding(path, n, "W705", f"{f['ident']}：{f['desc']}（{severity}）", level=level))
    return out


def _zizmor_path(loc: dict) -> str:
    key = loc["symbolic"]["key"]
    local = key.get("Local", {}) if isinstance(key, dict) else {}
    given = local.get("verbatim_path") or local.get("given_path") or ""
    return os.path.relpath(given, ROOT) if os.path.isabs(given) else given


def ruff_findings(changes: dict[str, Change]) -> list[Finding]:
    files = [p for p in changes if p.endswith(".py") and changes[p].text]
    if not files:
        return []
    tool = which("ruff")
    if not tool:
        return [tool_missing("ruff", " Python 檢查")]
    result = subprocess.run([tool, "check", "--output-format", "concise", "--quiet", *files],
                            cwd=ROOT, capture_output=True, text=True, check=False)
    out = []
    for line in result.stdout.splitlines():
        m = re.match(r"(.+?):(\d+):\d+: (.*)", line)
        if m and m.group(1) in changes and int(m.group(2)) in changes[m.group(1)].added:
            out.append(Finding(m.group(1), int(m.group(2)), "PY801", m.group(3)))
    return out


def gitleaks_findings(base: str, changes: dict[str, Change]) -> list[Finding]:
    tool = which("gitleaks")
    if not tool:
        return [tool_missing("gitleaks", "機密掃描")]
    out = []
    with tempfile.TemporaryDirectory() as tmp:
        reports = []
        if git("rev-list", "--count", f"{base}..HEAD").strip() != "0":
            report = Path(tmp) / "commits.json"
            subprocess.run([tool, "git", "--no-banner", "--redact", "--config", str(ROOT / ".gitleaks.toml"),
                            "--log-opts", f"{base}..HEAD",
                            "--report-format", "json", "--report-path", str(report), "."],
                           cwd=ROOT, capture_output=True, check=False)
            reports.append(report)
        dirty = [p for p, c in changes.items() if c.text is not None]
        if dirty and git("status", "--porcelain").strip():
            stage = Path(tmp) / "work"
            for p in dirty:
                (stage / p).parent.mkdir(parents=True, exist_ok=True)
                (stage / p).write_text(changes[p].text or "", encoding="utf-8")
            report = Path(tmp) / "work.json"
            subprocess.run([tool, "dir", "--no-banner", "--redact", "--config", str(ROOT / ".gitleaks.toml"),
                            "--report-format", "json", "--report-path", str(report), str(stage)],
                           cwd=ROOT, capture_output=True, check=False)
            reports.append(report)
        seen = set()
        for report in reports:
            if not report.exists():
                continue
            for f in json.loads(report.read_text(encoding="utf-8") or "[]"):
                path = f["File"]
                if path.startswith(str(Path(tmp) / "work")):
                    path = os.path.relpath(path, Path(tmp) / "work")
                key = (path, f["StartLine"], f["RuleID"])
                if key in seen:
                    continue
                seen.add(key)
                where = f"（commit {f['Commit'][:7]}）" if f.get("Commit") else ""
                out.append(Finding(path, int(f["StartLine"]), "SEC991",
                                   f"{f['RuleID']}{where}：疑似機密。真的是機密就移除並換掉那把金鑰（已推上 GitHub 就當作外洩）；"
                                   "是測試假資料就加進 .gitleaks.toml 的 allowlist"))
    return out


def duplicate_findings(changes: dict[str, Change]) -> list[Finding]:
    swift = [p for p in changes if p.endswith(".swift") and changes[p].text and not is_vendored(p)]
    if not swift:
        return []
    tool = which("jscpd")
    if not tool:
        return [tool_missing("jscpd", "重複程式偵測")]
    synced = {p for g in SYNCED_COPIES for p in g}
    with tempfile.TemporaryDirectory() as out_dir:
        subprocess.run([tool, "--silent", "--format", "swift", "--min-lines", "10", "--min-tokens", "80",
                        "--ignore", "**/Vendor/**,**/.build/**,.agents/**", "--reporters", "json",
                        "--output", out_dir, "."], cwd=ROOT, capture_output=True, check=False)
        report = Path(out_dir) / "jscpd-report.json"
        data = json.loads(report.read_text(encoding="utf-8")) if report.exists() else {"duplicates": []}
    out = []
    for c in data["duplicates"]:
        sides = [(c["firstFile"], c["secondFile"]), (c["secondFile"], c["firstFile"])]
        for mine, other in sides:
            path = mine["name"]
            if path not in changes or path in synced and other["name"] in synced:
                continue
            if {path.split("/")[0], other["name"].split("/")[0]} == {"Ledger", "LedgerMagnet"}:
                continue  # 整包複製的兩個 App，另外追蹤
            span = set(range(mine["start"], mine["end"] + 1))
            if span & changes[path].added:
                out.append(Finding(path, mine["start"], "DUP951",
                                   f"這段 {c['lines']} 行跟 {other['name']}:{other['start']} 重複：先看能不能共用既有實作"))
                break
    return out


# ---------------------------------------------------------------- 主程式


def run_check(base: str | None, use_tools: bool = True) -> tuple[list[Finding], list[Finding], dict]:
    base = resolve_base(base)
    changes = collect_changes(base)
    files = tracked_files(untracked=True)  # 這次新加、還沒 commit 的文件也算存在
    adr_text = "\n".join(c.text or "" for p, c in changes.items() if p.startswith("docs/adr/"))
    findings: list[Finding] = []
    for change in changes.values():
        if change.text is None:
            if change.is_new:
                size = (ROOT / change.path).stat().st_size if (ROOT / change.path).exists() else 0
                findings += repo_rules(change, size)
            continue
        if is_vendored(change.path):
            continue
        size = len(change.text.encode())
        findings += repo_rules(change, size)
        findings += text_rules(change)
        findings += swift_rules(change)
        findings += size_rule(change, None if change.is_new else base_line_count(base, change.path))
        findings += dependency_rules(change, adr_text)
        findings += workflow_rules(change)
        findings += doc_rules(change, files)
    findings += synced_copy_rules(set(changes), lambda p: (ROOT / p).read_bytes() if (ROOT / p).exists() else b"")
    findings += changelog_rules(changes)
    if use_tools:
        findings += swift_format_findings(changes)
        findings += actionlint_findings(changes)
        findings += zizmor_findings(changes)
        findings += ruff_findings(changes)
        findings += gitleaks_findings(base, changes)
        findings += duplicate_findings(changes)
    kept, ignored = apply_ignores(sorted(set_unique(findings)), {p: c.text or "" for p, c in changes.items()})
    meta = {"base": base, "files": len(changes), "added_lines": sum(len(c.added) for c in changes.values())}
    return kept, ignored, meta


def set_unique(findings: Iterable[Finding]) -> list[Finding]:
    seen, out = set(), []
    for f in findings:
        key = (f.path, f.line, f.rule, f.message)
        if key not in seen:
            seen.add(key)
            out.append(f)
    return out


def report(kept: list[Finding], ignored: list[Finding], meta: dict, github: bool) -> int:
    errors = [f for f in kept if f.level == ERROR]
    warnings = [f for f in kept if f.level == WARNING]
    notices = [f for f in kept if f.level == NOTICE]
    for f in kept:
        where = f"{f.path}:{f.line}" if f.line else f.path
        print(f"{f.level:7} {where}: [{f.rule}] {f.message}")
        if github and f.path != "(tools)":
            msg = f.message.replace("%", "%25").replace("\n", "%0A")
            print(f"::{f.level} file={f.path},line={max(f.line, 1)},title={f.rule} {RULES[f.rule][1]}::{msg}")
    print(f"\n比較基準 {meta['base'][:10]}：{meta['files']} 個檔案、{meta['added_lines']} 行新增或修改。"
          f"錯誤 {len(errors)}、警告 {len(warnings)}、提示 {len(notices)}、quality-ignore 略過 {len(ignored)}。")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if github and summary:
        with open(summary, "a", encoding="utf-8") as fh:
            fh.write("## 品質檢查（只看這次新增或修改的行）\n\n")
            fh.write(f"錯誤 **{len(errors)}**、警告 {len(warnings)}、提示 {len(notices)}、quality-ignore 略過 {len(ignored)}"
                     f"（{meta['files']} 個檔案、{meta['added_lines']} 行）\n\n")
            if kept:
                fh.write("| 等級 | 規則 | 位置 | 說明 |\n|---|---|---|---|\n")
                for f in kept:
                    fh.write(f"| {f.level} | {f.rule} {RULES[f.rule][1]} | `{f.path}:{f.line}` | {f.message.replace('|', '／')} |\n")
            fh.write("\n規則說明與例外寫法：`docs/quality/README.md`。\n")
    return 1 if errors else 0
