"""框架本身的單元測試（Linux 可跑）：python3 -m unittest discover -s .github/ios-test/scripts/tests"""
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import plan  # noqa: E402
import xctest  # noqa: E402
from common import app_config, device_config, glob_to_regex  # noqa: E402

AIHUB = app_config("aihub")


class GlobTests(unittest.TestCase):
    def test_double_star(self):
        self.assertTrue(glob_to_regex("AIHub/**").match("AIHub/AIHub/App/X.swift"))
        self.assertTrue(glob_to_regex("AIHub/**/*.md").match("AIHub/README.md"))
        self.assertTrue(glob_to_regex("AIHub/**/*.md").match("AIHub/a/b/c.md"))
        self.assertFalse(glob_to_regex("AIHub/*.md").match("AIHub/a/c.md"))


class PlanTests(unittest.TestCase):
    def p(self, files, diffs=None, msg="", **kw):
        diffs = diffs or {}
        return plan.plan_for_app(AIHUB, files, diff_of=lambda f: diffs.get(f, ""), source_of=lambda f: None,
                                 messages=msg, **kw)

    def test_docs_only_is_smoke(self):
        r = self.p(["AIHub/README.md"])
        self.assertEqual(r["level"], "smoke")
        self.assertEqual(r["ui_tests"], AIHUB["smoke_tests"])
        self.assertFalse(r["visual"])

    def test_feature_ui_change_runs_feature_tests_and_visual(self):
        r = self.p(["AIHub/AIHub/Features/Tasks/TaskCenterView.swift"])
        self.assertEqual(r["level"], "ui")
        self.assertIn("AIHubUITests/AIHubUITests/testRequeueWaitingTask", r["ui_tests"])
        self.assertNotIn("AIHubUITests/AIHubUITests/testAgentManagement", r["ui_tests"])
        dark = [v for v in r["variants"] if v["name"] == "dark"][0]
        self.assertIn("AIHubUITests/AIHubUITests/testSharedTaskDetail", dark["tests"])
        self.assertEqual(r["gesture_tests"], [])

    def test_animation_change_adds_gestures(self):
        diff = "@@ -1 +1 @@\n-x\n+        withAnimation(.spring) { open = true }\n"
        r = self.p(["AIHub/AIHub/Features/MemoryGraph/MemoryGraphView.swift"],
                   {"AIHub/AIHub/Features/MemoryGraph/MemoryGraphView.swift": diff})
        self.assertEqual(r["level"], "animation")
        self.assertIn("AIHubUITests/AIHubGestureUITests/testGraphPinchDragAndInterrupt", r["gesture_tests"])
        self.assertTrue(r["record_gestures"])

    def test_unknown_file_expands(self):
        r = self.p(["AIHub/AIHub/SomethingNew/Thing.swift"])
        self.assertEqual(r["ui_tests"], AIHUB["ui_tests"])
        self.assertTrue(any("無法判斷" in x for x in r["reasons"]))

    def test_shared_component_is_full(self):
        r = self.p(["AIHub/AIHub/DesignSystem/HubTheme.swift"])
        self.assertEqual(r["level"], "full")
        self.assertEqual(r["gesture_tests"], AIHUB["gesture_tests"])

    def test_bugfix_message_is_at_least_targeted(self):
        r = self.p(["AIHub/AIHub/Core/State/MemoryStore.swift"], msg="修正記憶衝突時沒有重讀")
        self.assertGreaterEqual(plan.level_index(r["level"]), plan.level_index("targeted"))
        self.assertTrue(any("Bug" in x for x in r["reasons"]))

    def test_major_version_is_full_and_main_version_is_release(self):
        r = self.p(["AIHub/project.yml"], version_old="0.4.0", version_new="0.5.0")
        self.assertEqual(r["level"], "full")
        r = self.p(["AIHub/project.yml"], version_old="0.4.0", version_new="0.4.1", ref="refs/heads/main")
        self.assertEqual(r["level"], "release")
        self.assertTrue(any(v["name"] == "xl" for v in r["variants"]))

    def test_framework_change(self):
        r = self.p([".github/ios-test/scripts/visual.py"], framework_changed=True)
        self.assertEqual(r["level"], "animation")
        self.assertTrue(r["gesture_tests"])

    def test_requested_level_and_explicit_tests(self):
        r = self.p([], requested_level="full")
        self.assertEqual(r["level"], "full")
        r = self.p([], explicit_tests=["AIHubUITests/AIHubUITests/testFiveTabs",
                                       "AIHubUITests/AIHubGestureUITests/testSheetDetentsAndDismiss"])
        self.assertEqual(r["ui_tests"], ["AIHubUITests/AIHubUITests/testFiveTabs"])
        self.assertEqual(r["gesture_tests"], ["AIHubUITests/AIHubGestureUITests/testSheetDetentsAndDismiss"])

    def test_changed_test_methods(self):
        src = "\n".join([
            "final class FooUITests: XCTestCase {",      # 1
            "    @MainActor",                            # 2
            "    private func helper() {",               # 3
            "        x()",                               # 4
            "    }",                                     # 5
            "    @MainActor",                            # 6
            "    func testA() {",                        # 7
            "        a()",                               # 8
            "    }",                                     # 9
            "}"])
        touched, helper = plan.changed_test_methods("@@ -8 +8 @@\n-b\n+a\n", src)
        self.assertEqual(touched, {"FooUITests/testA"})
        self.assertFalse(helper)
        touched, helper = plan.changed_test_methods("@@ -4 +4 @@\n-y\n+x\n", src)
        self.assertTrue(helper)

    def test_version_change(self):
        self.assertEqual(plan.version_change("1.2.3", "1.3.0"), "major")
        self.assertEqual(plan.version_change("1.2.3", "1.2.4"), "patch")
        self.assertIsNone(plan.version_change("1.2.3", "1.2.3"))
        self.assertEqual(plan.marketing_version('    MARKETING_VERSION: "0.4.0"'), "0.4.0")


