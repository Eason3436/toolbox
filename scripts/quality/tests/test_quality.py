"""品質工具的單元測試：python3 -m unittest discover -s scripts/quality/tests

外部工具（ruff、actionlint、zizmor、gitleaks、jscpd、swift-format）的「真實工具」測試在有裝的時候才跑；
CI 全部都裝，所以每次 PR 都會用真的工具驗證結束碼與報告解析。fail-closed 的測試用假工具，不需要安裝。
"""

from __future__ import annotations

import io
import json
import os
import random
import shutil
import stat
import string
import subprocess
import sys
import tempfile
import textwrap
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import audit  # noqa: E402
import check  # noqa: E402
import common  # noqa: E402
import quality  # noqa: E402
from check import Change, Finding  # noqa: E402

REPO = common.ROOT


def change(path: str, text: str, added: set[int] | None = None, status: str = "M") -> Change:
    lines = text.split("\n")
    return Change(path, status, set(range(1, len(lines) + 1)) if added is None else added, text)


def rules(findings: list[Finding]) -> list[str]:
    return sorted(f.rule for f in findings)


class SwiftCodeOnlyTests(unittest.TestCase):
    def test_strips_comments_and_strings_but_keeps_interpolation(self) -> None:
        src = 'let a = "try! \\(foo!)" // try!\n/* try! /* x */ */ let b = try! c()'
        out = common.swift_code_only(src)
        self.assertEqual(len(out), len(src))
        self.assertEqual(out.count("\n"), 1)
        self.assertNotIn("try!", out.split("\n")[0])
        self.assertIn("(foo!)", out)
        self.assertIn("try! c()", out)

    def test_raw_and_multiline_strings(self) -> None:
        src = 'let r = #"a \\#(x) "q" try!"#\nlet m = """\n try! \\(MealTime.hint)\n"""\n'
        out = common.swift_code_only(src)
        self.assertNotIn("try!", out)
        self.assertIn("MealTime", out)
        self.assertIn("(x)", out)


class TextRuleTests(unittest.TestCase):
    def test_only_added_lines(self) -> None:
        c = change("a.swift", "ok  \nbad  \n", added={2})
        self.assertEqual([(f.rule, f.line) for f in check.text_rules(c)], [("Q102", 2)])

    def test_tabs_conflict_markers_and_markdown(self) -> None:
        self.assertEqual(rules(check.text_rules(change("a.yml", "\tx: 1\n<<<<<<< HEAD\n"))), ["Q101", "Q103"])
        self.assertEqual(check.text_rules(change("a.md", "line with break  \n=======\n")), [])
        self.assertEqual(check.text_rules(change("p.patch", "context \n")), [])

    def test_final_newline(self) -> None:
        self.assertEqual(rules(check.text_rules(change("a.swift", "let x = 1"))), ["Q104"])


class RepoRuleTests(unittest.TestCase):
    def test_new_renamed_and_modified_secret_files(self) -> None:
        for status in ("A", "R", "M"):
            found = check.repo_rules(change("EnRecall/EnRecall/Config/Secrets.xcconfig", "K = v\n", status=status), 10)
            self.assertEqual(rules(found), ["R203"], status)
        self.assertEqual(rules(check.repo_rules(change("X.xcodeproj/project.pbxproj", "", status="R"), 1)), ["R201"])

    def test_large_file_only_when_new(self) -> None:
        big = 3 * 1024 * 1024
        self.assertEqual(rules(check.repo_rules(change("a.bin", "", status="A"), big)), ["R202"])
        self.assertEqual(check.repo_rules(change("a.bin", "", status="R"), big), [])


