"""視覺回歸：Before／After／Diff 圖、像素差異區域、元素位置與尺寸變化、文字（OCR）變化，以及版面檢查。

版面檢查（After 每張都做，有 Before 時標出是不是新出現的）：
  文字截斷   OCR 看到「…」但元素的 accessibility label 沒有 → 畫面上的字被截掉
  元件重疊   兩個文字／按鍵元件互相蓋住（排除浮在內容上的分頁列、導覽列、鍵盤）
  超出畫面   文字或按鍵左右超出螢幕
  安全區域   不會捲動的元件跑進狀態列、動態島、Home 指示條
  鍵盤遮擋   有焦點的輸入欄被鍵盤蓋住

需要 Pillow＋numpy（CI 用 venv 安裝；本機沙盒已有）。
"""
from __future__ import annotations

import math
import re
from collections import Counter
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from common import load_json, save_json

TEXTISH = {"staticText", "button", "textField", "secureTextField", "link", "searchField", "textView",
           "switch", "segmentedControl", "slider", "stepper", "menuButton", "popUpButton", "toggle"}
INTERACTIVE = {"button", "textField", "secureTextField", "link", "searchField", "textView", "switch",
               "segmentedControl", "slider", "stepper", "menuButton", "toggle", "cell"}
CHROME = {"tabBar", "navigationBar", "toolbar", "keyboard", "statusBar", "alert", "sheet"}
SCROLLING = {"scrollView", "collectionView", "table", "webView", "textView", "map"}
ELLIPSIS = ("…", "...", "⋯")
GLASS_BARS = {"tabBar", "toolbar"}


# ---------- 元素樹 ----------

def flatten(tree: dict | None) -> list[dict]:
    """把 kit 存的元素樹攤平，每個節點帶 ancestors（類型清單）與 depth。"""
    out = []
    if not tree:
        return out

    def walk(node, ancestors, path):
        item = {k: node.get(k) for k in ("t", "id", "label", "value", "frame", "focus", "enabled", "selected")}
        item["ancestors"] = ancestors
        item["path"] = path
        item["leaf"] = not node.get("c")
        out.append(item)
        for i, child in enumerate(node.get("c") or []):
            walk(child, ancestors + [node.get("t")], f"{path}/{i}")

    walk(tree, [], "0")
    return out


def glass_bars(elems: list[dict], screen_w: float, screen_h: float) -> list[tuple]:
    """真的「列」：分頁列／工具列，而且大小像一條列（SwiftUI 的 toolbar 元素常常回報整個螢幕的框，不能算）。"""
    out = []
    for e in elems:
        f = e.get("frame")
        if e.get("t") not in GLASS_BARS or not f:
            continue
        x, y, w, h = f
        near_edge = y + h <= 220 or y >= screen_h - 220
        if 0 < h <= 140 and w >= screen_w * 0.5 and near_edge:
            out.append(rect(f))
    return out


def bar_signature(elems: list[dict], bars: list[tuple]) -> list[tuple]:
    """列上的元素（類型、文字、值、選取）：徽章、選取狀態改了都算真的變化。"""
    sig = []
    for e in elems:
        f = e.get("frame")
        if not f or e.get("t") in GLASS_BARS or not any(contains(b, rect(f), slack=4) for b in bars):
            continue
        if e.get("label") or e.get("value") or e.get("id"):
            sig.append((e.get("t") or "", e.get("label") or "", str(e.get("value") or ""),
                        bool(e.get("selected")), e.get("id") or ""))
    return sorted(sig)


def rect(f):
    return (f[0], f[1], f[0] + f[2], f[1] + f[3]) if f else None


def inter_area(a, b) -> float:
    x1, y1 = max(a[0], b[0]), max(a[1], b[1])
    x2, y2 = min(a[2], b[2]), min(a[3], b[3])
    return max(0.0, x2 - x1) * max(0.0, y2 - y1)


def area(r) -> float:
    return max(0.0, r[2] - r[0]) * max(0.0, r[3] - r[1])


def contains(a, b, slack=1.0) -> bool:
    return a[0] - slack <= b[0] and a[1] - slack <= b[1] and a[2] + slack >= b[2] and a[3] + slack >= b[3]


