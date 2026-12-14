"""錄影後處理：依每個測試在影片裡的時間，取出關鍵畫面排成一張接觸表（AI 讀不了影片，看這張圖）。"""
from __future__ import annotations

import math
from pathlib import Path

from common import FRAMEWORK, log, run


def compile_tool(name: str, out_dir: Path) -> Path | None:
    src = FRAMEWORK / "scripts" / "tools" / f"{name}.swift"
    binary = out_dir / "bin" / name
    if binary.exists():
        return binary
    binary.parent.mkdir(parents=True, exist_ok=True)
    res = run(["xcrun", "swiftc", "-O", "-o", str(binary), str(src)], timeout=600)
    if res.returncode != 0:
        log(f"編譯 {name}.swift 失敗：{res.stderr[-2000:]}")
        return None
    return binary


def chapters(status: dict) -> list[dict]:
    """從一輪測試的狀態，算出每個測試（每次嘗試）在影片裡的開始與結束秒數。"""
    out = []
    for att in status.get("attempts", []):
        if not att.get("video"):
            continue
        offset = att.get("video_offset_s") or 0
        for rec in att["tests"].values():
            for i, a in enumerate(rec["attempts"], start=1):
                if a.get("start_t") is None:
                    continue
                end = a.get("end_t") or (a["start_t"] + (a.get("duration_s") or 10))
                out.append({"test": rec["id"], "try": i, "result": a["result"], "video": att["video"],
                            "start": round(a["start_t"] + offset, 2), "end": round(end + offset, 2)})
        for m in att.get("marks", []):
            if m.get("t") is not None:
                m["video_t"] = round(m["t"] + offset, 2)
    return out


def contact_sheets(out_dir: Path, status: dict, max_frames=24) -> list[dict]:
    """每個測試一張：平均取樣 max_frames 張畫面＋手勢標記點附近各一張。"""
    from PIL import Image, ImageDraw
    from visual import _font

    tool = compile_tool("frames", out_dir)
    if tool is None:
        return []
    sheets = []
    chs = chapters(status)          # 先算，標記點的 video_t 在這裡補上
    marks_by_video = {}
    for att in status.get("attempts", []):
        if att.get("video"):
            marks_by_video[att["video"]] = [m for m in att.get("marks", []) if m.get("video_t") is not None]
    for ch in chs:
        dur = max(0.5, ch["end"] - ch["start"])
        n = min(max_frames, max(6, int(dur / 1.0)))
        times = [ch["start"] + dur * i / (n - 1) for i in range(n)]
        marks = [m for m in marks_by_video.get(ch["video"], []) if ch["start"] <= m["video_t"] <= ch["end"]]
        times += [m["video_t"] + 0.4 for m in marks]
        times = sorted(set(round(t, 2) for t in times))
        test_name = ch["test"].split("/")[-1]
        frame_dir = out_dir / "frames" / f"{test_name}-try{ch['try']}"
        res = run([str(tool), str(out_dir / ch["video"]), str(frame_dir), "300", *map(str, times)], timeout=600)
        frames = sorted(frame_dir.glob("f-*.png"))
        if not frames:
            log(f"{test_name}：取不到畫面 {res.stderr[-500:]}")
            continue
        cols, tw = 8, 300
        first = Image.open(frames[0])
        th = int(first.height * tw / first.width)
        rows = math.ceil(len(frames) / cols)
        head, lab = 60, 28
        sheet = Image.new("RGB", (cols * (tw + 8) + 8, head + rows * (th + lab + 8)), (250, 250, 250))
        d = ImageDraw.Draw(sheet)
        d.text((8, 8), f"{test_name}（第 {ch['try']} 次，{ch['result']}）影片 {ch['start']:.1f}–{ch['end']:.1f}s",
               fill=(0, 0, 0), font=_font(26))
        for i, f in enumerate(frames):
            r, c = divmod(i, cols)
            x, y = 8 + c * (tw + 8), head + r * (th + lab + 8)
            t = int(f.stem.split("-")[1]) / 1000
            label = f"{t:.1f}s"
            near = [m["label"] for m in marks if abs(m["video_t"] + 0.4 - t) < 0.05]
            if near:
                label += " " + near[0][:20]
            d.text((x, y + 2), label, fill=(30, 30, 30), font=_font(18))
            sheet.paste(Image.open(f).convert("RGB").resize((tw, th)), (x, y + lab))
        out = out_dir / "frames" / f"{test_name}-try{ch['try']}.contact.png"
        sheet.save(out, optimize=True)
        sheets.append({**ch, "contact_sheet": str(out.relative_to(out_dir)), "frames": len(frames),
                       "marks": [{"t": m["video_t"], "label": m["label"]} for m in marks]})
    return sheets


def run_ocr(out_dir: Path, pngs: list[Path], scale: float, dest: Path) -> dict:
    tool = compile_tool("ocr", out_dir)
    if tool is None or not pngs:
        return {}
    res = run([str(tool), str(dest), str(scale), *map(str, pngs)], timeout=1800)
    if res.returncode != 0:
        log(f"OCR 失敗：{res.stderr[-1000:]}")
        return {}
    import json
    return json.loads(dest.read_text())