SAMPLE_LOG = """[    1.00] Test Suite 'AIHubUITests' started at 2026-12-14 10:38:40.000.
[    1.10] Test Case '-[AIHubUITests.AIHubUITests testFiveTabs]' started.
[   60.00] Test Case '-[AIHubUITests.AIHubUITests testFiveTabs]' passed (58.900 seconds).
[   60.10] Test Case '-[AIHubUITests.AIHubUITests testAgentManagement]' started.
[   90.00] /Users/runner/work/toolbox/toolbox/AIHub/AIHubUITests/AIHubUITests.swift:260: error: -[AIHubUITests.AIHubUITests testAgentManagement] : XCTAssertTrue failed - 找不到：renewStepper
[   91.00] Test Case '-[AIHubUITests.AIHubUITests testAgentManagement]' failed (30.900 seconds).
[   91.10] Test Case '-[AIHubUITests.AIHubUITests testAgentManagement]' started.
[  120.00] Test Case '-[AIHubUITests.AIHubUITests testAgentManagement]' passed (28.900 seconds).
[  120.10] Test Case '-[AIHubUITests.AIHubUITests testHandoff]' started.
[  121.00] TOOLBOX-MARK: 往下滑關掉
[  150.00] /Users/runner/work/toolbox/toolbox/AIHub/AIHubUITests/AIHubUITests.swift:401: error: -[AIHubUITests.AIHubUITests testHandoff] : XCTAssertTrue failed - 捲到底也沒有出現
[  151.00] Test Case '-[AIHubUITests.AIHubUITests testHandoff]' failed (30.000 seconds).
[  151.10] Test Case '-[AIHubUITests.AIHubUITests testHandoff]' started.
[  180.00] /Users/runner/work/toolbox/toolbox/AIHub/AIHubUITests/AIHubUITests.swift:401: error: -[AIHubUITests.AIHubUITests testHandoff] : XCTAssertTrue failed - 捲到底也沒有出現
[  181.00] Test Case '-[AIHubUITests.AIHubUITests testHandoff]' failed (29.000 seconds).
[  181.10] Test Case '-[AIHubUITests.AIHubUITests testSkip]' started.
[  181.20] Test Case '-[AIHubUITests.AIHubUITests testSkip]' skipped (0.010 seconds).
[  182.00] 	 Executed 6 tests, with 3 failures (0 unexpected) in 180.0 (180.1) seconds
"""