class SwiftRuleTests(unittest.TestCase):
    def test_force_try_in_app_but_not_tests_or_strings(self) -> None:
        self.assertEqual(rules(check.swift_rules(change("Recap/Recap/A.swift", "let x = try! f()\n"))), ["SW301"])
        self.assertEqual(check.swift_rules(change("Recap/Tests/ATests.swift", "let x = try! f()\n")), [])
        self.assertEqual(check.swift_rules(change("Recap/Recap/A.swift", 'let s = "try! f()"\n')), [])

    def test_force_cast_at_end_of_line(self) -> None:
        for src in ("let x = y as! Foo\n", "let x = y as!\n    Foo\n", "let x = y as!Foo\n"):
            self.assertEqual(rules(check.swift_rules(change("A/A.swift", src, added={1}))), ["SW302"], src)
        self.assertEqual(check.swift_rules(change("A/A.swift", "let x = y as? Foo // as! 不行\n")), [])

    def test_swiftdata_default_store(self) -> None:
        bad = [
            "let c = ModelConfiguration(schema: schema)\n",
            'let c = ModelConfiguration("Ledger", schema: schema)\n',
            "x.modelContainer(for: Item.self)\n",
            "let c = ModelConfiguration(\n    schema: schema\n)\n",
            # 審查找到的繞過寫法
            "let c = try ModelContainer(for: Item.self)\n",
            "let c = try ModelContainer.init(for: Item.self, migrationPlan: Plan.self)\n",
            "WindowGroup { V() }\n.modelContainer(\n    for: Item.self\n)\n",
            "let c = ModelConfiguration(schema: s, isStoredInMemoryOnly: false)\n",
            "let c = ModelConfiguration(schema: s, isStoredInMemoryOnly: inMemory)\n",
            "let c: ModelConfiguration = .init(schema: s)\n",
            'let c = ModelConfiguration(schema: s, groupContainer: .identifier("group.x"))\n',
            # 巢狀呼叫裡的 url: 不算數
            "let c = ModelConfiguration(schema: Schema(url: u))\n",
        ]
        for src in bad:
            found = check.swift_rules(change("Sweep/Sweep/A.swift", src))
            self.assertEqual(rules(found), ["SW305"], src)
        good = [
            "let c = ModelConfiguration(schema: schema, url: url)\n",
            "let c = ModelConfiguration(\n    schema: schema,\n    url: url\n)\n",
            "let c = ModelConfiguration(isStoredInMemoryOnly: true)\n",
            "let c = ModelConfiguration(schema: s, isStoredInMemoryOnly: true)\n",
            "x.modelContainer(container)\n",
            "let c = try ModelContainer(for: schema, configurations: config)\n",
            "let c = try ModelContainer(\n    for: Item.self,\n    configurations: ModelConfiguration(schema: s, url: u)\n)\n",
            "#Preview { V().modelContainer(for: Item.self, inMemory: true) }\n",
            "// .modelContainer(for: Item.self)\n",
            'let s = "ModelContainer(for: Item.self)"\n',
            "let c = myModelContainer(for: Item.self)\n",
        ]
        for src in good:
            self.assertEqual(check.swift_rules(change("Sweep/Sweep/A.swift", src)), [], src)

    def test_swiftdata_multiline_only_inner_line_changed(self) -> None:
        src = "WindowGroup { V() }\n    .modelContainer(\n        for: Item.self\n    )\n"
        found = check.swift_rules(change("Sweep/Sweep/A.swift", src, added={3}))
        self.assertEqual([(f.rule, f.line) for f in found], [("SW305", 2)])
        self.assertEqual(check.swift_rules(change("Sweep/Sweep/A.swift", src, added={1})), [])

    def test_unchecked_sendable_needs_comment(self) -> None:
        self.assertEqual(rules(check.swift_rules(change("A/A.swift", "final class C: @unchecked Sendable {}\n"))), ["SW306"])
        ok = "// 只在 serial queue 上用\nfinal class C: @unchecked Sendable {}\n"
        self.assertEqual(check.swift_rules(change("A/A.swift", ok, added={2})), [])

    def test_old_apis(self) -> None:
        src = "DispatchQueue.main.async {}\ntry await Task.sleep(nanoseconds: 1)\nText(\"a\").foregroundColor(.red)\nprint(x)\n"
        self.assertEqual(rules(check.swift_rules(change("Atmos/Atmos/A.swift", src))), ["SW307"] * 4)

    def test_app_colors(self) -> None:
        bad = 'Text("a").foregroundStyle(.white)\nlet c = Color(hex: "#FFAA00")\nlet d = Color.black\n'
        found = check.swift_rules(change("EnRecall/EnRecall/Features/Home/X.swift", bad))
        self.assertEqual(rules(found), ["SW308"] * 3)
        self.assertTrue(all(f.level == "error" for f in found))
        self.assertEqual(check.swift_rules(change("EnRecall/EnRecall/DesignSystem/Theme.swift", bad)), [])
        self.assertEqual(check.swift_rules(change("EnRecall/EnRecall/Features/X.swift", "let w = Font.Weight.black\n")), [])
        recap = check.swift_rules(change("Recap/Recap/Views/X.swift", "let d = Color.black\n"))
        self.assertEqual([f.level for f in recap], ["warning"])

    def test_vendored_is_skipped(self) -> None:
        self.assertEqual(check.swift_rules(change("Ledger/Ledger/Vendor/PulsoIcon/X.swift", "try! x\n")), [])


class SizeRuleTests(unittest.TestCase):
    def test_growth_past_limit(self) -> None:
        text = "let x = 1\n" * 801
        self.assertEqual(rules(check.size_rule(change("A/A.swift", text), 790)), ["SW309"])
        self.assertEqual(check.size_rule(change("A/A.swift", text), 900), [])
        self.assertEqual(rules(check.size_rule(change("A/A.swift", "x\n" * 600, status="A"), None)), ["SW309"])


class DependencyRuleTests(unittest.TestCase):
    YML = (
        "name: X\n"
        "packages:\n"
        "  Foo:\n"
        "    url: https://github.com/acme/Foo.git\n"
        "    branch: main\n"
        "targets:\n"
        "  X:\n"
        "    info:\n"
        "      properties:\n"
        "        CFBundleDisplayName: 記帳\n"
        "    deploymentTarget:\n"
        '      iOS: "27.0"\n'
        "    type: app-extension\n"
        "    url: https://example.com/not-a-package\n"
    )

    def test_project_yml(self) -> None:
        found = check.dependency_rules(change("Ledger/project.yml", self.YML), adr_text="")
        self.assertEqual(rules(found), ["D401", "D402", "D403", "D404", "D405"])

    def test_adr_allows_new_package(self) -> None:
        found = check.dependency_rules(change("Ledger/project.yml", self.YML), adr_text="採用 acme/Foo，因為…")
        self.assertNotIn("D401", rules(found))

    def test_project_yml_quoted_url_and_github_key(self) -> None:
        yml = 'packages:\n  Foo:\n    url: "https://github.com/acme/Foo.git"\n  Bar:\n    github: acme/Bar\n'
        found = check.dependency_rules(change("Ledger/project.yml", yml), adr_text="")
        self.assertEqual(sorted(f.message.split("：")[0] for f in found), ["新增套件 acme/Bar", "新增套件 acme/Foo"])
        self.assertEqual(check.dependency_rules(change("Ledger/project.yml", yml), "acme/Foo 與 acme/Bar 的 ADR"), [])

    def test_package_swift(self) -> None:
        src = 'dependencies: [.package(url: "https://github.com/apple/swift-numerics", from: "1.0.0")]\n'
        self.assertEqual(rules(check.dependency_rules(change("Pkg/Package.swift", src), "")), ["D401"])

    def test_package_swift_multiline(self) -> None:
        src = (
            "let package = Package(\n"
            "    dependencies: [\n"
            "        .package(\n"
            '            url: "https://github.com/acme/Foo.git",\n'
            '            from: "1.0.0"\n'
            "        ),\n"
            '        .package(url: "git@github.com:acme/Bar.git", from: "1.0.0"),\n'
            '        // .package(url: "https://github.com/acme/Commented", from: "1.0.0"),\n'
            "    ]\n"
            ")\n"
        )
        found = check.dependency_rules(change("Pkg/Package.swift", src), "")
        self.assertEqual([(f.rule, f.line) for f in found], [("D401", 4), ("D401", 7)])
        self.assertIn("acme/Foo：", found[0].message.replace("新增套件 ", ""))
        self.assertEqual(check.dependency_rules(change("Pkg/Package.swift", src), "見 acme/Foo、acme/Bar"), [])