def element_key(e) -> tuple:
    if e.get("id"):
        return (e["t"], "id", e["id"])
    if e.get("label"):
        return (e["t"], "label", e["label"])
    return None


def keyed(elements) -> dict:
    counts: Counter = Counter()
    out = {}
    for e in elements:
        k = element_key(e)
        if k is None or not e.get("frame"):
            continue
        counts[k] += 1
        out[k + (counts[k],)] = e
    return out


def element_changes(before: list[dict], after: list[dict], tol: float) -> dict:
    kb, ka = keyed(before), keyed(after)
    moved, resized, relabeled = [], [], []
    for k in kb.keys() & ka.keys():
        fb, fa = kb[k]["frame"], ka[k]["frame"]
        dx, dy = fa[0] - fb[0], fa[1] - fb[1]
        dw, dh = fa[2] - fb[2], fa[3] - fb[3]
        desc = _describe(ka[k])
        if abs(dx) > tol or abs(dy) > tol:
            moved.append({"element": desc, "dx": round(dx, 1), "dy": round(dy, 1), "before": fb, "after": fa})
        if abs(dw) > tol or abs(dh) > tol:
            resized.append({"element": desc, "dw": round(dw, 1), "dh": round(dh, 1), "before": fb, "after": fa})
        if k[1] == "id" and (kb[k].get("label") or "") != (ka[k].get("label") or ""):
            relabeled.append({"element": desc, "before": kb[k].get("label"), "after": ka[k].get("label")})
    only_a = [k for k in ka.keys() - kb.keys() if ka[k]["t"] in TEXTISH | INTERACTIVE]
    only_b = [k for k in kb.keys() - ka.keys() if kb[k]["t"] in TEXTISH | INTERACTIVE]
    # 同一個元素的 identifier 有時有、有時沒有（例如分頁列按鍵一次是 house、一次只有「總覽」）：
    # 類型一樣、而且 label 一樣或位置一樣的，算同一個元素，不算新增／移除
    def same(x, y):
        if x["t"] != y["t"]:
            return False
        if x.get("label") and x.get("label") == y.get("label"):
            return True
        fx, fy = x.get("frame"), y.get("frame")
        return bool(fx and fy) and all(abs(p - q) <= tol for p, q in zip(fx, fy))
    for kb_key in list(only_b):
        match = next((k for k in only_a if same(kb[kb_key], ka[k])), None)
        if match is not None:
            only_a.remove(match)
            only_b.remove(kb_key)
    added = [_describe(ka[k]) for k in only_a]
    removed = [_describe(kb[k]) for k in only_b]
    moved.sort(key=lambda m: -(abs(m["dx"]) + abs(m["dy"])))
    resized.sort(key=lambda m: -(abs(m["dw"]) + abs(m["dh"])))
    return {"moved": moved[:30], "resized": resized[:30], "relabeled": relabeled[:30],
            "added": sorted(added)[:30], "removed": sorted(removed)[:30],
            "counts": {"moved": len(moved), "resized": len(resized), "relabeled": len(relabeled),
                       "added": len(added), "removed": len(removed)}}


def _describe(e) -> str:
    name = e.get("id") or e.get("label") or ""
    return f'{e.get("t")}「{name[:40]}」'


# ---------- 版面檢查 ----------