class LogTests(unittest.TestCase):
    def test_parse_and_classify(self):
        r = xctest.parse_log(SAMPLE_LOG)
        t = r["tests"]
        self.assertEqual(t["AIHubUITests/AIHubUITests/testFiveTabs"]["status"], "passed")
        flaky = t["AIHubUITests/AIHubUITests/testAgentManagement"]
        self.assertEqual(flaky["status"], "flaky")
        self.assertEqual(flaky["retries"], 1)
        bad = t["AIHubUITests/AIHubUITests/testHandoff"]
        self.assertEqual(bad["status"], "failed")
        self.assertEqual(bad["category"], "code")
        self.assertEqual(bad["attempts"][0]["failures"][0]["file"], "AIHub/AIHubUITests/AIHubUITests.swift")
        self.assertEqual(bad["attempts"][0]["failures"][0]["line"], 401)
        self.assertEqual(t["AIHubUITests/AIHubUITests/testSkip"]["status"], "skipped")
        self.assertEqual(xctest.totals(t), {"total": 4, "passed": 1, "failed": 1, "skipped": 1, "flaky": 1})
        self.assertEqual(r["marks"][0]["label"], "往下滑關掉")
        self.assertEqual(r["executed"], {"tests": 6, "failures": 3})
        self.assertAlmostEqual(bad["attempts"][0]["start_t"], 120.1)

    def test_environment_errors(self):
        log = ("[ 1.0] xcodebuild: error: Failed to install or launch the test runner. (Underlying Error: "
               "Simulator device failed to launch com.eason3436.aihub.uitests.xctrunner.)\n")
        r = xctest.parse_log(log)
        self.assertTrue(r["environment_errors"])
        self.assertEqual(r["tests"], {})

    def test_unfinished_test_is_failed(self):
        log = "[ 1.0] Test Case '-[A.B testC]' started.\n[ 2.0] Lost connection to the test manager service\n"
        r = xctest.parse_log(log)
        self.assertEqual(r["tests"]["A/B/testC"]["status"], "failed")