class WorkflowRuleTests(unittest.TestCase):
    def test_rules(self) -> None:
        src = (
            "on:\n  pull_request_target:\n"
            "jobs:\n  a:\n    steps:\n"
            "      - uses: actions/checkout@v4\n"
            "      - uses: someone/thing@v1\n"
            "      - uses: someone/pinned@0123456789abcdef0123456789abcdef01234567 # v1\n"
        )
        found = check.workflow_rules(change(".github/workflows/x.yml", src, status="A"))
        self.assertEqual(rules(found), ["W701", "W702", "W703"])
        ok = "permissions:\n  contents: read\n" + src.replace("pull_request_target", "pull_request").replace(
            "      - uses: someone/thing@v1\n", "")
        self.assertEqual(check.workflow_rules(change(".github/workflows/x.yml", ok, status="A")), [])


class CrossFileRuleTests(unittest.TestCase):
    def test_synced_copies(self) -> None:
        group = common.SYNCED_COPIES[0]
        contents = {p: b"same" for g in common.SYNCED_COPIES for p in g}
        contents[group[2]] = b"different"
        found = check.synced_copy_rules({group[1]}, contents.get)
        self.assertEqual([(f.rule, f.path) for f in found], [("C501", group[2])])
        self.assertEqual(check.synced_copy_rules({"README.md"}, contents.get), [])

    def test_synced_copies_deleted_or_renamed(self) -> None:
        group = common.SYNCED_COPIES[0]
        contents = {p: b"same" for p in group}
        del contents[group[3]]  # 副本被刪掉（不是空檔）
        found = check.synced_copy_rules({group[3]}, contents.get)
        self.assertEqual([(f.rule, f.path) for f in found], [("C501", group[3])])
        self.assertIn("刪除或改名", found[0].message)
        contents = {p: b"same" for p in group[1:]}  # 正本不見了
        found = check.synced_copy_rules({group[0]}, contents.get)
        self.assertEqual([(f.rule, f.path) for f in found], [("C501", group[0])])
        contents = {p: b"" for p in group}  # 全部是空檔：一致，不算不見
        self.assertEqual(check.synced_copy_rules({group[0]}, contents.get), [])

    def test_changelog(self) -> None:
        app = next(a for a in common.APPS if a.name == "Sweep")
        code = {"Sweep/Sweep/Features/X.swift": change("Sweep/Sweep/Features/X.swift", "let x = 1\n")}
        self.assertEqual(rules(check.changelog_rules(code)), ["V601"])
        full = dict(code)
        full[app.changelog] = change(app.changelog, "entry\n")
        full[app.project] = change(app.project, '    MARKETING_VERSION: "1.5.0"\n')
        self.assertEqual(check.changelog_rules(full), [])
        tests_only = {"Sweep/Tests/SweepTests.swift": change("Sweep/Tests/SweepTests.swift", "x\n")}
        self.assertEqual(check.changelog_rules(tests_only), [])

    def test_quality_self_review(self) -> None:
        paths = ["scripts/quality/check.py", ".gitleaks.toml", ".github/workflows/quality.yml", "Recap/Recap/A.swift"]
        found = check.quality_self_rules(paths)
        self.assertEqual([f.path for f in found], sorted(paths[:3]))
        self.assertTrue(all(f.rule == "Q105" and f.level == "warning" for f in found))


