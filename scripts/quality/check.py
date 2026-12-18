"""PR 品質檢查：只檢查這次「新增或修改的行」，歷史問題不擋。

規則代號與說明在 docs/quality/README.md。每條規則都是純函式（輸入檔案內容與新增的行號，
輸出 Finding），方便單元測試；git、外部工具的部分集中在檔案後半。

例外：在那一行或上一行寫 `quality-ignore: <代號> <原因>`（原因必填），例如
    let url = URL(string: "https://example.com")!  // quality-ignore: SW303 常數網址
資安與關鍵規則（NON_IGNORABLE）不能用例外略過。

外部工具一律 fail-closed：工具異常結束、沒產生報告或報告讀不懂都是 TOOL998 錯誤；
CI（--require-tools）裡工具沒裝也是錯誤（TOOL999）。
"""

from __future__ import annotations

import collections
import json
import os
import re
import subprocess
import tempfile
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from pathlib import Path

from common import (
    APPS, DOC_PATH_SKIP, ROOT, SYNCED_COPIES, app_for, doc_path_problems, doc_token_path, git, is_test,
    is_vendored, read_text, swift_code_only, tracked_files, which,
)

ERROR, WARNING, NOTICE = "error", "warning", "notice"

# 代號 → (等級, 簡述)。等級是預設值；說明與處理方式在 docs/quality/README.md。
RULES: dict[str, tuple[str, str]] = {
    "Q101": (ERROR, "合併衝突標記"),
    "Q102": (ERROR, "行尾空白"),
    "Q103": (ERROR, "用 Tab 縮排"),
    "Q104": (WARNING, "檔案結尾沒有換行"),
    "Q105": (WARNING, "改了品質檢查本身（要人工審查）"),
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
    "DOC902": (ERROR, "AGENTS.md／CLAUDE.md／GEMINI.md 太大（Antigravity 單檔只讀 24,000 bytes）"),
    "DUP951": (WARNING, "新增的程式跟既有程式重複"),
    "SEC991": (ERROR, "疑似金鑰或機密（gitleaks）"),
    "TOOL998": (ERROR, "外部工具執行失敗，檢查沒有完成"),
    "TOOL999": (NOTICE, "外部工具沒有安裝，略過"),  # --require-tools（CI）時是錯誤
}

# 不能用 quality-ignore 略過的規則：資安、會讓資料或發佈出錯、或讓檢查本身失效的。
NON_IGNORABLE = frozenset({
    "Q101", "Q105", "R201", "R203", "C501", "D401", "W701", "W702", "W703", "DOC902", "SEC991",
    "TOOL998", "TOOL999",
})

# 品質檢查本身：改到這些，CI 跑的就是被改過的檢查，結果不能證明安全，要人工審查（Q105）。
QUALITY_SELF: tuple[str, ...] = (
    "scripts/quality/", ".github/workflows/quality.yml", ".gitleaks.toml", ".swift-format", "ruff.toml",
    ".github/actionlint.yaml", ".github/zizmor.yml", ".editorconfig",
)


@dataclass(order=True)
class Finding:
    path: str
    line: int
    rule: str
    message: str
    level: str = field(default="", compare=False)
    reason: str = field(default="", compare=False)  # quality-ignore 寫的原因（只有被略過的才有）

    def __post_init__(self) -> None:
        if not self.level:
            self.level = RULES[self.rule][0]


@dataclass
class Change:
    path: str
    status: str  # A（新增，含複製）、M（修改）、R（改名）
    added: set[int]
    text: str | None = None
    old_path: str | None = None  # 改名前的路徑

    @property
    def is_new(self) -> bool:
        return self.status == "A"


# ---------------------------------------------------------------- 純規則

_TEXT_EXT = (".swift", ".yml", ".yaml", ".py", ".json", ".md", ".ts", ".sh", ".toml", ".xcconfig",
             ".plist", ".entitlements", ".strings", ".txt", ".sql", ".css", ".html", ".js")
_INDENT_STRICT = (".swift", ".yml", ".yaml", ".py", ".toml")
_IGNORE = re.compile(r"quality-ignore:\s*([A-Z]+\d+(?:\s*,\s*[A-Z]+\d+)*)(?:\s+(\S.*))?")
_COMMENT_END = re.compile(r"\*/|-->")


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
    """新增、改名（git mv 成 Secrets.xcconfig 也算）、修改的檔案都檢查；main 上沒有這類檔案，所以不會誤擋舊檔。"""
    out = []
    if _GENERATED.search(change.path):
        out.append(Finding(change.path, 1, "R201", "這是產生出來的檔案，不要提交（XcodeGen 會重產專案檔）"))
    if _SECRET_FILES.search(change.path):
        out.append(Finding(change.path, 1, "R203", "機密設定由 CI 從 Actions Secrets 產生或存在鑰匙圈，不能進公開 repo"))
    if change.is_new and size > 2 * 1024 * 1024:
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