def layout_checks(elements: list[dict], ocr: list[dict] | None, device: dict, size_pt) -> list[dict]:
    W, H = size_pt
    regions = device["unsafe_regions_points"]
    di = rect(regions["dynamic_island"])
    status = rect(regions["status_bar"])
    home = rect(regions["home_indicator"])
    found = []

    def add(kind, severity, message, frame=None):
        found.append({"kind": kind, "severity": severity, "message": message, "frame": frame})

    leaves = [e for e in elements if e.get("frame") and e["t"] in TEXTISH and area(rect(e["frame"])) > 1]
    visible = [e for e in leaves if rect(e["frame"])[3] > 0 and rect(e["frame"])[1] < H]

    # 超出畫面（左右）
    for e in visible:
        r = rect(e["frame"])
        if r[0] < -1 or r[2] > W + 1:
            scrolls = any(a in SCROLLING for a in e["ancestors"])
            add("overflow", "info" if scrolls else "warning",
                f"{_describe(e)} 左右超出螢幕（x {r[0]:.0f}–{r[2]:.0f}，螢幕寬 {W}）"
                + ("；在可捲動容器裡，可能是橫向捲動內容" if scrolls else ""), e["frame"])

    # 重疊：兩個文字／按鍵葉節點互相蓋住，不是包含關係，也不是浮動列和內容
    on_screen = [e for e in visible if e["leaf"] and rect(e["frame"])[1] >= 0 and rect(e["frame"])[3] <= H]
    for i in range(len(on_screen)):
        a = on_screen[i]
        ra = rect(a["frame"])
        for b in on_screen[i + 1:]:
            rb = rect(b["frame"])
            ov = inter_area(ra, rb)
            if ov <= 0:
                continue
            small = min(area(ra), area(rb))
            if small < 40 or ov / small < 0.25 or contains(ra, rb) or contains(rb, ra):
                continue
            chrome_a = any(x in CHROME for x in a["ancestors"])
            chrome_b = any(x in CHROME for x in b["ancestors"])
            if chrome_a != chrome_b:
                continue
            add("overlap", "warning", f"{_describe(a)} 和 {_describe(b)} 重疊 {ov / small:.0%}",
                [round(max(ra[0], rb[0]), 1), round(max(ra[1], rb[1]), 1),
                 round(min(ra[2], rb[2]) - max(ra[0], rb[0]), 1), round(min(ra[3], rb[3]) - max(ra[1], rb[1]), 1)])

    # 安全區域：只看不會捲動、不在系統列上的元件
    for e in visible:
        if any(x in SCROLLING or x in CHROME for x in e["ancestors"]) or e["t"] in CHROME:
            continue
        r = rect(e["frame"])
        if inter_area(r, di) > 4:
            add("dynamic_island", "warning", f"{_describe(e)} 跟動態島重疊", e["frame"])
        elif inter_area(r, status) > 0.5 * area(r):
            add("status_bar", "warning", f"{_describe(e)} 大部分在狀態列範圍內", e["frame"])
        if e["t"] in INTERACTIVE and inter_area(r, home) > 0.3 * area(r):
            add("home_indicator", "warning", f"{_describe(e)} 被 Home 指示條區域擋到", e["frame"])

    # 鍵盤
    keyboards = [e for e in elements if e["t"] == "keyboard" and e.get("frame")]
    if keyboards:
        kb = rect(keyboards[0]["frame"])
        for e in elements:
            if e.get("focus") and e.get("frame") and e["t"] != "keyboard":
                if inter_area(rect(e["frame"]), kb) > 0.2 * area(rect(e["frame"])):
                    add("keyboard", "error", f"有焦點的 {_describe(e)} 被鍵盤擋住", e["frame"])

    # 文字截斷（OCR）
    for line in ocr or []:
        text = line["text"].strip()
        if len(text) < 3 or not text.endswith(ELLIPSIS):
            continue
        bx = line["box"]
        cx, cy = bx[0] + bx[2] / 2, bx[1] + bx[3] / 2
        owners = [e for e in elements if e.get("frame") and e.get("label") and e["t"] in TEXTISH
                  and rect(e["frame"])[0] <= cx <= rect(e["frame"])[2] and rect(e["frame"])[1] <= cy <= rect(e["frame"])[3]]
        owners.sort(key=lambda e: area(rect(e["frame"])))
        if owners and not owners[0]["label"].rstrip().endswith(ELLIPSIS):
            add("truncation", "warning", f"文字被截斷：畫面顯示「{text[:40]}」，完整內容是「{owners[0]['label'][:60]}」", bx)
        elif not owners:
            add("truncation", "info", f"OCR 看到結尾是省略號的文字「{text[:40]}」（找不到對應元件，可能是刻意的）", bx)
    return found


# ---------- 像素 ----------

def load_rgb(path) -> np.ndarray:
    return np.asarray(Image.open(path).convert("RGB"), dtype=np.int16)


def mask_rects_px(masks_pt, scale, shape) -> np.ndarray:
    keep = np.ones(shape[:2], dtype=bool)
    for x, y, w, h in masks_pt:
        x0, y0 = max(0, int(x * scale)), max(0, int(y * scale))
        x1, y1 = min(shape[1], int(math.ceil((x + w) * scale))), min(shape[0], int(math.ceil((y + h) * scale)))
        keep[y0:y1, x0:x1] = False
    return keep