class IgnoreTests(unittest.TestCase):
    def ignore(self, text: str, findings: list[Finding]) -> tuple[list[Finding], list[Finding]]:
        return check.apply_ignores(findings, {"a.swift": text}.get)

    def test_reason_required(self) -> None:
        text = 'let u = URL(string: "https://a.b")!  // quality-ignore: SW303 常數網址\nlet v = w!  // quality-ignore: SW303\n'
        kept, ignored = self.ignore(text, [Finding("a.swift", 1, "SW303", "x"), Finding("a.swift", 2, "SW303", "y")])
        self.assertEqual([(f.line, f.reason) for f in ignored], [(1, "常數網址")])
        self.assertEqual([f.line for f in kept], [2])
        self.assertIn("要寫原因", kept[0].message)

    def test_previous_line(self) -> None:
        text = "// quality-ignore: SW301, SW302 啟動時一定存在的資源\nlet x = try! f()\n"
        kept, ignored = self.ignore(text, [Finding("a.swift", 2, "SW301", "x")])
        self.assertEqual((len(kept), len(ignored)), (0, 1))

    def test_comment_terminators_are_not_reasons(self) -> None:
        cases = {
            "/* quality-ignore: SW301 */ let x = try! f()\n": False,
            "/* quality-ignore: SW301 */\n": False,
            "<!-- quality-ignore: SW301 -->\n": False,
            "// quality-ignore: SW301 -\n": False,
            "/* quality-ignore: SW301 預覽資料 */ let x = try! f()\n": True,
        }
        for text, expect_ignored in cases.items():
            kept, ignored = self.ignore(text, [Finding("a.swift", 1, "SW301", "x")])
            self.assertEqual(len(ignored), int(expect_ignored), text)
        _, ignored = self.ignore("/* quality-ignore: SW301 預覽資料 */ let x = try! f()\n", [Finding("a.swift", 1, "SW301", "x")])
        self.assertEqual(ignored[0].reason, "預覽資料")

    def test_non_ignorable_rules(self) -> None:
        for rule in ("Q101", "R201", "R203", "C501", "D401", "W701", "W702", "W703", "DOC902", "SEC991", "Q105"):
            text = f"x  # quality-ignore: {rule} 這是測試資料，沒問題\n"
            kept, ignored = self.ignore(text, [Finding("a.swift", 1, rule, "m")])
            self.assertEqual((len(kept), len(ignored)), (1, 0), rule)
            self.assertIn("不能用 quality-ignore", kept[0].message)
        # 工具失敗（行號 0）也不能略過
        kept, ignored = check.apply_ignores([Finding("(tools)", 0, "TOOL998", "m")], lambda p: None)
        self.assertEqual((len(kept), len(ignored)), (1, 0))

    def test_summary_lists_ignored_items_without_code(self) -> None:
        secretish = "TOPSECRETVALUE"
        text = f'let k = cfg["{secretish}"]!  // quality-ignore: SW303 設定檔一定有這個鍵\n'
        kept, ignored = self.ignore(text, [Finding("a.swift", 1, "SW303", "x")])
        with tempfile.NamedTemporaryFile("r", suffix=".md", delete=False) as fh:
            summary = fh.name
        try:
            with mock.patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": summary}), redirect_stdout(io.StringIO()) as out:
                status = check.report(kept, ignored, {"base": "0" * 40, "files": 1, "added_lines": 1}, github=True)
            body = Path(summary).read_text(encoding="utf-8")
        finally:
            os.unlink(summary)
        self.assertEqual(status, 0)
        self.assertIn("quality-ignore 略過的項目", body)
        self.assertIn("`a.swift:1` | SW303", body)
        self.assertIn("設定檔一定有這個鍵", body)
        self.assertNotIn(secretish, body)
        self.assertIn("設定檔一定有這個鍵", out.getvalue())

    def test_annotation_properties_are_escaped(self) -> None:
        f = Finding("AGENTS.md", 1, "DOC902", "太大，100%\n下一行")
        with redirect_stdout(io.StringIO()) as out, mock.patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": ""}):
            check.report([f], [], {"base": "a" * 40, "files": 1, "added_lines": 1}, github=True)
        line = next(s for s in out.getvalue().splitlines() if s.startswith("::"))
        title = line.split("title=", 1)[1].split("::", 1)[0]
        self.assertNotIn(",", title)
        self.assertNotIn(":", title)
        self.assertTrue(line.endswith("::太大，100%25%0A下一行"))


class DocTests(unittest.TestCase):
    def test_missing_paths(self) -> None:
        files = ["Recap/Recap/Views/Theme.swift", "docs/README.md"]
        text = "見 `Views/Theme.swift`、`Theme.swift`、`docs/README.md`\n刪掉的 `Recap/Recap/Old.swift`、資料 `x.json`、網址 `https://a`\n"
        self.assertEqual(common.doc_path_problems(text, files), [(2, "Recap/Recap/Old.swift")])
        self.assertEqual(common.doc_path_problems("`@docs/README.md` `@Nope.md`\n", files), [(1, "@Nope.md")])

    def test_agent_doc_size_limits(self) -> None:
        def size(path: str, n: int) -> list[tuple[str, str]]:
            c = check.Change(path, "M", {1}, "a" * n)
            return [(f.rule, f.level) for f in check.doc_rules(c, [])]

        for path in ("AGENTS.md", "CLAUDE.md", "GEMINI.md"):
            self.assertEqual(size(path, 21_999), [], path)
            self.assertEqual(size(path, 22_500), [("DOC902", "warning")], path)
            self.assertEqual(size(path, 24_001), [("DOC902", "error")], path)
        self.assertEqual(size("docs/apps/recap.md", 40_000), [])
        self.assertEqual(check.AGENT_DOC_LIMIT, 24_000)

    def test_real_agent_docs_fit(self) -> None:
        for name in check.AGENT_DOCS:
            self.assertLessEqual(len((REPO / name).read_bytes()), check.AGENT_DOC_TARGET, name)

    def test_removed_paths_in_unchanged_docs(self) -> None:
        files = ["docs/apps/ledger.md", "Ledger/Ledger/Views/A.swift"]
        docs = {"docs/apps/ledger.md": "備份在 `Services/BackupManager.swift`\n畫面 `Views/A.swift`\n"}
        found = check.removed_path_doc_rules({"Ledger/Ledger/Services/BackupManager.swift"}, files, docs.get)
        self.assertEqual([(f.rule, f.path, f.line) for f in found], [("DOC901", "docs/apps/ledger.md", 1)])
        self.assertEqual(check.removed_path_doc_rules(set(), files, docs.get), [])