def _top_level_args(call: str) -> str:
    """「(…)」裡第一層的文字：巢狀的 ()、[]、{} 內容拿掉，只留這個呼叫自己的參數標籤。"""
    out, depth = [], 0
    for c in call:
        if c in "([{":
            depth += 1
            if depth == 1:
                continue
        elif c in ")]}":
            depth -= 1
        if depth == 1:
            out.append(c)
    return "".join(out)


# SwiftData 會用到預設存放位置（default.store，在 LiveContainer 裡是大家共用的 App Group）的寫法。
# 在去掉註解與字串的整份程式上比對，所以跨行的寫法也抓得到。
_SWIFTDATA_CALL = re.compile(
    r"(?P<config>\bModelConfiguration(?:\.init)?\s*\(|:\s*ModelConfiguration\s*=\s*\.init\s*\()|"
    r"(?P<container>\bModelContainer(?:\.init)?\s*\(\s*for\s*:)|"
    r"(?P<modifier>\.modelContainer\s*\(\s*for\s*:)"
)
_SWIFTDATA_OK = {
    "config": re.compile(r"\burl\s*:|\bisStoredInMemoryOnly\s*:\s*true\b"),  # 指定位置或只放記憶體
    "container": re.compile(r"\bconfigurations\s*:"),  # 位置由 ModelConfiguration 決定（另外檢查）
    "modifier": re.compile(r"\binMemory\s*:\s*true\b"),
}


def swiftdata_rules(path: str, code: str, added: set[int]) -> list[Finding]:
    out = []
    for m in _SWIFTDATA_CALL.finditer(code):
        kind = m.lastgroup or "config"
        call = _balanced(code, code.index("(", m.start()))
        start = code.count("\n", 0, m.start()) + 1
        if not set(range(start, start + call.count("\n") + 1)) & added:
            continue
        if _SWIFTDATA_OK[kind].search(_top_level_args(call)):
            continue
        out.append(Finding(path, start, "SW305",
                           "SwiftData 一律用 ModelConfiguration(schema:url:) 指到 App 自己 Application Support 裡有 App 名稱的檔案"
                           "（ModelContainer(for:)、.modelContainer(for:)、沒有 url: 的 ModelConfiguration 都會用預設位置，"
                           "在 LiveContainer 裡會跟其他 App 共用，見 docs/adr/0006-swiftdata-store-location.md）；"
                           "測試、預覽用 isStoredInMemoryOnly: true／inMemory: true"))
    return out


def swift_rules(change: Change) -> list[Finding]:
    path, text = change.path, change.text or ""
    if not path.endswith(".swift") or is_vendored(path):
        return []
    test = is_test(path)
    raw = lines_of(text)
    code = swift_code_only(text)
    code_lines = lines_of(code)
    out: list[Finding] = swiftdata_rules(path, code, change.added)

    def has_reason_comment(n: int) -> bool:
        return any("//" in raw[i] for i in (n - 1, n - 2) if 0 <= i < len(raw))

    for n in sorted(change.added):
        if n > len(code_lines):
            continue
        line = code_lines[n - 1]
        if not test and re.search(r"\btry!", line):
            out.append(Finding(path, n, "SW301", "try! 失敗會讓 App 當掉：改用 do/catch 或 try?；真的不可能失敗就用 quality-ignore 寫原因"))
        if not test and re.search(r"\bas!", line):
            out.append(Finding(path, n, "SW302", "as! 轉型失敗會當掉：改用 as? 加 guard"))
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


# project.yml（XcodeGen）的套件：url: 或 github: owner/repo；Package.swift：.package(url: "…")，可以跨行
_YML_PACKAGE = re.compile(r"^\s*(url|github):\s*[\"']?([^\s\"',#]+)")
_SWIFT_PACKAGE_URL = re.compile(r"\burl\s*:\s*\"([^\"]+)\"")


def package_repo(source: str) -> str:
    """套件網址或 github: 的值 → owner/repo（小寫比對用的原文）。"""
    url = source.strip().rstrip("/").removesuffix(".git")
    if "://" not in url:
        url = url.replace(":", "/")  # git@github.com:owner/repo
    return "/".join(url.split("/")[-2:])


def dependency_rules(change: Change, adr_text: str) -> list[Finding]:
    path, text = change.path, change.text or ""
    name = Path(path).name
    if name not in ("project.yml", "Package.swift"):
        return []
    lines = lines_of(text)
    code_lines = lines_of(swift_code_only(text)) if name == "Package.swift" else lines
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
        repo = None
        if name == "Package.swift":
            m = _SWIFT_PACKAGE_URL.search(line)
            # 註解裡的 url: 不算（去掉註解後同一個位置還是 url 才是程式）
            if m and code_lines[n - 1][m.start():m.start() + 3] == "url":
                repo = package_repo(m.group(1))
        elif section_of.get(n):
            m = _YML_PACKAGE.match(line)
            if m:
                repo = package_repo(m.group(2))
        if repo:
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


