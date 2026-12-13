"""CI 用：把 Actions Secrets 寫成 Config/Secrets.xcconfig（gitignore）。

值不印到 log。拒絕 secret／service_role key，也拒絕把原生 API 指到只允許本機網頁的 V1。
環境變數：HOST（只要主機名稱）、KEY（publishable key）、FUNC（原生 API 名稱；不設＝App 預設的 ai-hub-ios）。
"""
import base64
import json
import os
import re
import sys

host = os.environ.get("HOST", "").strip()
key = os.environ.get("KEY", "").strip()
func = os.environ.get("FUNC", "").strip()


def fail(message: str) -> None:
    print(f"::error::{message}")
    sys.exit(1)


def jwt_role(token: str):
    parts = token.split(".")
    if len(parts) != 3 or not token.startswith("eyJ"):
        return None
    payload = parts[1] + "=" * (-len(parts[1]) % 4)
    try:
        return json.loads(base64.urlsafe_b64decode(payload)).get("role", "")
    except Exception:
        return ""


if not host or not key:
    print("::warning::沒有設定 AIHUB_SUPABASE_HOST／AIHUB_SUPABASE_PUBLISHABLE_KEY，App 會顯示「這個版本沒有設定後端」")
    sys.exit(0)

host = re.sub(r"^https?://", "", host).split("/")[0]
if not re.fullmatch(r"[A-Za-z0-9.-]+", host):
    fail("AIHUB_SUPABASE_HOST 格式不對（只要主機名稱）")

lowered = key.lower()
role = jwt_role(key)
if lowered.startswith("sb_secret_") or "service_role" in lowered or (role is not None and role != "anon"):
    fail("AIHUB_SUPABASE_PUBLISHABLE_KEY 看起來是管理用的 secret key，App 不能放")

lines = [
    f"AIHUB_SUPABASE_HOST = {host}",
    f"AIHUB_SUPABASE_PUBLISHABLE_KEY = {key}",
]
if func:
    if func == "ai-hub-control-center":
        fail("ai-hub-control-center 只允許本機網頁 Origin，原生 App 不能用")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", func):
        fail("AIHUB_NATIVE_FUNCTION 格式不對")
    lines.append(f"AIHUB_NATIVE_FUNCTION = {func}")

with open("Config/Secrets.xcconfig", "w", encoding="utf-8") as handle:
    handle.write("\n".join(lines) + "\n")
print("已寫入後端設定（值不顯示）；原生 API：" + ("另外指定" if func else "預設 ai-hub-ios"))