class AuditTests(unittest.TestCase):
    def test_workflow_publish_guard_on_job_or_step(self) -> None:
        job_guard = textwrap.dedent("""\
            on: push
            jobs:
              publish:
                if: github.ref == 'refs/heads/main'
                runs-on: ubuntu-latest
                steps:
                  - run: |
                      gh release create latest x.ipa
            """)
        step_guard = textwrap.dedent("""\
            on: push
            jobs:
              build:
                runs-on: ubuntu-latest
                steps:
                  - run: echo build
                  - name: Publish
                    if: github.ref == 'refs/heads/main'
                    run: gh release create latest x.ipa
            """)
        unguarded = textwrap.dedent("""\
            on: push
            jobs:
              guarded:
                if: github.ref == 'refs/heads/main'
                runs-on: ubuntu-latest
                steps:
                  - run: echo ok
              build:
                runs-on: ubuntu-latest
                steps:
                  - run: gh release create latest x.ipa
            """)
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(audit, "ROOT", Path(tmp)):
            wf = Path(tmp) / ".github/workflows"
            wf.mkdir(parents=True)
            for name, text in (("job.yml", job_guard), ("step.yml", step_guard), ("bad.yml", unguarded)):
                (wf / name).write_text(text, encoding="utf-8")
            result = audit.workflows()
        self.assertFalse(result["job.yml"]["publishes_from_any_branch"])
        self.assertFalse(result["step.yml"]["publishes_from_any_branch"])
        self.assertTrue(result["bad.yml"]["publishes_from_any_branch"])

    def test_compare_reports_missing_copies(self) -> None:
        old = {"apps": {}, "unused": {}, "stale_doc_paths": []}
        new = {"apps": {}, "unused": {"private_unused": 0, "type_unused": 0}, "stale_doc_paths": [],
               "synced_copies": [{"canonical": "a.swift", "copies": 1, "differ": [], "missing": ["b.swift"]}]}
        self.assertIn("副本不見了：b.swift", quality.compare(old, new))


class TempRepo(unittest.TestCase):
    """在暫存 git repo 跑：ROOT 換成暫存資料夾，設定檔從真的 repo 複製過去。"""

    CONFIGS = (".swift-format", ".gitleaks.toml", ".github/actionlint.yaml", ".github/zizmor.yml", "ruff.toml")

    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.saved = (common.ROOT, check.ROOT, audit.ROOT)
        common.ROOT = check.ROOT = audit.ROOT = self.root
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "t@example.com")
        self.git("config", "user.name", "t")
        self.git("config", "commit.gpgsign", "false")
        for name in self.CONFIGS:
            self.write(name, (REPO / name).read_text(encoding="utf-8"))

    def tearDown(self) -> None:
        common.ROOT, check.ROOT, audit.ROOT = self.saved
        self.tmp.cleanup()

    def git(self, *args: str) -> str:
        return subprocess.run(["git", *args], cwd=self.root, check=True, capture_output=True, text=True).stdout

    def write(self, path: str, text: str) -> None:
        full = self.root / path
        full.parent.mkdir(parents=True, exist_ok=True)
        full.write_text(text, encoding="utf-8")

    def commit(self, message: str = "c") -> str:
        self.git("add", "-A")
        self.git("commit", "-qm", message)
        return self.git("rev-parse", "HEAD").strip()

    def branch(self) -> None:
        self.git("checkout", "-qb", "work")


class GitIntegrationTests(TempRepo):
    def setUp(self) -> None:
        super().setUp()
        self.write("Sweep/Sweep/Old.swift", "let a = try! f()\nlet b = 1\n")
        for group in common.SYNCED_COPIES:
            for path in group:
                self.write(path, "struct Same {}\n")
        self.write("template.txt", "KEY = placeholder\n")
        self.write("Ledger/Ledger/Services/BackupManager.swift", "struct BackupManager {}\n")
        self.write("docs/apps/ledger.md", "備份在 `Services/BackupManager.swift`\n")
        self.commit("base")
        self.branch()

    def check(self, **kwargs) -> list[tuple[str, str, int]]:
        kept, _, _ = check.run_check("main", use_tools=False, **kwargs)
        return [(f.rule, f.path, f.line) for f in kept]

    def test_only_new_lines_and_renames(self) -> None:
        self.git("mv", "Sweep/Sweep/Old.swift", "Sweep/Sweep/Renamed.swift")
        self.write("Sweep/Sweep/Renamed.swift", "let a = try! f()\nlet b = 1\nlet c = try! g()\n")
        self.commit("rename")
        self.write("Sweep/Sweep/New.swift", "let d = try! h()\n")  # 還沒 commit
        kept, _, meta = check.run_check("main", use_tools=False)
        force_try = [(f.path, f.line) for f in kept if f.rule == "SW301"]
        self.assertEqual(force_try, [("Sweep/Sweep/New.swift", 1), ("Sweep/Sweep/Renamed.swift", 3)])
        self.assertEqual(meta["files"], 2)

    def test_deleting_or_renaming_synced_copy(self) -> None:
        copy = common.SYNCED_COPIES[0][2]
        self.git("rm", "-q", copy)
        self.commit("rm copy")
        self.assertIn(("C501", copy, 1), self.check())
        self.git("checkout", "-q", "main")
        self.git("checkout", "-qB", "work2")
        self.git("mv", copy, copy.replace(".swift", "Old.swift"))
        self.commit("mv copy")
        self.assertIn(("C501", copy, 1), self.check())

    def test_deleted_but_not_staged_copy(self) -> None:
        copy = common.SYNCED_COPIES[1][1]
        (self.root / copy).unlink()
        self.assertIn(("C501", copy, 1), self.check())

    def test_rename_into_secret_file(self) -> None:
        (self.root / "Config").mkdir()
        self.git("mv", "template.txt", "Config/Secrets.xcconfig")
        self.commit("mv")
        self.assertIn(("R203", "Config/Secrets.xcconfig", 1), self.check())

    def test_deleted_file_breaks_unchanged_doc(self) -> None:
        self.git("rm", "-q", "Ledger/Ledger/Services/BackupManager.swift")
        self.commit("rm")
        self.assertIn(("DOC901", "docs/apps/ledger.md", 1), self.check())

    def test_quality_self_change(self) -> None:
        self.write(".gitleaks.toml", "# 改了\n")
        self.assertIn(("Q105", ".gitleaks.toml", 1), self.check())

    def test_bad_base_is_explicit_failure(self) -> None:
        for base in ("0" * 40, "1234567890abcdef1234567890abcdef12345678", "no-such-branch"):
            with self.assertRaises(SystemExit, msg=base):
                check.run_check(base, use_tools=False)

    def test_audit_survives_missing_synced_copy(self) -> None:
        copy = common.SYNCED_COPIES[0][1]
        (self.root / copy).unlink()
        result = audit.synced_copies()
        self.assertEqual(result[0]["missing"], [copy])
        self.assertEqual(result[1]["missing"], [])
        self.assertIn("不見了", audit.markdown({**_empty_audit(), "synced_copies": result}, "2026-12-18"))

    def test_fork_drift_ignores_untracked_files(self) -> None:
        self.write("Ledger/Ledger/A.swift", "a\n")
        self.write("LedgerMagnet/Ledger/A.swift", "a\n")
        self.commit("fork")
        self.write("Ledger/Ledger/Scratch.swift", "暫存\n")  # 沒有 git add
        drift = audit.fork_drift()
        self.assertNotIn("Scratch.swift", drift["only_ledger"])
        self.assertIn("Services/BackupManager.swift", drift["only_ledger"])