def synced_copy_rules(changed: set[str], read: Callable[[str], bytes | None]) -> list[Finding]:
    """changed 要包含刪掉的路徑與改名前的路徑；read 讀不到（檔案不在）回 None，跟空檔分開。"""
    out = []
    for group in SYNCED_COPIES:
        if not changed & set(group):
            continue
        canonical = read(group[0])
        if canonical is None:
            out.append(Finding(group[0], 1, "C501",
                               "正本被刪除或改名了：副本要一起處理；真的不再需要同步就先改 scripts/quality/common.py 的 SYNCED_COPIES"))
            continue
        for copy in group[1:]:
            data = read(copy)
            if data is None:
                out.append(Finding(copy, 1, "C501",
                                   f"這份副本被刪除或改名了，要跟 {group[0]} 一模一樣地留在原位（全部一起改）"))
            elif data != canonical:
                out.append(Finding(copy, 1, "C501",
                                   f"這份要跟 {group[0]} 一模一樣（改了就全部一起改）；目前不同"))
    return out


def quality_self_rules(paths: Iterable[str]) -> list[Finding]:
    return [Finding(p, 1, "Q105", "這次改了品質檢查本身（規則、設定或 CI）：CI 跑的是改過的檢查，通過不代表安全；審查者要逐行看這個檔案的改動")
            for p in sorted(set(paths)) if p.startswith(QUALITY_SELF)]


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


# 各工具自動載入的規範檔，每個檔案的上限取最嚴格的客戶端（docs/adr/0001）：
# Antigravity 每個規則檔只讀前 24,000 bytes（超過按行截斷）；Codex 是 32 KiB。
AGENT_DOCS = ("AGENTS.md", "CLAUDE.md", "GEMINI.md")
AGENT_DOC_LIMIT = 24_000
AGENT_DOC_TARGET = 22_000  # 超過就警告，留空間給之後補的規則


def _doc_missing(path: str, n: int, token: str) -> Finding:
    return Finding(path, n, "DOC901", f"`{token}` 不存在：改成正確路徑，或東西已刪就更新文件")


def doc_rules(change: Change, files: list[str]) -> list[Finding]:
    if not change.path.endswith(".md") or is_vendored(change.path) or change.path.startswith(DOC_PATH_SKIP):
        return []
    out = [_doc_missing(change.path, n, token)
           for n, token in doc_path_problems(change.text or "", files) if n in change.added]
    size = len((change.text or "").encode())
    if change.path in AGENT_DOCS and size > AGENT_DOC_TARGET:
        over = size > AGENT_DOC_LIMIT
        out.append(Finding(change.path, 1, "DOC902",
                           f"{size:,} bytes（上限 {AGENT_DOC_LIMIT:,}，目標 {AGENT_DOC_TARGET:,} 以內）：App 的細節移到 docs/apps/，"
                           "跨 App 的說明移到 docs/，這份只留共用規則" + ("" if over else "；還沒超過上限，但快滿了"),
                           level=ERROR if over else WARNING))
    return out


def removed_path_doc_rules(removed: set[str], files: list[str], read: Callable[[str], str | None]) -> list[Finding]:
    """刪掉或改名的檔案：所有文件（不只這次改到的）裡指向它的路徑都標出來。"""
    if not removed:
        return []
    out = []
    for doc in files:
        if not doc.endswith(".md") or is_vendored(doc) or doc.startswith(DOC_PATH_SKIP):
            continue
        for n, token in doc_path_problems(read(doc) or "", files):
            target = doc_token_path(token)
            if any(r == target or r.endswith("/" + target) or r.startswith(target + "/") for r in removed):
                out.append(_doc_missing(doc, n, token))
    return out


def ignore_reason(text: str | None) -> str:
    """quality-ignore 後面的原因：去掉註解結尾（*/、--> 等）之後要有字。"""
    reason = _COMMENT_END.split(text or "", maxsplit=1)[0].strip()
    return reason if re.search(r"\w", reason) else ""


def apply_ignores(findings: list[Finding], read: Callable[[str], str | None]) -> tuple[list[Finding], list[Finding]]:
    """quality-ignore 註解：回傳（保留的、被略過的）。原因沒寫的不算數；NON_IGNORABLE 的規則不能略過。"""
    kept, ignored = [], []
    cache: dict[str, list[str]] = {}
    for f in findings:
        if f.path not in cache:
            cache[f.path] = lines_of(read(f.path) or "") if f.line > 0 else []
        raw = cache[f.path]
        hit = None
        for i in (f.line - 1, f.line - 2):
            if f.line > 0 and 0 <= i < len(raw):
                m = _IGNORE.search(raw[i])
                if m and f.rule in re.split(r"\s*,\s*", m.group(1)):
                    hit = m
                    break
        reason = ignore_reason(hit.group(2)) if hit else ""
        if hit and f.rule in NON_IGNORABLE:
            f.message += "（這條規則不能用 quality-ignore 略過）"
            kept.append(f)
        elif hit and reason:
            f.reason = reason
            ignored.append(f)
        else:
            if hit:
                f.message += "（quality-ignore 要寫原因）"
            kept.append(f)
    return kept, ignored