def pixel_diff(before: np.ndarray, after: np.ndarray, tol: int, keep: np.ndarray, shift: int = 0) -> np.ndarray:
    """After 的像素在 Before 的 ±shift px 範圍內找得到相近顏色就不算變化。
    Liquid Glass 等效果每次渲染會有 1–2 px 的次像素偏移；真正的位移（≥ 1pt＝3px）仍會被抓到，元素樹也會比位置。"""
    best = np.abs(after - before).max(axis=2)
    if shift > 0:
        h, w = best.shape
        pad = np.pad(before, ((shift, shift), (shift, shift), (0, 0)), mode="edge")
        for dy in range(-shift, shift + 1):
            for dx in range(-shift, shift + 1):
                if dx == 0 and dy == 0:
                    continue
                moved = pad[shift + dy:shift + dy + h, shift + dx:shift + dx + w]
                np.minimum(best, np.abs(after - moved).max(axis=2), out=best)
    return (best > tol) & keep


def dynamic_text_boxes(ocr: list[dict] | None, patterns: list[str], pad: float = 3.0) -> list[list[float]]:
    """OCR 認到時間、日期、「幾分鐘前」這類每次跑都會變的文字 → 回傳要遮掉的框（point）。"""
    if not ocr or not patterns:
        return []
    rx = re.compile("|".join(f"(?:{p})" for p in patterns))
    out = []
    for line in ocr:
        if rx.search(line["text"]):
            x, y, w, h = line["box"]
            out.append([x - pad, y - pad, w + 2 * pad, h + 2 * pad])
    return out


def regions_from_mask(mask: np.ndarray, cell: int = 12, min_pixels: int = 36) -> list[dict]:
    """把變動像素分格、連通，回傳區域（px）。"""
    h, w = mask.shape
    gh, gw = math.ceil(h / cell), math.ceil(w / cell)
    padded = np.zeros((gh * cell, gw * cell), dtype=bool)
    padded[:h, :w] = mask
    counts = padded.reshape(gh, cell, gw, cell).sum(axis=(1, 3))
    grid = counts > 0
    seen = np.zeros_like(grid)
    out = []
    for gy in range(gh):
        for gx in range(gw):
            if not grid[gy, gx] or seen[gy, gx]:
                continue
            stack = [(gy, gx)]
            seen[gy, gx] = True
            ys, xs, total = [], [], 0
            while stack:
                y, x = stack.pop()
                ys.append(y)
                xs.append(x)
                total += int(counts[y, x])
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        ny, nx = y + dy, x + dx
                        if 0 <= ny < gh and 0 <= nx < gw and grid[ny, nx] and not seen[ny, nx]:
                            seen[ny, nx] = True
                            stack.append((ny, nx))
            if total < min_pixels:
                continue
            x0, y0 = min(xs) * cell, min(ys) * cell
            x1, y1 = min(w, (max(xs) + 1) * cell), min(h, (max(ys) + 1) * cell)
            out.append({"px": [x0, y0, x1 - x0, y1 - y0], "pixels": total})
    out.sort(key=lambda r: -r["pixels"])
    return out


_FONT_PATH = None


def _font_path():
    """找一個有中文字的字型（macOS runner：PingFang／Hiragino；Linux：Noto CJK）。"""
    global _FONT_PATH
    if _FONT_PATH is not None:
        return _FONT_PATH
    import glob
    candidates = ["/System/Library/Fonts/PingFang.ttc", "/System/Library/Fonts/Hiragino Sans GB.ttc",
                  "/System/Library/Fonts/STHeiti Medium.ttc", "/System/Library/Fonts/STHeiti Light.ttc",
                  "/Library/Fonts/Arial Unicode.ttf", "/System/Library/Fonts/Supplemental/Arial Unicode.ttf"]
    candidates += sorted(glob.glob("/System/Library/AssetsV2/**/PingFang*.ttc", recursive=True))[:1]
    candidates += sorted(glob.glob("/usr/share/fonts/**/*CJK*.tt[cf]", recursive=True))[:1]
    candidates += ["/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"]
    _FONT_PATH = next((c for c in candidates if Path(c).exists()), "")
    return _FONT_PATH