def _empty_audit() -> dict:
    return {
        "source_commit": "x", "apps": {}, "swift_format": {"status": "未執行"}, "duplicates": {"status": "未執行"},
        "ledger_fork": {"shared_swift_files": 0, "shared_lines": 0, "differ": [], "only_ledger": [], "only_magnet": []},
        "unused": {"private_unused": 0, "type_unused": 0, "private_examples": [], "type_examples": []},
        "coupling": {}, "workflows": {}, "stale_doc_paths": [],
        "tools": {"actionlint": "未執行", "zizmor": "未執行", "ruff": "未執行", "gitleaks": "未執行"},
    }


# ---------------------------------------------------------------- 外部工具：fail-closed（假工具）


FAKE_TOOL = """#!{python}
import pathlib, sys
args = sys.argv[1:]
out = {stdout!r}
if out:
    print(out)
report = {report!r}
if report is not None:
    for flag in ("--report-path", "--output"):
        if flag in args:
            target = pathlib.Path(args[args.index(flag) + 1])
            if flag == "--output":
                target.mkdir(parents=True, exist_ok=True)
                target = target / "jscpd-report.json"
            target.write_text(report)
sys.exit({code})
"""


class FailClosedTests(TempRepo):
    """工具異常結束、沒產生報告、報告讀不懂、沒裝：都要變成錯誤，不能默默通過。"""

    def setUp(self) -> None:
        super().setUp()
        self.write("Sweep/Sweep/A.swift", "let a = 1\n")
        self.write(".github/workflows/x.yml", "on: push\n")
        self.write("scripts/a.py", "a = 1\n")
        self.base = self.commit("base")
        self.branch()
        self.write("Sweep/Sweep/A.swift", "let a = 2\nlet b: Int! = nil\n")
        self.write(".github/workflows/x.yml", "on: [push]\n")
        self.write("scripts/a.py", "a = 2\n")
        self.commit("work")
        self.changes, _ = check.collect_changes(self.base)
        self.bin = self.root / ".fake-bin"
        self.bin.mkdir()

    def fake(self, name: str, code: int, stdout: str = "", report: str | None = None) -> str:
        path = self.bin / name
        path.write_text(FAKE_TOOL.format(python=sys.executable, stdout=stdout, report=report, code=code))
        path.chmod(path.stat().st_mode | stat.S_IXUSR)
        return str(path)

    def run_tool(self, name: str, tool: str | None, required: bool = False) -> list[Finding]:
        with mock.patch.object(check, "which", lambda n: tool if n == name else None):
            return {
                "swift-format": lambda: check.swift_format_findings(self.changes, required),
                "actionlint": lambda: check.actionlint_findings(self.base, self.changes, required),
                "zizmor": lambda: check.zizmor_findings(self.changes, required),
                "ruff": lambda: check.ruff_findings(self.base, self.changes, required),
                "gitleaks": lambda: check.gitleaks_findings(self.base, self.changes, required),
                "jscpd": lambda: check.duplicate_findings(self.changes, required),
            }[name]()

    def assert_failed(self, findings: list[Finding], msg: str) -> None:
        self.assertEqual([(f.rule, f.level) for f in findings], [("TOOL998", "error")], msg)

    def test_crash_exit_codes(self) -> None:
        for name, code in (("swift-format", 2), ("actionlint", 3), ("actionlint", 2), ("zizmor", 1), ("zizmor", 3),
                           ("ruff", 2), ("gitleaks", 2), ("gitleaks", 126), ("jscpd", 1)):
            self.assert_failed(self.run_tool(name, self.fake(name, code, stdout="boom")), f"{name} 結束碼 {code}")

    def test_missing_or_bad_reports(self) -> None:
        cases = [
            ("gitleaks", 0, None),  # 沒有報告
            ("gitleaks", 1, None),  # 設定檔錯：結束碼 1、沒有報告
            ("gitleaks", 1, "[]"),  # 說有發現但報告是空的
            ("gitleaks", 0, "not json"),
            ("gitleaks", 0, '{"File": "x"}'),
            ("gitleaks", 1, '[{"File": "a"}]'),  # 缺欄位
            ("jscpd", 0, None),
            ("jscpd", 0, "{}"),
            ("jscpd", 0, "garbage"),
        ]
        for name, code, report in cases:
            self.assert_failed(self.run_tool(name, self.fake(name, code, report=report)), f"{name} {code} {report}")

    def test_unparseable_output(self) -> None:
        self.assert_failed(self.run_tool("zizmor", self.fake("zizmor", 0, stdout="not json")), "zizmor 非 JSON")
        self.assert_failed(self.run_tool("zizmor", self.fake("zizmor", 14, stdout='{"a": 1}')), "zizmor 非陣列")
        self.assert_failed(self.run_tool("zizmor", self.fake("zizmor", 14, stdout='[{"locations": [{"symbolic": {"kind": "Primary"}}]}]')), "zizmor 缺欄位")
        self.assert_failed(self.run_tool("actionlint", self.fake("actionlint", 1, stdout="???")), "actionlint 1 沒內容")
        self.assert_failed(self.run_tool("ruff", self.fake("ruff", 1)), "ruff 1 沒內容")
        bad_config = "<unknown>: error: Unable to read configuration"
        self.assert_failed(self.run_tool("swift-format", self.fake("swift-format", 1, stdout=bad_config)), "swift-format 設定")

    def test_swift_format_parse_error_is_per_file_failure(self) -> None:
        out = f"{self.root}/Sweep/Sweep/A.swift:2:9: error: expected type"
        found = self.run_tool("swift-format", self.fake("swift-format", 1, stdout=out))
        self.assertEqual([(f.rule, f.path, f.line) for f in found], [("TOOL998", "Sweep/Sweep/A.swift", 2)])

    def test_tool_cannot_execute(self) -> None:
        path = self.bin / "ruff"
        path.write_text("not a program")  # 沒有執行權限
        self.assert_failed(self.run_tool("ruff", str(path)), "不能執行")

    def test_missing_tool(self) -> None:
        for name in ("swift-format", "actionlint", "zizmor", "ruff", "gitleaks", "jscpd"):
            self.assertEqual([(f.rule, f.level) for f in self.run_tool(name, None)], [("TOOL999", "notice")], name)
            self.assertEqual([(f.rule, f.level) for f in self.run_tool(name, None, required=True)],
                             [("TOOL999", "error")], name)

    def test_run_check_fails_when_a_tool_crashes(self) -> None:
        tools = {name: self.fake(name, 0, stdout="[]" if name == "zizmor" else "",
                                 report="[]" if name == "gitleaks" else '{"duplicates": []}' if name == "jscpd" else None)
                 for name in ("swift-format", "actionlint", "zizmor", "ruff", "gitleaks", "jscpd")}
        tools["actionlint"] = self.fake("actionlint", 3, stdout="could not parse config file")
        with mock.patch.object(check, "which", tools.get):
            kept, ignored, meta = check.run_check(self.base, use_tools=True, require_tools=True)
            with redirect_stdout(io.StringIO()):
                status = check.report(kept, ignored, meta, github=False)
        self.assertEqual(status, 1)
        self.assertEqual([f.rule for f in kept if f.level == "error"], ["TOOL998"])

    def test_tools_command_require(self) -> None:
        with mock.patch.object(quality, "which", lambda n: None), redirect_stdout(io.StringIO()):
            self.assertEqual(quality.cmd_tools(mock.Mock(require=True)), 1)
            self.assertEqual(quality.cmd_tools(mock.Mock(require=False)), 0)