# ---------------------------------------------------------------- git


def resolve_base(base: str | None) -> str:
    """比較基準＝基準分支與 HEAD 的分岔點（PR 落後 main 時，main 的新改動不算這次的）。

    指定的 base 找不到就直接失敗：不會退回去跟 HEAD 自己比，變成什麼都沒檢查。
    """
    if base:
        if set(base) == {"0"}:
            raise SystemExit(f"比較基準 {base} 是全 0（新分支第一次 push）：用 --base <commit 或分支> 指定")
        try:
            git("rev-parse", "--verify", "--quiet", base + "^{commit}")
            return git("merge-base", base, "HEAD").strip()
        except RuntimeError as e:
            raise SystemExit(f"找不到比較基準 {base}（{e}）：確認 commit 已經 fetch，或用 --base 指定別的") from e
    for ref in ("origin/main", "main"):
        if git("rev-parse", "--verify", "--quiet", ref, check=False).strip():
            return git("merge-base", "HEAD", ref).strip()
    raise SystemExit("找不到比較基準：用 --base <commit> 指定")


def _name_status(base: str) -> list[tuple[str, str, str]]:
    """（狀態, 舊路徑, 新路徑）。用 -z，中文或有空白的檔名才不會被 git 加引號。"""
    tokens = git("diff", "--name-status", "-z", "-M", "--no-ext-diff", base).split("\0")
    out, i = [], 0
    while i < len(tokens) and tokens[i]:
        status = tokens[i][0]
        if status in "RC":
            out.append((status, tokens[i + 1], tokens[i + 2]))
            i += 3
        else:
            out.append((status, tokens[i + 1], tokens[i + 1]))
            i += 2
    return out


def collect_changes(base: str) -> tuple[dict[str, Change], set[str]]:
    """比較基準到工作目錄（含還沒 commit 的修改與新檔案）之間：每個檔案新增或修改了哪幾行，
    以及不見了的路徑（刪除的、改名前的舊路徑）。"""
    changes: dict[str, Change] = {}
    removed: set[str] = set()
    for status, old, new in _name_status(base):
        if status == "D":
            removed.add(old)
        elif status == "R":
            removed.add(old)
            changes[new] = Change(new, "R", set(), old_path=old)
        elif status in "AC":
            changes[new] = Change(new, "A", set())
        else:  # M；T（類型改變，例如符號連結變成檔案）、U（合併衝突沒解完）也當成修改
            changes[new] = Change(new, "M", set())
    untracked = {p for p in git("ls-files", "-z", "--others", "--exclude-standard").split("\0") if p}
    for path in untracked:
        changes[path] = Change(path, "A", set())
    for path, change in changes.items():
        change.text = read_text(path)
        if change.text is None:
            continue
        if path in untracked:
            change.added = set(range(1, len(lines_of(change.text)) + 1))
            continue
        paths = [change.old_path, path] if change.old_path else [path]
        diff = git("diff", "-U0", "-M", "--no-color", "--no-ext-diff", base, "--", *paths)
        for m in re.finditer(r"^@@ -\S+ \+(\d+)(?:,(\d+))? @@", diff, re.M):
            start, count = int(m.group(1)), int(m.group(2) or "1")
            change.added.update(range(start, start + count))
    return changes, removed


def base_blob(base: str, path: str) -> bytes | None:
    result = subprocess.run(["git", "show", f"{base}:{path}"], cwd=ROOT, capture_output=True, check=False)
    return result.stdout if result.returncode == 0 else None


def base_line_count(base: str, path: str) -> int | None:
    data = base_blob(base, path)
    return None if data is None else len(data.decode("utf-8", "replace").splitlines())


def write_base_versions(base: str, changes: dict[str, Change], paths: list[str], dest: Path,
                        context: str | None = None) -> list[str]:
    """把 paths 在比較基準的內容寫到 dest 底下同樣的相對路徑（改名的檔案用舊路徑的內容），
    回傳比較基準裡有的那幾個。context：這個資料夾在比較基準的其他檔案也寫進去（給工具解析引用）。"""
    def put(rel: str, data: bytes) -> None:
        target = dest / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)

    if context:
        for rel in git("ls-tree", "-r", "-z", "--name-only", base, "--", context).split("\0"):
            data = base_blob(base, rel) if rel else None
            if data is not None:
                put(rel, data)
    present = []
    for rel in paths:
        data = base_blob(base, changes[rel].old_path or rel)
        if data is not None:
            put(rel, data)
            present.append(rel)
    return present


