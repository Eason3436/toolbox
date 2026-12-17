"""品質工具的單元測試：python3 -m unittest discover -s scripts/quality/tests"""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import check  # noqa: E402
import common  # noqa: E402
from check import Change, Finding  # noqa: E402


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


class SwiftRuleTests(unittest.TestCase):
    def test_force_try_in_app_but_not_tests_or_strings(self) -> None:
        self.assertEqual(rules(check.swift_rules(change("Recap/Recap/A.swift", "let x = try! f()\n"))), ["SW301"])
        self.assertEqual(check.swift_rules(change("Recap/Tests/ATests.swift", "let x = try! f()\n")), [])
        self.assertEqual(check.swift_rules(change("Recap/Recap/A.swift", 'let s = "try! f()"\n')), [])

    def test_swiftdata_default_store(self) -> None:
        bad = [
            "let c = ModelConfiguration(schema: schema)\n",
            'let c = ModelConfiguration("Ledger", schema: schema)\n',
            "x.modelContainer(for: Item.self)\n",
            "let c = ModelConfiguration(\n    schema: schema\n)\n",
        ]
        for src in bad:
            self.assertEqual(rules(check.swift_rules(change("Sweep/Sweep/A.swift", src, added={1}))), ["SW305"], src)
        good = [
            "let c = ModelConfiguration(schema: schema, url: url)\n",
            "let c = ModelConfiguration(\n    schema: schema,\n    url: url\n)\n",
            "let c = ModelConfiguration(isStoredInMemoryOnly: true)\n",
            "x.modelContainer(container)\n",
        ]
        for src in good:
            self.assertEqual(check.swift_rules(change("Sweep/Sweep/A.swift", src, added={1})), [], src)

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

    def test_package_swift(self) -> None:
        src = 'dependencies: [.package(url: "https://github.com/apple/swift-numerics", from: "1.0.0")]\n'
        self.assertEqual(rules(check.dependency_rules(change("Pkg/Package.swift", src), "")), ["D401"])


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
        found = check.synced_copy_rules({group[1]}, contents.__getitem__)
        self.assertEqual([(f.rule, f.path) for f in found], [("C501", group[2])])
        self.assertEqual(check.synced_copy_rules({"README.md"}, contents.__getitem__), [])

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


class IgnoreTests(unittest.TestCase):
    def test_reason_required(self) -> None:
        text = 'let u = URL(string: "https://a.b")!  // quality-ignore: SW303 常數網址\nlet v = w!  // quality-ignore: SW303\n'
        findings = [Finding("a.swift", 1, "SW303", "x"), Finding("a.swift", 2, "SW303", "y")]
        kept, ignored = check.apply_ignores(findings, {"a.swift": text})
        self.assertEqual([f.line for f in ignored], [1])
        self.assertEqual([f.line for f in kept], [2])
        self.assertIn("要寫原因", kept[0].message)

    def test_previous_line(self) -> None:
        text = "// quality-ignore: SW301, SW302 啟動時一定存在的資源\nlet x = try! f()\n"
        kept, ignored = check.apply_ignores([Finding("a.swift", 2, "SW301", "x")], {"a.swift": text})
        self.assertEqual((len(kept), len(ignored)), (0, 1))


class DocPathTests(unittest.TestCase):
    def test_missing_paths(self) -> None:
        files = ["Recap/Recap/Views/Theme.swift", "docs/README.md"]
        text = "見 `Views/Theme.swift`、`Theme.swift`、`docs/README.md`\n刪掉的 `Recap/Recap/Old.swift`、資料 `x.json`、網址 `https://a`\n"
        self.assertEqual(common.doc_path_problems(text, files), [(2, "Recap/Recap/Old.swift")])
        self.assertEqual(common.doc_path_problems("`@docs/README.md` `@Nope.md`\n", files), [(1, "@Nope.md")])

    def test_agents_md_size_limit(self) -> None:
        small = check.Change("AGENTS.md", "M", {1}, "# AGENTS.md\n")
        big = check.Change("AGENTS.md", "M", {1}, "中" * 11000)  # 33000 bytes
        other = check.Change("docs/apps/recap.md", "M", {1}, "中" * 11000)
        self.assertEqual(rules(check.doc_rules(small, [])), [])
        self.assertEqual(rules(check.doc_rules(big, [])), ["DOC902"])
        self.assertEqual(rules(check.doc_rules(other, [])), [])


class GitIntegrationTests(unittest.TestCase):
    """在暫存 git repo 跑 collect_changes／run_check：只有新增的行會被抓。"""

    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.saved = (common.ROOT, check.ROOT)
        common.ROOT = check.ROOT = self.root

        def run(*args: str) -> None:
            subprocess.run(args, cwd=self.root, check=True, capture_output=True)

        self.run = run
        run("git", "init", "-q", "-b", "main")
        run("git", "config", "user.email", "t@example.com")
        run("git", "config", "user.name", "t")
        (self.root / "Sweep/Sweep").mkdir(parents=True)
        (self.root / "Sweep/Sweep/Old.swift").write_text("let a = try! f()\nlet b = 1\n")
        run("git", "add", "-A")
        run("git", "commit", "-qm", "base")

    def tearDown(self) -> None:
        common.ROOT, check.ROOT = self.saved
        self.tmp.cleanup()

    def test_only_new_lines_and_renames(self) -> None:
        self.run("git", "checkout", "-qb", "work")
        self.run("git", "mv", "Sweep/Sweep/Old.swift", "Sweep/Sweep/Renamed.swift")
        (self.root / "Sweep/Sweep/Renamed.swift").write_text("let a = try! f()\nlet b = 1\nlet c = try! g()\n")
        self.run("git", "commit", "-qam", "rename")
        (self.root / "Sweep/Sweep/New.swift").write_text("let d = try! h()\n")  # 還沒 commit
        kept, _, meta = check.run_check("main", use_tools=False)
        force_try = [(f.path, f.line) for f in kept if f.rule == "SW301"]
        self.assertEqual(force_try, [("Sweep/Sweep/New.swift", 1), ("Sweep/Sweep/Renamed.swift", 3)])
        self.assertEqual(meta["files"], 2)


if __name__ == "__main__":
    unittest.main()
