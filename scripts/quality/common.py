"""品質工具共用的設定與小工具（只用 Python 標準函式庫）。

這裡集中放：repo 裡有哪些 App、哪些檔案算測試、哪些檔案必須保持一模一樣，
以及讀 git、去掉 Swift 註解與字串的共用函式。新增 App 或共用檔時只改這個檔案。
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


@dataclass(frozen=True)
class App:
    """一個 App（或只有 workflow 的專案）在 repo 裡的位置。"""

    name: str
    key: str  # AI Hub dedupe_key 用的名稱（ai-hub:collab:ios:<key>:<主題>）
    paths: tuple[str, ...]  # 這個 App 的檔案（前綴）
    project: str | None = None  # XcodeGen 的 project.yml
    changelog: str | None = None  # 更新日誌（每次更新要加一筆）
    workflow: str | None = None
    doc: str | None = None  # docs/apps/ 裡的 AI 接手說明


APPS: tuple[App, ...] = (
    App("Toolbox", "toolbox",
        ("Toolbox/", "ToolboxTests/", "Packages/FootprintCore/", "project.yml"),
        project="project.yml", workflow="build.yml", doc="docs/apps/toolbox.md"),
    App("Screenshots", "screenshots", ("Screenshots/",),
        project="Screenshots/project.yml", workflow="screenshots.yml", doc="docs/apps/screenshots.md"),
    App("Recap", "recap", ("Recap/",),
        project="Recap/project.yml", changelog="Recap/Recap/Views/ChangelogView.swift",
        workflow="recap.yml", doc="docs/apps/recap.md"),
    App("Ledger", "ledger", ("Ledger/",),
        project="Ledger/project.yml", changelog="Ledger/Ledger/Views/Settings/ChangelogView.swift",
        workflow="ledger.yml", doc="docs/apps/ledger.md"),
    App("LedgerMagnet", "ledger-magnet", ("LedgerMagnet/",),
        project="LedgerMagnet/project.yml",
        changelog="LedgerMagnet/Ledger/Views/Settings/ChangelogView.swift",
        workflow="ledger-magnet.yml", doc="docs/apps/ledger-magnet.md"),
    App("LiveContainer", "livecontainer", ("LiveContainer/",),
        project="LiveContainer/LiveActivityWidget/project.yml", workflow="livecontainer.yml",
        doc="docs/apps/livecontainer.md"),
    App("EnRecall", "lexi", ("EnRecall/",),
        project="EnRecall/project.yml", changelog="EnRecall/EnRecall/Features/Settings/ChangelogView.swift",
        workflow="enrecall.yml", doc="docs/apps/enrecall.md"),
    App("Sweep", "sweep", ("Sweep/",),
        project="Sweep/project.yml", changelog="Sweep/Sweep/Features/Settings/ChangelogView.swift",
        workflow="sweep.yml", doc="docs/apps/sweep.md"),
    App("DrivePlayer", "driveplayer", ("DrivePlayer/",),
        project="DrivePlayer/project.yml", changelog="DrivePlayer/App/UI/Settings/ChangelogView.swift",
        workflow="driveplayer.yml", doc="docs/apps/driveplayer.md"),
    App("Atmos", "atmos", ("Atmos/",),
        project="Atmos/project.yml", changelog="Atmos/Atmos/Features/Settings/ChangelogView.swift",
        workflow="atmos.yml", doc="docs/apps/atmos.md"),
    App("AIHub", "aihub", ("AIHub/",),
        project="AIHub/project.yml", workflow="aihub.yml", doc="docs/apps/aihub.md"),
    App("HealthMi", "healthmi", (), workflow="healthmi.yml", doc="docs/apps/healthmi.md"),
)

# 規範要求「原封不動複製」的檔案：同一組必須逐位元相同，第一個是正本。
SYNCED_COPIES: tuple[tuple[str, ...], ...] = (
    (
        "LiveContainer/overlay/LiveContainerSwiftUI/LCLiveActivityAttributes.swift",
        "Recap/Recap/Services/LCLiveActivityAttributes.swift",
        "Toolbox/LiveContainer/LCLiveActivityAttributes.swift",
        "Atmos/Atmos/Services/LiveContainer/LCLiveActivityAttributes.swift",
    ),
    (
        "LiveContainer/LiveActivityWidget/LCWidgetSnapshot.swift",
        "EnRecall/EnRecall/Services/LiveContainer/LCWidgetSnapshot.swift",
        "Atmos/Atmos/Services/LiveContainer/LCWidgetSnapshot.swift",
    ),
)

# 上游原文或第三方檔案：不檢查、不改。
VENDORED_PREFIXES: tuple[str, ...] = (
    ".agents/skills/",
    "Ledger/Ledger/Vendor/",
    "LedgerMagnet/Ledger/Vendor/",
)

_TEST_PATTERN = re.compile(r"(^|/)([A-Za-z]*Tests|Fixtures)(/|$)|Tests?\.swift$")


def app_for(path: str) -> App | None:
    for app in APPS:
        if any(path == p or path.startswith(p) for p in app.paths if p):
            return app
    return None


def is_test(path: str) -> bool:
    return bool(_TEST_PATTERN.search(path))


def is_vendored(path: str) -> bool:
    return path.startswith(VENDORED_PREFIXES)


# ---------------------------------------------------------------- git


def git(*args: str, check: bool = True) -> str:
    result = subprocess.run(
        ["git", *args], cwd=ROOT, capture_output=True, text=True, check=False
    )
    if check and result.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} 失敗：{result.stderr.strip()}")
    return result.stdout


def tracked_files(untracked: bool = False) -> list[str]:
    """git 追蹤的檔案；untracked=True 時加上還沒 add、也沒被 .gitignore 的新檔案。"""
    extra = ("--others", "--exclude-standard") if untracked else ()
    return [p for p in git("ls-files", "-z", "--cached", *extra).split("\0") if p]


def read_text(path: str) -> str | None:
    """讀 repo 裡的文字檔；二進位檔或不存在回 None。"""
    full = ROOT / path
    if not full.is_file() or full.is_symlink():
        return None
    data = full.read_bytes()
    if b"\0" in data[:8192]:
        return None
    return data.decode("utf-8", errors="replace")


def which(tool: str) -> str | None:
    """找外部工具：QUALITY_TOOLS_DIR、/opt/swift、scripts/quality/jscpd（npm ci 裝的）、PATH；
    swift-format 另外找 swift 本體旁邊（GitHub 的 ubuntu runner 只把 swift 放進 PATH）。"""
    extra = [os.environ.get("QUALITY_TOOLS_DIR", ""), "/opt/swift/usr/bin",
             str(Path(__file__).resolve().parent / "jscpd/node_modules/.bin")]
    path = os.pathsep.join([p for p in extra if p] + [os.environ.get("PATH", "")])
    found = shutil.which(tool, path=path)
    if not found and tool.startswith("swift-"):
        swift = shutil.which("swift", path=path)
        if swift:
            found = shutil.which(tool, path=str(Path(swift).resolve().parent))
    return found


# ---------------------------------------------------------------- Swift

_SWIFT_TOKEN = re.compile(r'//|/\*|(#+)?"')


def _blank(text: str) -> str:
    return re.sub(r"[^\n]", " ", text)


def swift_code_only(text: str) -> str:
    """把註解和字串內容換成空白，保留換行與字串的引號，行號不變。

    用來避免「字串裡的 try!」或「註解裡的 DispatchQueue」被當成程式。
    字串插值 \\( ) 裡是程式，會保留。
    """
    out: list[str] = []
    i, n = 0, len(text)
    while i < n:
        m = _SWIFT_TOKEN.search(text, i)
        if not m:
            out.append(text[i:])
            break
        out.append(text[i:m.start()])
        i = m.start()
        token = m.group(0)
        if token == "//":
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append(_blank(text[i:j]))
            i = j
        elif token == "/*":
            depth, j = 1, i + 2
            while j < n and depth:
                if text.startswith("/*", j):
                    depth, j = depth + 1, j + 2
                elif text.startswith("*/", j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            out.append(_blank(text[i:j]))
            i = j
        else:
            hashes = m.group(1) or ""
            body_start = i + len(hashes)
            quote = '"""' if text.startswith('"""', body_start) else '"'
            close = quote + hashes
            escape = "\\" + hashes
            out.append(hashes + quote)
            j = seg = body_start + len(quote)
            terminated = False
            while j < n:
                if text.startswith(escape + "(", j):
                    end = _interpolation_end(text, j + len(escape))
                    out.append(_blank(text[seg:j]) + " " * len(escape) + swift_code_only(text[j + len(escape):end]))
                    j = seg = end
                    continue
                if not hashes and text[j] == "\\":
                    j += 2
                    continue
                if text.startswith(close, j):
                    terminated = True
                    break
                if quote == '"' and text[j] == "\n":
                    break
                j += 1
            out.append(_blank(text[seg:j]) + (close if terminated else ""))
            i = j + (len(close) if terminated else 0)
    return "".join(out)


def _interpolation_end(text: str, start: int) -> int:
    """text[start] 是插值的「(」，回傳對應「)」的下一個位置（略過裡面的字串）。"""
    depth, j, n = 0, start, len(text)
    while j < n:
        c = text[j]
        if c == '"':
            k = j + 1
            while k < n and text[k] not in '"\n':
                k += 2 if text[k] == "\\" else 1
            j = k + 1
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    return n


IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


# ---------------------------------------------------------------- 文件裡的路徑

_DOC_TOKEN = re.compile(r"`([^`\s]+)`")
# 只看原始碼與設定檔；.json 多半是執行期或後端的資料檔，不在 repo 裡
_DOC_EXTENSIONS = (".swift", ".yml", ".yaml", ".md", ".py", ".ts", ".sql", ".patch", ".toml", ".sh", ".entitlements")
# 由 CI 或 XcodeGen 產生、不在 repo 裡的檔案
_DOC_GENERATED = {"Secrets.xcconfig", "Info.plist", "test.log", "build.log", "ui-test.log", "build-test.log",
                  "baseline.md", "baseline.json"}  # 後兩個由 quality.py audit --write 產生


# 不檢查文件路徑的 Markdown：上游原文（.agents/ 在講上游 repo 的檔案）、審計自動產生的報告（會引用失效路徑）
DOC_PATH_SKIP: tuple[str, ...] = (".agents/", "docs/quality/baseline.md")


def doc_token_path(token: str) -> str:
    """文件裡反引號內的文字 → repo 路徑：去掉結尾的 /、#錨點、@（@AGENTS.md 是引入語法）、:行號。"""
    path = token.rstrip("/").split("#")[0].removeprefix("@")
    return re.sub(r":\d+(-\d+)?$", "", path)