def new_problems(now: list[tuple[str, int, str]], before: list[tuple[str, int, str]],
                 changes: dict[str, Change]) -> list[tuple[str, int, str]]:
    """（路徑, 行, 訊息）。要報的＝新增或修改的行上的全部，加上同一個檔案、同一個訊息比比較基準多出來的
    （例如刪掉 import 讓沒改到的那行變成未定義名稱）。舊的問題留在原地不報。"""
    before_count = collections.Counter((p, msg) for p, _, msg in before)
    groups: dict[tuple[str, str], list[tuple[str, int, str]]] = collections.defaultdict(list)
    for item in now:
        groups[(item[0], item[2])].append(item)
    out = []
    for key, items in groups.items():
        added = changes[key[0]].added if key[0] in changes else set()
        on_added = [i for i in items if i[1] in added]
        others = [i for i in items if i[1] not in added]
        extra = len(items) - before_count[key] - len(on_added)
        out += on_added + others[:max(0, extra)]
    return sorted(out)


# ---------------------------------------------------------------- 外部工具（一律 fail-closed）


class ToolError(Exception):
    """外部工具沒有正常完成：結束碼不對、沒有報告、報告讀不懂。"""


def tool_missing(name: str, why: str, required: bool = False) -> Finding:
    if required:
        return Finding("(tools)", 0, "TOOL999", f"{name} 沒有安裝，{why.strip()}沒有做；CI 一定要有這個工具"
                                                "（安裝方法見 docs/quality/README.md）", level=ERROR)
    return Finding("(tools)", 0, "TOOL999", f"{name} 沒有安裝，略過{why}；CI 會跑")


def tool_failed(name: str, why: str, path: str = "(tools)", line: int = 0) -> Finding:
    return Finding(path, line, "TOOL998", f"{name} {why}：這項檢查沒有完成，當成失敗"
                                          "（工具壞了、版本不對或設定檔有錯；修好再跑，不能略過）")


def run_tool(name: str, args: list[str], ok: Iterable[int], cwd: Path | None = None,
             show_output: bool = True) -> subprocess.CompletedProcess:
    """跑外部工具；結束碼不在 ok 裡就丟 ToolError（show_output=False 時不把工具的輸出放進訊息）。"""
    try:
        result = subprocess.run(args, cwd=cwd or ROOT, capture_output=True, text=True, encoding="utf-8",
                                errors="replace", check=False)
    except OSError as e:
        raise ToolError(f"無法執行（{e.strerror or e.__class__.__name__}）") from e
    if result.returncode not in set(ok):
        first = next((s.strip() for s in (result.stderr + "\n" + result.stdout).splitlines() if s.strip()), "")
        detail = f"：{first[:200]}" if first and show_output else ""
        raise ToolError(f"結束碼 {result.returncode}{detail}")
    return result


def _rel(path: str, cwd: Path) -> str:
    return os.path.relpath(path, cwd) if os.path.isabs(path) else path


_DIAG = re.compile(r"(.+?):(\d+):\d+: (\w+): (.*)")


def swift_format_findings(changes: dict[str, Change], required: bool = False) -> list[Finding]:
    files = [p for p, c in changes.items() if p.endswith(".swift") and c.text and not is_vendored(p) and not is_test(p)]
    if not files:
        return []
    tool = which("swift-format")
    if not tool:
        return [tool_missing("swift-format", "強制解包與隱式解包型別檢查", required)]
    try:
        # 結束碼：0＝沒問題或只有警告；1＝有檔案讀不懂或設定檔錯（輸出裡要看得到是哪個檔案）
        result = run_tool("swift-format", [tool, "lint", "--configuration", str(ROOT / ".swift-format"), *files], ok={0, 1})
    except ToolError as e:
        return [tool_failed("swift-format", str(e))]
    out = []
    for line in (result.stdout + result.stderr).splitlines():
        m = _DIAG.match(line)
        if not m:
            continue
        path, n, severity, message = _rel(m.group(1), ROOT), int(m.group(2)), m.group(3), m.group(4)
        if severity == "error":
            out.append(tool_failed("swift-format", f"讀不懂這個檔案（{message[:120]}），強制解包與隱式解包型別沒有檢查；"
                                                   "確認語法正確", path=path, line=n))
            continue
        rule = re.match(r"\[(\w+)\]", message)
        if not rule or path not in changes or n not in changes[path].added:
            continue
        if rule.group(1) == "NeverForceUnwrap":
            out.append(Finding(path, n, "SW303", "強制解包會讓 App 當掉：用 if let／guard let／??；常數網址之類確定不會失敗的寫 quality-ignore 原因"))
        elif rule.group(1) == "NeverUseImplicitlyUnwrappedOptionals":
            out.append(Finding(path, n, "SW304", "不要用 Type!：用一般 Optional 或在 init 給值"))
    if result.returncode != 0 and not any(f.rule == "TOOL998" for f in out):
        first = next((s.strip() for s in (result.stderr + "\n" + result.stdout).splitlines() if s.strip()), "")
        out.append(tool_failed("swift-format", f"結束碼 {result.returncode}，沒有指出哪個檔案（{first[:200]}）"))
    return out