# ---------------------------------------------------------------- 外部工具：真的工具（有裝才跑，CI 都有裝）


def has(tool: str) -> bool:
    return common.which(tool) is not None


class RealToolTests(TempRepo):
    """用真的工具確認結束碼、輸出格式跟程式假設的一樣。"""

    def start(self, files: dict[str, str]) -> None:
        for path, text in files.items():
            self.write(path, text)
        self.base = self.commit("base")
        self.branch()

    def finish(self, files: dict[str, str], removed: tuple[str, ...] = ()) -> dict[str, Change]:
        for path, text in files.items():
            self.write(path, text)
        for path in removed:
            self.git("rm", "-q", path)
        self.commit("work")
        return check.collect_changes(self.base)[0]

    @unittest.skipUnless(has("ruff"), "沒有 ruff")
    def test_ruff_new_errors_on_unchanged_lines(self) -> None:
        self.start({"tool/a.py": "import os\n\n\ndef f():\n    return os.sep\n",
                    "tool/old.py": "def g():\n    return undefined_name\n\n\nx = 1\n"})
        changes = self.finish({"tool/a.py": "\n\n\ndef f():\n    return os.sep\n",  # 刪掉 import，沒改的第 5 行壞掉
                               "tool/old.py": "def g():\n    return undefined_name\n\n\nx = 2\n"})  # 舊錯不算
        found = check.ruff_findings(self.base, changes, required=True)
        self.assertEqual([(f.rule, f.path, f.line) for f in found], [("PY801", "tool/a.py", 5)])
        self.assertIn("F821", found[0].message)

    @unittest.skipUnless(has("ruff"), "沒有 ruff")
    def test_ruff_broken_config(self) -> None:
        self.start({"tool/a.py": "x = 1\n"})
        changes = self.finish({"tool/a.py": "x = 2\n", "ruff.toml": "[lint\n"})
        self.assertEqual(rules(check.ruff_findings(self.base, changes)), ["TOOL998"])

    @unittest.skipUnless(has("actionlint"), "沒有 actionlint")
    def test_actionlint_new_errors_on_unchanged_lines(self) -> None:
        wf = textwrap.dedent("""\
            on: push
            permissions:
              contents: read
            jobs:
              build:
                runs-on: ubuntu-latest
                steps:
                  - run: echo build
              test:
                needs: build
                runs-on: ubuntu-latest
                steps:
                  - run: echo test
            """)
        old = wf.replace("echo test", "echo ${{ github.nope_old }}")
        self.start({".github/workflows/a.yml": wf, ".github/workflows/old.yml": old})
        renamed = wf.replace("  build:\n", "  compile:\n")  # 改掉 job id，沒改的 needs: build 壞掉
        changes = self.finish({".github/workflows/a.yml": renamed,
                               ".github/workflows/old.yml": old.replace("echo build", "echo build2")})
        found = check.actionlint_findings(self.base, changes, required=True)
        self.assertEqual([(f.rule, f.path) for f in found], [("W704", ".github/workflows/a.yml")])
        self.assertIn("build", found[0].message)

    @unittest.skipUnless(has("actionlint"), "沒有 actionlint")
    def test_actionlint_broken_config(self) -> None:
        self.start({".github/workflows/a.yml": "on: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo\n"})
        changes = self.finish({".github/workflows/a.yml": "on: [push]\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo\n",
                               ".github/actionlint.yaml": "self-hosted-runner: [\n"})
        self.assertEqual(rules(check.actionlint_findings(self.base, changes)), ["TOOL998"])

    @unittest.skipUnless(has("zizmor"), "沒有 zizmor")
    def test_zizmor_findings_and_broken_config(self) -> None:
        self.start({"README.md": "x\n"})
        danger = ("on: pull_request_target\npermissions: {}\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n"
                  '      - run: echo "${{ github.event.pull_request.title }}"\n')
        changes = self.finish({".github/workflows/d.yml": danger})
        found = check.zizmor_findings(changes, required=True)
        self.assertIn(("W705", "error"), [(f.rule, f.level) for f in found])
        self.write(".github/zizmor.yml", "rules: [\n")
        self.assertEqual(rules(check.zizmor_findings(changes)), ["TOOL998"])

    @unittest.skipUnless(has("gitleaks"), "沒有 gitleaks")
    def test_gitleaks_findings_and_broken_config(self) -> None:
        self.start({"README.md": "x\n"})
        token = "ghp_" + "".join(random.Random(7).choices(string.ascii_letters + string.digits, k=36))
        changes = self.finish({"Config/token.txt": f"token = {token}\n"})
        found = check.gitleaks_findings(self.base, changes, required=True)
        self.assertEqual([(f.rule, f.path, f.line) for f in found], [("SEC991", "Config/token.txt", 1)])
        self.assertNotIn(token, found[0].message)
        self.write(".gitleaks.toml", "[extend\n")
        self.assertEqual(rules(check.gitleaks_findings(self.base, changes)), ["TOOL998"])

    @unittest.skipUnless(has("gitleaks"), "沒有 gitleaks")
    def test_gitleaks_clean(self) -> None:
        self.start({"README.md": "x\n"})
        changes = self.finish({"README.md": "y\n"})
        self.assertEqual(check.gitleaks_findings(self.base, changes, required=True), [])

    @unittest.skipUnless(has("jscpd"), "沒有 jscpd")
    def test_jscpd_duplicate(self) -> None:
        body = "\n".join(f"    let value{i} = compute(input: {i}, scale: {i * 2}, offset: {i + 3})" for i in range(30))
        self.start({"Sweep/Sweep/A.swift": f"func a() {{\n{body}\n}}\n"})
        changes = self.finish({"Sweep/Sweep/B.swift": f"func b() {{\n{body}\n}}\n"})
        found = check.duplicate_findings(changes, required=True)
        self.assertEqual([(f.rule, f.path) for f in found], [("DUP951", "Sweep/Sweep/B.swift")])

    @unittest.skipUnless(has("swift-format"), "沒有 swift-format")
    def test_swift_format_rules_parse_errors_and_config(self) -> None:
        self.start({"Sweep/Sweep/A.swift": "let a = 1\n"})
        changes = self.finish({"Sweep/Sweep/A.swift": "let a = 1\nlet b = c!\nvar d: Int! = nil\n",
                               "Sweep/Sweep/Broken.swift": "let x = (\n"})
        found = check.swift_format_findings(changes, required=True)
        self.assertEqual([(f.rule, f.path, f.line) for f in found],
                         [("SW303", "Sweep/Sweep/A.swift", 2), ("SW304", "Sweep/Sweep/A.swift", 3),
                          ("TOOL998", "Sweep/Sweep/Broken.swift", 1)])
        del changes["Sweep/Sweep/Broken.swift"]
        self.assertEqual(rules(check.swift_format_findings(changes)), ["SW303", "SW304"])
        self.write(".swift-format", "{bad json")
        self.assertEqual(rules(check.swift_format_findings(changes)), ["TOOL998"])