def doc_path_problems(text: str, files: list[str]) -> list[tuple[int, str]]:
    """Markdown 裡用反引號寫的 repo 路徑，找不到對應檔案的（行號, 路徑）。

    只看「有副檔名的檔案」和「以 repo 第一層資料夾開頭的路徑」；
    各 App 說明常寫相對於 App 原始碼的路徑（例如 `Views/Theme.swift`），所以用後綴比對。
    """
    file_set = set(files)
    basenames = {p.rsplit("/", 1)[-1] for p in files}
    tops = {p.split("/")[0] for p in files if "/" in p}
    problems = []
    for m in _DOC_TOKEN.finditer(text):
        token = doc_token_path(m.group(1))
        if not token or token.startswith(("http", "~", "$", "-", "/", ".")) and not token.startswith((".github/", ".agents/", ".claude/")):
            continue
        if any(c in token for c in "<>*{}|()=,…'\""):
            continue
        is_file = token.endswith(_DOC_EXTENSIONS)
        is_dir = "/" in token and token.split("/")[0] in tops
        if not (is_file or is_dir) or token.rsplit("/", 1)[-1] in _DOC_GENERATED:
            continue
        if token in file_set or ("/" not in token and token in basenames):
            continue
        if any(p.endswith("/" + token) or p.startswith(token + "/") or f"/{token}/" in "/" + p for p in files):
            continue
        problems.append((text.count("\n", 0, m.start()) + 1, m.group(1)))
    return problems