def _lint_lines(name: str, args: list[str], cwd: Path) -> list[tuple[str, int, str]]:
    """跑 actionlint／ruff（結束碼 0＝沒問題、1＝有問題，其他＝工具壞了），解析「路徑:行:欄: 訊息」。"""
    result = run_tool(name, args, ok={0, 1}, cwd=cwd)
    problems = []
    for line in result.stdout.splitlines():
        m = re.match(r"(.+?):(\d+):\d+: (.*)", line)
        if m:
            problems.append((_rel(m.group(1), cwd), int(m.group(2)), m.group(3)))
    if result.returncode == 1 and not problems:
        raise ToolError("結束碼 1，但輸出裡沒有看得懂的問題")
    return problems


def actionlint_findings(base: str, changes: dict[str, Change], required: bool = False) -> list[Finding]:
    files = [p for p in changes if p.startswith(".github/workflows/") and p.endswith((".yml", ".yaml")) and changes[p].text]
    if not files:
        return []
    tool = which("actionlint")
    if not tool:
        return [tool_missing("actionlint", " workflow 檢查", required)]
    args = [tool, "-oneline", "-no-color", "-config-file", str(ROOT / ".github/actionlint.yaml")]
    try:
        now = _lint_lines("actionlint", args + files, ROOT)
        with tempfile.TemporaryDirectory() as tmp:
            present = write_base_versions(base, changes, files, Path(tmp), context=".github/")
            before = _lint_lines("actionlint", args + present, Path(tmp)) if present else []
    except ToolError as e:
        return [tool_failed("actionlint", str(e))]
    return [Finding(p, n, "W704", msg) for p, n, msg in new_problems(now, before, changes)]


def zizmor_findings(changes: dict[str, Change], required: bool = False) -> list[Finding]:
    files = [p for p in changes if p.startswith(".github/workflows/") and p.endswith((".yml", ".yaml")) and changes[p].text]
    if not files:
        return []
    tool = which("zizmor")
    if not tool:
        return [tool_missing("zizmor", " workflow 資安檢查", required)]
    out = []
    try:
        # 結束碼：0＝沒有發現；10～14＝有發現（依嚴重度）；1、2、3＝錯誤（設定檔、參數、讀不懂 workflow）
        result = run_tool("zizmor", [tool, "--offline", "--format", "json", "--config", str(ROOT / ".github/zizmor.yml"),
                                     *files], ok={0, 10, 11, 12, 13, 14})
        data = json.loads(result.stdout)
        if not isinstance(data, list):
            raise ToolError("輸出不是 JSON 陣列")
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
    except ToolError as e:
        return [tool_failed("zizmor", str(e))]
    except (ValueError, KeyError, TypeError, AttributeError) as e:
        return [tool_failed("zizmor", f"輸出讀不懂（{e.__class__.__name__}）")]
    return out


def _zizmor_path(loc: dict) -> str:
    key = loc["symbolic"]["key"]
    local = key.get("Local", {}) if isinstance(key, dict) else {}
    given = local.get("verbatim_path") or local.get("given_path") or ""
    return os.path.relpath(given, ROOT) if os.path.isabs(given) else given


_RUFF_CONFIGS = ("ruff.toml", ".ruff.toml", "pyproject.toml")


def ruff_findings(base: str, changes: dict[str, Change], required: bool = False) -> list[Finding]:
    files = [p for p in changes if p.endswith(".py") and changes[p].text]
    if not files:
        return []
    tool = which("ruff")
    if not tool:
        return [tool_missing("ruff", " Python 檢查", required)]
    args = [tool, "check", "--output-format", "concise", "--quiet", "--no-cache"]
    try:
        now = _lint_lines("ruff", args + files, ROOT)
        with tempfile.TemporaryDirectory() as tmp:
            present = write_base_versions(base, changes, files, Path(tmp))
            for name in _RUFF_CONFIGS:  # 比較基準的程式也用現在的設定檢查，兩邊才比得起來
                if (ROOT / name).is_file():
                    (Path(tmp) / name).write_bytes((ROOT / name).read_bytes())
            before = _lint_lines("ruff", args + present, Path(tmp)) if present else []
    except ToolError as e:
        return [tool_failed("ruff", str(e))]
    return [Finding(p, n, "PY801", msg) for p, n, msg in new_problems(now, before, changes)]