@unittest.skipUnless(shutil.which("git"), "沒有 git")
class WorkflowCommandTests(unittest.TestCase):
    """quality.yml 的比較基準：push 前的 commit 拿不到時要明確失敗，不能變成空比較。"""

    def test_quality_workflow_never_silently_falls_back(self) -> None:
        text = (REPO / ".github/workflows/quality.yml").read_text(encoding="utf-8")
        for needle in ("check --github --require-tools --base \"$BASE\"", "tools --require",
                       "scripts/quality/install_tools.sh"):
            self.assertTrue(needle in text, needle)
        for banned in ('ARGS+=(--base "$BASE")', "npm install --global", "pip install"):
            self.assertFalse(banned in text, banned)  # 舊寫法：找不到 base 就默默跟 main 比；裝工具不驗證

    def test_install_script_verifies_sources(self) -> None:
        text = (REPO / "scripts/quality/install_tools.sh").read_text(encoding="utf-8")
        for needle in ("--require-hashes", "--only-binary :all:", "npm ci", "--ignore-scripts",
                       'GOSUMDB="sum.golang.org"', "sha256sum --check"):
            self.assertTrue(needle in text, needle)
        reqs = (REPO / "scripts/quality/requirements-tools.txt").read_text(encoding="utf-8")
        for name in ("ruff==", "zizmor=="):
            self.assertTrue(name in reqs, name)
        self.assertGreater(reqs.count("--hash=sha256:"), 2)
        lock = json.loads((REPO / "scripts/quality/jscpd/package-lock.json").read_text(encoding="utf-8"))
        for name, entry in lock["packages"].items():
            if not name:
                continue
            self.assertTrue(entry.get("integrity", "").startswith("sha512-"), name)
            self.assertTrue(entry.get("resolved", "").startswith("https://registry.npmjs.org/"), name)


if __name__ == "__main__":
    unittest.main()