class VisualTests(unittest.TestCase):
    def setUp(self):
        import numpy as np
        from PIL import Image, ImageDraw
        self.np, self.Image, self.Draw = np, Image, ImageDraw
        self.dev = device_config()
        self.tmp = Path(tempfile.mkdtemp())

    def screen(self, root, name, boxes, tree=None, color=(255, 255, 255)):
        img = self.Image.new("RGB", (1320, 2868), color)
        d = self.Draw.Draw(img)
        d.rectangle([0, 0, 1320, 180], fill=(10, 10, 10))   # 狀態列（會被遮掉）
        for b, c in boxes:
            d.rectangle(b, fill=c)
        p = root / "light" / f"{name}.png"
        p.parent.mkdir(parents=True, exist_ok=True)
        img.save(p)
        if tree:
            (root / "light" / f"{name}.tree.json").write_text(json.dumps(tree))
        return p

    def tree(self, button_frame, extra=()):
        return {"t": "application", "frame": [0, 0, 440, 956], "c": [
            {"t": "window", "frame": [0, 0, 440, 956], "c": [
                {"t": "button", "id": "save", "label": "儲存", "frame": button_frame},
                {"t": "staticText", "label": "標題", "frame": [20, 100, 200, 30]}, *extra]}]}

    def test_unchanged_and_changed(self):
        import visual
        before, after, out = self.tmp / "b", self.tmp / "a", self.tmp / "v"
        self.screen(before, "same", [((100, 600, 400, 700), (0, 120, 255))], self.tree([33, 200, 100, 33]))
        self.screen(after, "same", [((100, 600, 400, 700), (0, 120, 255))], self.tree([33, 200, 100, 33]))
        self.screen(before, "moved", [((100, 600, 400, 700), (0, 120, 255))], self.tree([33, 200, 100, 33]))
        self.screen(after, "moved", [((100, 900, 400, 1000), (0, 120, 255))], self.tree([33, 300, 100, 33]))
        # 狀態列不同不算變化
        self.screen(before, "clock", [], color=(250, 250, 250))
        img = self.screen(after, "clock", [], color=(250, 250, 250))
        im = self.Image.open(img)
        self.Draw.Draw(im).rectangle([50, 50, 300, 120], fill=(200, 0, 0))
        im.save(img)
        res = visual.compare_dirs(before, after, out, self.dev, AIHUB)
        by = {s["name"]: s for s in res["screens"]}
        self.assertEqual(by["light/same"]["status"], "unchanged")
        self.assertEqual(by["light/clock"]["status"], "unchanged")
        moved = by["light/moved"]
        self.assertEqual(moved["status"], "changed")
        self.assertTrue(Path(moved["composite"]).exists())
        self.assertEqual(moved["elements"]["moved"][0]["dy"], 100)
        self.assertTrue(res["galleries"])

    def test_missing_and_new(self):
        import visual
        before, after, out = self.tmp / "b2", self.tmp / "a2", self.tmp / "v2"
        self.screen(before, "gone", [])
        self.screen(after, "fresh", [])
        res = visual.compare_dirs(before, after, out, self.dev, AIHUB)
        self.assertEqual(res["counts"], {"new": 1, "missing": 1})

    def test_layout_checks(self):
        import visual
        elems = visual.flatten({"t": "application", "frame": [0, 0, 440, 956], "c": [
            {"t": "staticText", "label": "很長很長的標題文字", "frame": [20, 300, 600, 20]},          # 超出右邊
            {"t": "button", "id": "a", "label": "A", "frame": [20, 400, 100, 40]},
            {"t": "button", "id": "b", "label": "B", "frame": [60, 410, 100, 40]},                  # 重疊
            {"t": "button", "id": "island", "label": "X", "frame": [180, 15, 60, 30]},              # 動態島
            {"t": "button", "id": "bottom", "label": "Y", "frame": [20, 925, 100, 30]},             # Home 指示條
            {"t": "textField", "id": "field", "focus": True, "frame": [20, 700, 400, 40]},
            {"t": "keyboard", "frame": [0, 620, 440, 336]},
            {"t": "tabBar", "frame": [20, 880, 400, 70], "c": [
                {"t": "button", "label": "總覽", "frame": [30, 890, 80, 50]}]},
        ]})
        ocr = [{"text": "很長很長的標…", "box": [20, 300, 200, 20], "confidence": 0.9}]
        found = visual.layout_checks(elems, ocr, self.dev, (440, 956))
        kinds = {f["kind"] for f in found}
        self.assertEqual(kinds, {"overflow", "overlap", "dynamic_island", "home_indicator", "keyboard", "truncation"})
        self.assertFalse(any("總覽" in f["message"] for f in found), "分頁列按鍵不算 Home 指示條問題")

    def test_identifier_flicker_is_not_added_or_removed(self):
        import visual
        b = [{"t": "button", "id": "house", "label": "總覽", "frame": [20, 880, 60, 60]},
             {"t": "button", "id": "gearshape", "label": "設定", "frame": [360, 880, 60, 60]}]
        a = [{"t": "button", "id": None, "label": "總覽", "frame": [20, 880, 60, 60]},
             {"t": "button", "id": "gearshape", "label": "設定", "frame": [360, 880, 60, 60]},
             {"t": "button", "id": "newButton", "label": "新功能", "frame": [200, 400, 80, 40]}]
        c = visual.element_changes(b, a, 2.0)
        self.assertEqual(c["counts"]["removed"], 0)
        self.assertEqual(c["added"], ["button「newButton」"])

    def _bar_tree(self, badge=None, fullscreen_toolbar=False):
        tab = {"t": "tabBar", "label": "標籤頁列", "frame": [0, 873, 440, 83], "c": [
            {"t": "button", "id": "gearshape", "label": "設定", "value": badge, "frame": [360, 880, 60, 60]}]}
        extra = [tab]
        if fullscreen_toolbar:  # SwiftUI 常把 toolbar 回報成整個螢幕
            extra.append({"t": "toolbar", "label": "工具列", "frame": [0, 0, 440, 956]})
        return self.tree([33, 200, 100, 33], extra)

    def _status_of(self, before_boxes, after_boxes, before_tree, after_tree):
        import visual
        b, a, out = self.tmp / "gb", self.tmp / "ga", self.tmp / "gv"
        for d in (b, a, out):
            if d.exists():
                import shutil
                shutil.rmtree(d)
        self.screen(b, "s", before_boxes, before_tree)
        self.screen(a, "s", after_boxes, after_tree)
        res = visual.compare_dirs(b, a, out, self.dev, app_config("aihub"), None, None)
        return next(s for s in res["screens"] if s["name"] == "light/s")["status"]

    def test_glass_only_needs_real_bar_and_same_bar_contents(self):
        base = [((100, 600, 400, 700), (0, 120, 255))]
        jitter = base + [((900, 2700, 960, 2760), (200, 200, 200))]   # 分頁列裡的光影變化（3x 座標）
        content = base + [((100, 1200, 700, 1300), (255, 0, 0))]       # 內容區的真變化
        # 只有分頁列裡有差、列上元素一樣 → glass_only
        self.assertEqual(self._status_of(base, jitter, self._bar_tree(), self._bar_tree()), "glass_only")
        # 分頁列多了徽章（值改了）→ 真的變化
        self.assertEqual(self._status_of(base, jitter, self._bar_tree(), self._bar_tree(badge="1個項目")), "changed")
        # 全螢幕的 toolbar 不能把內容區的變化吞掉
        self.assertEqual(self._status_of(base, content, self._bar_tree(fullscreen_toolbar=True),
                                         self._bar_tree(fullscreen_toolbar=True)), "changed")