def _gitleaks_report(tool: str, args: list[str], report: Path) -> list[dict]:
    # 結束碼：0＝沒有發現、1＝有發現；設定檔錯也是 1 但不會產生報告，所以一定要讀到報告
    result = run_tool("gitleaks", [tool, *args, "--report-format", "json", "--report-path", str(report)], ok={0, 1},
                      show_output=False)
    if not report.is_file():
        raise ToolError(f"結束碼 {result.returncode}，沒有產生報告")
    try:
        data = json.loads(report.read_text(encoding="utf-8"))
    except ValueError as e:
        raise ToolError("報告不是 JSON") from e
    if not isinstance(data, list) or not all(isinstance(f, dict) for f in data):
        raise ToolError("報告格式不對")
    if result.returncode == 1 and not data:
        raise ToolError("結束碼 1，但報告是空的")
    return data


def gitleaks_findings(base: str, changes: dict[str, Change], required: bool = False) -> list[Finding]:
    tool = which("gitleaks")
    if not tool:
        return [tool_missing("gitleaks", "機密掃描", required)]
    config = ["--no-banner", "--redact", "--config", str(ROOT / ".gitleaks.toml")]
    out = []
    try:
        with tempfile.TemporaryDirectory() as tmp:
            results = []
            if git("rev-list", "--count", f"{base}..HEAD").strip() != "0":
                results += _gitleaks_report(tool, ["git", *config, "--log-opts", f"{base}..HEAD", "."],
                                            Path(tmp) / "commits.json")
            dirty = [p for p, c in changes.items() if c.text is not None]
            stage = Path(tmp) / "work"
            if dirty and git("status", "--porcelain").strip():
                for p in dirty:
                    (stage / p).parent.mkdir(parents=True, exist_ok=True)
                    (stage / p).write_text(changes[p].text or "", encoding="utf-8")
                results += _gitleaks_report(tool, ["dir", *config, str(stage)], Path(tmp) / "work.json")
            seen = set()
            for f in results:
                path = f["File"]
                if path.startswith(str(stage)):
                    path = os.path.relpath(path, stage)
                key = (path, f["StartLine"], f["RuleID"])
                if key in seen:
                    continue
                seen.add(key)
                where = f"（commit {f['Commit'][:7]}）" if f.get("Commit") else ""
                out.append(Finding(path, int(f["StartLine"]), "SEC991",
                                   f"{f['RuleID']}{where}：疑似機密。真的是機密就移除並換掉那把金鑰（已推上 GitHub 就當作外洩）；"
                                   "是測試假資料就加進 .gitleaks.toml 的 allowlist"))
    except ToolError as e:
        return [tool_failed("gitleaks", str(e))]
    except (KeyError, TypeError, ValueError) as e:
        return [tool_failed("gitleaks", f"報告讀不懂（{e.__class__.__name__}）")]
    return out


def duplicate_findings(changes: dict[str, Change], required: bool = False) -> list[Finding]:
    swift = [p for p in changes if p.endswith(".swift") and changes[p].text and not is_vendored(p)]
    if not swift:
        return []
    tool = which("jscpd")
    if not tool:
        return [tool_missing("jscpd", "重複程式偵測", required)]
    synced = {p for g in SYNCED_COPIES for p in g}
    try:
        with tempfile.TemporaryDirectory() as out_dir:
            run_tool("jscpd", [tool, "--silent", "--format", "swift", "--min-lines", "10", "--min-tokens", "80",
                               "--ignore", "**/Vendor/**,**/.build/**,**/node_modules/**,.agents/**",
                               "--reporters", "json", "--output", out_dir, "."], ok={0})
            report = Path(out_dir) / "jscpd-report.json"
            if not report.is_file():
                raise ToolError("沒有產生報告")
            data = json.loads(report.read_text(encoding="utf-8"))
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
    except ToolError as e:
        return [tool_failed("jscpd", str(e))]
    except (KeyError, TypeError, ValueError) as e:
        return [tool_failed("jscpd", f"報告讀不懂（{e.__class__.__name__}）")]
    return out


# ---------------------------------------------------------------- 主程式


