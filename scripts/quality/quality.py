#!/usr/bin/env python3
"""Toolbox repo 的統一品質指令。說明：docs/quality/README.md

    python3 scripts/quality/quality.py check            # 動手後、commit 前：只檢查這次改的行
    python3 scripts/quality/quality.py check --base main
    python3 scripts/quality/quality.py audit            # 全 repo 技術債基準（印 Markdown）
    python3 scripts/quality/quality.py audit --write    # 更新 docs/quality/baseline.{json,md}
    python3 scripts/quality/quality.py tools            # 看哪些外部工具有裝

只需要 Python 3.10+ 與 git。swift-format、jscpd、gitleaks、actionlint、zizmor、ruff
有裝就用（PATH、QUALITY_TOOLS_DIR 或 /opt/swift/usr/bin），沒裝會說略過了什麼；CI 全部都裝，
而且用 --require-tools：工具沒裝、異常結束或報告讀不懂都算失敗（fail-closed）。
"""

from __future__ import annotations

import argparse
import datetime
import json
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from common import ROOT, which  # noqa: E402

TOOLS = {
    "swift-format": ["--version"],
    "jscpd": ["--version"],
    "gitleaks": ["version"],
    "actionlint": ["-version"],
    "zizmor": ["--version"],
    "ruff": ["--version"],
}


def cmd_check(args: argparse.Namespace) -> int:
    from check import report, run_check

    in_ci = os.environ.get("GITHUB_ACTIONS") == "true"
    kept, ignored, meta = run_check(args.base, use_tools=not args.no_tools, require_tools=args.require_tools or in_ci)
    github = args.github or in_ci
    status = report(kept, ignored, meta, github)
    return 0 if args.no_fail else status


def cmd_audit(args: argparse.Namespace) -> int:
    from audit import build, markdown

    data = build()
    date = args.date or datetime.date.today().isoformat()
    md = markdown(data, date)
    if args.compare:  # 先印比較結果，CI 的 Summary 最上面就是變化
        print(compare(json.loads(Path(args.compare).read_text(encoding="utf-8")), data))
    if args.write:
        out = ROOT / "docs/quality"
        out.mkdir(parents=True, exist_ok=True)
        (out / "baseline.json").write_text(
            json.dumps(data, ensure_ascii=False, indent=1, sort_keys=True) + "\n", encoding="utf-8")
        (out / "baseline.md").write_text(md, encoding="utf-8")
        print(f"已更新 {out / 'baseline.json'}、{out / 'baseline.md'}")
    elif args.json:
        print(json.dumps(data, ensure_ascii=False, indent=1, sort_keys=True))
    else:
        print(md)
    return 0


def compare(old: dict, new: dict) -> str:
    """跟舊的基準比：列出變多的數字（給定期檢查看趨勢）。"""
    lines = [f"## 跟基準 {old.get('source_commit')} 比較", ""]
    worse, better = [], []
    for app, a in new["apps"].items():
        before = old.get("apps", {}).get(app, {})
        prev_tests = before.get("test_cases", 0)
        if a["test_cases"] > prev_tests:
            better.append(f"- {app} 測試案例：{prev_tests} → {a['test_cases']}")
        elif a["test_cases"] < prev_tests:
            worse.append(f"- {app} 測試案例：{prev_tests} → {a['test_cases']}")
        for key, value in a["risks"].items():
            prev = before.get("risks", {}).get(key, 0)
            if value > prev:
                worse.append(f"- {app} `{key}`：{prev} → {value}")
            elif value < prev:
                better.append(f"- {app} `{key}`：{prev} → {value}")
        big_before = {f["path"] for f in before.get("large_files", [])}
        for f in a["large_files"]:
            if f["path"] not in big_before:
                worse.append(f"- {app} 新的大檔案 `{f['path']}`（{f['lines']} 行）")
    for key in ("private_unused", "type_unused"):
        if new["unused"][key] > old.get("unused", {}).get(key, 0):
            worse.append(f"- 可能沒用到的宣告 {key}：{old.get('unused', {}).get(key, 0)} → {new['unused'][key]}")
    stale_old = set(old.get("stale_doc_paths", []))
    worse += [f"- 新的失效文件路徑 {s}" for s in new["stale_doc_paths"] if s not in stale_old]
    for c in new["synced_copies"]:
        if c["differ"]:
            worse.append(f"- 副本不一致：{c['canonical']}")
        if c.get("missing"):
            worse.append(f"- 副本不見了：{'、'.join(c['missing'])}")
    lines += ["### 變差", ""] + (worse or ["- 無"]) + ["", "### 變好", ""] + (better or ["- 無"])
    return "\n".join(lines) + "\n"


def cmd_tools(args: argparse.Namespace) -> int:
    broken = []
    for name, version_args in TOOLS.items():
        path = which(name)
        if not path:
            print(f"{name:13} 沒有安裝")
            broken.append(name)
            continue
        try:
            out = subprocess.run([path, *version_args], capture_output=True, text=True, check=False)
        except OSError as e:
            print(f"{name:13} 無法執行：{e}（{path}）")
            broken.append(name)
            continue
        text = (out.stdout or out.stderr).strip()
        version = text.splitlines()[0] if text else "?"
        if out.returncode != 0:
            print(f"{name:13} 結束碼 {out.returncode}：{version}（{path}）")
            broken.append(name)
            continue
        print(f"{name:13} {version}（{path}）")
    if args.require and broken:
        print(f"\n缺少或不能用：{'、'.join(broken)}（--require：CI 一定要全部都有）")
        return 1
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Toolbox repo 品質檢查")
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("check", help="只檢查這次新增或修改的行（PR 與 commit 前用）")
    p.add_argument("--base", help="比較基準（commit 或分支）；預設是跟 origin/main 的分岔點")
    p.add_argument("--github", action="store_true", help="輸出 GitHub Actions 註記與摘要")
    p.add_argument("--no-tools", action="store_true", help="只跑內建規則，不呼叫外部工具")
    p.add_argument("--no-fail", action="store_true", help="有錯誤也回 0（只看報告）")
    p.add_argument("--require-tools", action="store_true",
                   help="外部工具沒裝也算錯誤（fail-closed；在 GitHub Actions 裡自動打開）")
    p.set_defaults(func=cmd_check)
    p = sub.add_parser("audit", help="全 repo 技術債基準")
    p.add_argument("--write", action="store_true", help="寫進 docs/quality/baseline.{json,md}")
    p.add_argument("--json", action="store_true", help="印 JSON")
    p.add_argument("--date", help="報告上的日期（預設今天）")
    p.add_argument("--compare", help="跟另一份 baseline.json 比較")
    p.set_defaults(func=cmd_audit)
    p = sub.add_parser("tools", help="列出外部工具")
    p.add_argument("--require", action="store_true", help="有工具沒裝或不能執行就回 1（CI 用）")
    p.set_defaults(func=cmd_tools)
    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