def _font(size):
    path = _font_path()
    if path:
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            pass
    return ImageFont.load_default()


def render_diff(after_path, mask: np.ndarray, regions, out_path, keep: np.ndarray):
    img = Image.open(after_path).convert("L").convert("RGB")
    arr = np.asarray(img, dtype=np.float32)
    arr = arr * 0.35 + 255 * 0.65                     # 淡化
    arr[~keep] = arr[~keep] * 0.6 + np.array([120, 160, 255]) * 0.4   # 遮罩區塗藍
    arr[mask] = [235, 30, 30]
    img = Image.fromarray(arr.astype(np.uint8))
    d = ImageDraw.Draw(img)
    for r in regions[:40]:
        x, y, w, h = r["px"]
        d.rectangle([x - 4, y - 4, x + w + 4, y + h + 4], outline=(200, 0, 200), width=5)
    img.save(out_path, optimize=True)


def composite(before_path, after_path, diff_path, out_path, title: str, width=440):
    """Before｜After｜Diff 並排（每張縮成 1x），給人和 AI 一眼看。"""
    tiles = []
    for p in (before_path, after_path, diff_path):
        if p and Path(p).exists():
            im = Image.open(p).convert("RGB")
            im = im.resize((width, int(im.height * width / im.width)), Image.LANCZOS)
        else:
            im = Image.new("RGB", (width, int(width * 2.17)), (235, 235, 235))
        tiles.append(im)
    h = max(t.height for t in tiles)
    head = 70
    sheet = Image.new("RGB", (width * 3 + 40, h + head), (255, 255, 255))
    d = ImageDraw.Draw(sheet)
    f_big, f_small = _font(26), _font(22)
    d.text((10, 6), title, fill=(0, 0, 0), font=f_big)
    for i, (label, t) in enumerate(zip(("Before", "After", "Diff"), tiles)):
        x = i * (width + 20)
        d.text((x + 6, 38), label, fill=(90, 90, 90), font=f_small)
        sheet.paste(t, (x, head))
    sheet.save(out_path, optimize=True)


def gallery(paths: list[Path], out_path: Path, title: str, cols=4, width=330):
    """一頁多張縮圖（附檔名），讓 AI 一次看完一個變體的所有畫面。"""
    if not paths:
        return
    thumbs = []
    for p in paths:
        im = Image.open(p).convert("RGB")
        thumbs.append((p.stem, im.resize((width, int(im.height * width / im.width)), Image.LANCZOS)))
    th = max(t.height for _, t in thumbs)
    rows = math.ceil(len(thumbs) / cols)
    label_h, head = 34, 50
    sheet = Image.new("RGB", (cols * (width + 12) + 12, head + rows * (th + label_h + 12)), (245, 245, 247))
    d = ImageDraw.Draw(sheet)
    d.text((12, 10), title, fill=(0, 0, 0), font=_font(28))
    for i, (name, t) in enumerate(thumbs):
        r, c = divmod(i, cols)
        x, y = 12 + c * (width + 12), head + r * (th + label_h + 12)
        d.text((x, y + 4), name[:28], fill=(40, 40, 40), font=_font(20))
        sheet.paste(t, (x, y + label_h))
    sheet.save(out_path, optimize=True)


# ---------- OCR 比較 ----------

def ocr_changes(before: list[dict], after: list[dict], b_img: np.ndarray | None, a_img: np.ndarray | None,
                scale: float) -> dict:
    bt = Counter(l["text"].strip() for l in before if l["text"].strip())
    at = Counter(l["text"].strip() for l in after if l["text"].strip())
    removed = sorted((bt - at).elements())
    added = sorted((at - bt).elements())
    size_changes, color_changes = [], []
    bmap = {}
    for l in before:
        bmap.setdefault(l["text"].strip(), l)
    for l in after:
        t = l["text"].strip()
        if t not in bmap or len(t) < 2:
            continue
        hb, ha = bmap[t]["box"][3], l["box"][3]
        if hb > 0 and abs(ha - hb) / hb > 0.15 and abs(ha - hb) > 1.5:
            size_changes.append({"text": t[:40], "height_before": hb, "height_after": ha})
        if b_img is not None and a_img is not None:
            cb, ca = _ink_color(b_img, bmap[t]["box"], scale), _ink_color(a_img, l["box"], scale)
            if cb is not None and ca is not None and float(np.linalg.norm(cb - ca)) > 60:
                color_changes.append({"text": t[:40], "before": _hex(cb), "after": _hex(ca)})
    return {"added": added[:30], "removed": removed[:30], "font_size": size_changes[:20], "color": color_changes[:20]}