class SimulatorTests(unittest.TestCase):
    def test_runtime_ranking_keeps_device_and_prefers_closest_supported(self):
        import simulator
        pm = {"name": "iPhone 17 Pro Max", "identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max"}
        rts = [
            {"name": "watchOS 27.3", "version": "27.3", "identifier": "w", "platform": "watchOS"},
            {"name": "iOS 26.4", "version": "26.4", "identifier": "i264", "supportedDeviceTypes": [pm]},
            {"name": "iOS 27.2", "version": "27.2", "identifier": "i272", "supportedDeviceTypes": [{"name": "iPhone 18 Pro", "identifier": "x"}]},
            {"name": "iOS 27.3", "version": "27.3", "identifier": "i273", "isAvailable": False},
        ]
        ranked = simulator.rank_runtimes(rts, "27.3")
        self.assertEqual([r["name"] for r, _ in ranked], ["iOS 27.2", "iOS 26.4"])
        self.assertFalse(any(ex for _, ex in ranked))
        supported = [r["name"] for r, _ in ranked if simulator.runtime_supports(r, pm)]
        self.assertEqual(supported, ["iOS 26.4"])
        rts.append({"name": "iOS 27.3", "version": "27.3", "identifier": "i273b"})
        self.assertEqual(simulator.pick_runtime(rts, "27.3"), (rts[-1], True))


if __name__ == "__main__":
    unittest.main()