def run_check(base: str | None, use_tools: bool = True,
              require_tools: bool = False) -> tuple[list[Finding], list[Finding], dict]:
    """require_tools：外部工具沒裝也算錯誤（CI 用，fail-closed）。"""
    base = resolve_base(base)
    changes, removed = collect_changes(base)
    # 這次新加、還沒 commit 的文件也算存在；刪掉但還沒 git rm 的不算
    files = [p for p in tracked_files(untracked=True) if os.path.lexists(ROOT / p)]
    adr_text = "\n".join(c.text or "" for p, c in changes.items() if p.startswith("docs/adr/"))
    findings: list[Finding] = []
    for change in changes.values():
        if change.text is None:  # 二進位檔、符號連結
            full = ROOT / change.path
            findings += repo_rules(change, full.stat().st_size if full.is_file() else 0)
            continue
        if is_vendored(change.path):
            continue
        findings += repo_rules(change, len(change.text.encode()))
        findings += text_rules(change)
        findings += swift_rules(change)
        findings += size_rule(change, None if change.is_new else base_line_count(base, change.old_path or change.path))
        findings += dependency_rules(change, adr_text)
        findings += workflow_rules(change)
        findings += doc_rules(change, files)

    def read_bytes(p: str) -> bytes | None:
        full = ROOT / p
        return full.read_bytes() if full.is_file() else None

    findings += synced_copy_rules(set(changes) | removed, read_bytes)
    findings += removed_path_doc_rules(removed, files, read_text)
    findings += quality_self_rules([*changes, *removed])
    findings += changelog_rules(changes)
    if use_tools:
        findings += swift_format_findings(changes, require_tools)
        findings += actionlint_findings(base, changes, require_tools)
        findings += zizmor_findings(changes, require_tools)
        findings += ruff_findings(base, changes, require_tools)
        findings += gitleaks_findings(base, changes, require_tools)
        findings += duplicate_findings(changes, require_tools)
    texts = {p: c.text for p, c in changes.items()}
    kept, ignored = apply_ignores(sorted(set_unique(findings)), lambda p: texts[p] if p in texts else read_text(p))
    meta = {"base": base, "files": len(changes), "removed": len(removed),
            "added_lines": sum(len(c.added) for c in changes.values())}
    return kept, ignored, meta


def set_unique(findings: Iterable[Finding]) -> list[Finding]:
    seen, out = set(), []
    for f in findings:
        key = (f.path, f.line, f.rule, f.message)
        if key not in seen:
            seen.add(key)
            out.append(f)
    return out


def _gh_data(text: str) -> str:
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def _gh_prop(text: str) -> str:
    return _gh_data(text).replace(":", "%3A").replace(",", "%2C")


def _cell(text: str, limit: int = 300) -> str:
    text = " ".join(text.split())
    return (text[:limit] + "…" if len(text) > limit else text).replace("|", "／").replace("`", "'")


def report(kept: list[Finding], ignored: list[Finding], meta: dict, github: bool) -> int:
    errors = [f for f in kept if f.level == ERROR]
    warnings = [f for f in kept if f.level == WARNING]
    notices = [f for f in kept if f.level == NOTICE]
    self_review = sorted({f.path for f in kept if f.rule == "Q105"})
    for f in kept:
        where = f"{f.path}:{f.line}" if f.line else f.path
        print(f"{f.level:7} {where}: [{f.rule}] {f.message}")
        if github:
            title = _gh_prop(f"{f.rule} {RULES[f.rule][1]}")
            place = "" if f.path == "(tools)" else f"file={_gh_prop(f.path)},line={max(f.line, 1)},"
            print(f"::{f.level} {place}title={title}::{_gh_data(f.message)}")
    for f in ignored:
        print(f"略過    {f.path}:{f.line}: [{f.rule}] quality-ignore 原因：{_cell(f.reason, 120)}")
    removed = f"、{meta['removed']} 個刪除或改名" if meta.get("removed") else ""
    print(f"\n比較基準 {meta['base'][:10]}：{meta['files']} 個檔案{removed}、{meta['added_lines']} 行新增或修改。"
          f"錯誤 {len(errors)}、警告 {len(warnings)}、提示 {len(notices)}、quality-ignore 略過 {len(ignored)}。")
    if self_review:
        print("注意：這次改了品質檢查本身（" + "、".join(self_review) + "），通過不代表安全，要人工審查。")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if github and summary:
        with open(summary, "a", encoding="utf-8") as fh:
            fh.write("## 品質檢查（只看這次新增或修改的行）\n\n")
            if self_review:
                fh.write("> [!WARNING]\n> **要人工審查**：這次改了品質檢查本身，CI 跑的是改過的版本，通過不代表安全。"
                         "審查者要逐行看：" + "、".join(f"`{p}`" for p in self_review) + "\n\n")
            fh.write(f"錯誤 **{len(errors)}**、警告 {len(warnings)}、提示 {len(notices)}、quality-ignore 略過 {len(ignored)}"
                     f"（{meta['files']} 個檔案{removed}、{meta['added_lines']} 行）\n\n")
            if kept:
                fh.write("| 等級 | 規則 | 位置 | 說明 |\n|---|---|---|---|\n")
                for f in kept:
                    fh.write(f"| {f.level} | {f.rule} {RULES[f.rule][1]} | `{f.path}:{f.line}` | {_cell(f.message)} |\n")
            if ignored:
                # 只列位置、規則和作者寫的原因，不列那一行的程式內容
                fh.write("\n### quality-ignore 略過的項目\n\n| 位置 | 規則 | 原因 |\n|---|---|---|\n")
                for f in ignored:
                    fh.write(f"| `{f.path}:{f.line}` | {f.rule} {RULES[f.rule][1]} | {_cell(f.reason, 120)} |\n")
            fh.write("\n規則說明與例外寫法：`docs/quality/README.md`。\n")
    return 1 if errors else 0