def _ink_color(img: np.ndarray, box, scale):
    """文字框裡跟背景差最多的像素平均（≈ 字的顏色）。"""
    x, y, w, h = [int(v * scale) for v in box]
    patch = img[max(0, y):y + h, max(0, x):x + w].reshape(-1, 3)
    if len(patch) < 10:
        return None
    bg = np.median(patch, axis=0)
    dist = np.linalg.norm(patch - bg, axis=1)
    ink = patch[dist >= np.percentile(dist, 85)]
    return ink.mean(axis=0) if len(ink) else None


def _hex(c) -> str:
    return "#" + "".join(f"{int(max(0, min(255, v))):02X}" for v in c)


# ---------- 主流程 ----------

def compare_dirs(before_root: Path | None, after_root: Path, out_root: Path, device: dict, app_cfg: dict,
                 ocr_after: dict | None = None, ocr_before: dict | None = None, exclude=("gesture",)) -> dict:
    """比較 after_root/<variant>/<name>.png 與 before_root 的同名檔。"""
    th = device["visual_thresholds"]
    scale = device["screen_points"]["scale"]
    masks = [m["rect"] for m in device.get("visual_masks_points", [])] + \
            [m["rect"] for m in app_cfg.get("visual_masks_points", [])]
    mask_ids = set(app_cfg.get("mask_identifiers", []))
    dyn_patterns = device.get("dynamic_text_patterns", []) + app_cfg.get("dynamic_text_patterns", [])
    dyn_rx = re.compile("|".join(f"(?:{p})" for p in dyn_patterns)) if dyn_patterns else None
    out_root.mkdir(parents=True, exist_ok=True)
    screens, all_anomalies = [], []
    def wanted(p, root):
        rel = p.relative_to(root)
        return not p.name.startswith("zz-failed") and (len(rel.parts) < 2 or rel.parts[0] not in exclude)
    after_files = sorted(p for p in after_root.rglob("*.png") if wanted(p, after_root))
    before_files = sorted(before_root.rglob("*.png")) if before_root and before_root.exists() else []
    before_index = {str(p.relative_to(before_root)): p for p in before_files if wanted(p, before_root)}
    seen = set()
    for a in after_files:
        rel = str(a.relative_to(after_root))
        variant = rel.split("/")[0] if "/" in rel else "default"
        seen.add(rel)
        b = before_index.get(rel)
        stem = rel[:-4].replace("/", "__")
        tree_a = load_json(a.with_suffix(".tree.json"))
        elems_a = flatten(tree_a)
        with Image.open(a) as img_a:
            a_size = img_a.size
        size_pt = (a_size[0] / scale, a_size[1] / scale)
        ocr_a = (ocr_after or {}).get(str(a)) or []
        anomalies = layout_checks(elems_a, ocr_a, device, size_pt)
        entry = {"name": rel[:-4], "variant": variant, "after": str(a), "size_px": list(a_size),
                 "anomalies": anomalies}
        if b is None:
            entry["status"] = "new"
        else:
            b_img, a_img = load_rgb(b), load_rgb(a)
            entry["before"] = str(b)
            if b_img.shape != a_img.shape:
                entry["status"] = "size_mismatch"
                entry["note"] = f"尺寸不同 {b_img.shape[1]}x{b_img.shape[0]} → {a_img.shape[1]}x{a_img.shape[0]}（機型或 runtime 不同，不比對）"
            else:
                tree_b = load_json(b.with_suffix(".tree.json"))
                elems_b = flatten(tree_b)
                ocr_b = (ocr_before or {}).get(str(b)) or []
                dyn = [e["frame"] for e in elems_a + elems_b if e.get("id") in mask_ids and e.get("frame")]
                dyn_text = dynamic_text_boxes(ocr_a, dyn_patterns) + dynamic_text_boxes(ocr_b, dyn_patterns)
                if dyn_text:
                    entry["dynamic_masked"] = len(dyn_text)
                keep = mask_rects_px(masks + dyn + dyn_text, scale, a_img.shape)
                diff = pixel_diff(b_img, a_img, th["pixel_channel_tolerance"], keep, th.get("shift_tolerance_px", 0))
                ratio = float(diff.sum()) / float(keep.sum() or 1)
                regions = regions_from_mask(diff, min_pixels=th["min_region_pixels"])
                for r in regions:
                    r["points"] = [round(v / scale, 1) for v in r["px"]]
                # 同一個 UI 在同一個模擬器上截圖是穩定的：過了容差、夠大的區域就算變化，比例只是參考
                changed = bool(regions)
                # 浮動的 Liquid Glass 列（分頁列、工具列）會透出後面捲動的內容、光影也會微動：
                # 變化只在這些列裡、而且列上的按鍵文字沒變 → 標成 glass_only（列出來，但不算畫面變化）
                sw, sh = device["screen_points"]["width"], device["screen_points"]["height"]
                glass = glass_bars(elems_a, sw, sh)
                for r in regions:
                    p = r["points"]
                    r["in_glass_bar"] = any(contains(g, (p[0], p[1], p[0] + p[2], p[1] + p[3]), slack=4) for g in glass)
                status = "changed" if changed else "unchanged"
                if changed and glass and all(r["in_glass_bar"] for r in regions):
                    glass_b = glass_bars(elems_b, sw, sh)
                    if glass_b and bar_signature(elems_a, glass) == bar_signature(elems_b, glass_b):
                        status = "glass_only"
                entry.update(status=status, diff_ratio=round(ratio, 5), regions=regions[:20])
                if changed:
                    diff_path = out_root / f"{stem}.diff.png"
                    render_diff(a, diff, regions, diff_path, keep)
                    comp = out_root / f"{stem}.compare.png"
                    composite(b, a, diff_path, comp, f"{rel[:-4]}  變動 {ratio:.2%}")
                    entry["diff"], entry["composite"] = str(diff_path), str(comp)
                if elems_a and elems_b:
                    def stable(es):   # 文字是時間／日期的元素不比 label（每次跑都不同）
                        return [e for e in es if not (dyn_rx and e.get("label") and dyn_rx.search(e["label"]))]
                    entry["elements"] = element_changes(stable(elems_b), stable(elems_a), th["position_tolerance_points"])
                if ocr_a and ocr_b and changed:
                    entry["text"] = ocr_changes(ocr_b, ocr_a, b_img, a_img, scale)
                prev = {(x["kind"], x["message"]) for x in layout_checks(elems_b, ocr_b, device, size_pt)}
                for x in anomalies:
                    x["new"] = (x["kind"], x["message"]) not in prev
        for x in anomalies:
            all_anomalies.append({**x, "screen": entry["name"]})
        screens.append(entry)
    for rel, b in before_index.items():
        if rel not in seen:
            screens.append({"name": rel[:-4], "variant": rel.split("/")[0], "status": "missing", "before": str(b),
                            "note": "Before 有、這次沒有截到（測試沒跑到、失敗或截圖名稱改了）"})
    # 每個變體一張總覽
    galleries = []
    by_variant: dict[str, list[Path]] = {}
    for p in after_files:
        by_variant.setdefault(str(p.relative_to(after_root)).split("/")[0], []).append(p)
    for variant, paths in by_variant.items():
        for page in range(0, len(paths), 16):
            out = out_root / f"gallery-{variant}-{page // 16 + 1}.png"
            gallery(paths[page:page + 16], out, f"{app_cfg.get('name')}｜{variant}｜{page + 1}–{min(page + 16, len(paths))}")
            galleries.append(str(out))
    counts = Counter(s["status"] for s in screens)
    result = {"screens": screens, "counts": dict(counts), "galleries": galleries,
              "anomalies": {"total": len(all_anomalies),
                            "warnings": sum(1 for x in all_anomalies if x["severity"] in ("warning", "error")),
                            "new_warnings": sum(1 for x in all_anomalies
                                                if x["severity"] in ("warning", "error") and x.get("new", True)),
                            "items": all_anomalies[:200]}}
    save_json(out_root / "visual.json", result)
    return result
