# 0011. AI 只透過限定的唯讀函式讀 Ledger

- 狀態：提議中（還沒部署，等使用者確認）
- 日期：2026-12-23
- 範圍：`Ledger/supabase/ai-read.sql`、AI Hub 後端（不在這個 repo）

（0010 由還沒合併的 PR #44 使用。）

## 背景

使用者要讓多個 AI 透過 AI Hub 分析記帳資料。現在只有 Supabase 連接器讀得到，它是整個專案的擁有者身分，同專案的其他資料也讀得到、寫得到，不適合給每個 AI。

## 決定

- 資料庫多一張 `ledger_ai_readers`：每個 AI 一列、一把金鑰（只存 SHA-256），權限 `none`（預設）／`summary`／`entries`，可設到期日。
- 只開兩個 `stable`（不能寫入）的函式：`ledger_ai_summary` 每月分類合計；`ledger_ai_entries` 逐筆，一次最多 500 筆，**不回傳**帳戶名稱、付款方式、備註、發票品項。沒登記、過期、權限不夠都是同一個錯誤。
- AI Hub 加兩個唯讀 MCP 工具 `ledger_summary`、`ledger_entries`。AI Hub 照已驗證的 Agent 身分挑對應的金鑰，不接受 AI 自己說它是誰；金鑰只放 Edge Function secrets，不回傳、不寫 log。
- 交易內容不寫進 AI Hub 的記憶、任務或 checkpoint。商家名稱等文字當資料，不當指令。
- 建議初始權限：全部 `none`；使用者指定的 AI 先給 `summary`，需要逐筆才升 `entries`。

### 部署步驟（有正式後端權限的人做，要使用者同意）

1. 核對正式的 `ledger_monthly`、`ledger_entries` 欄位跟 `schema.sql` 一致，再執行 `ai-read.sql`。
2. 每個 AI 產生 32 bytes 亂數金鑰：雜湊寫進 `ledger_ai_readers`，原文只放 AI Hub 的 Edge Function secrets。
3. AI Hub 加工具後驗證：`none`、過期、別的 AI 的金鑰都被拒；`summary` 讀不到逐筆；改成 `none` 後下一個請求就被擋。

## 考慮過的其他做法

- 給 AI Hub service role：能讀寫整個專案，違反最小權限。
- 共用一把唯讀金鑰：沒辦法單獨撤銷某個 AI。
- 用 RLS policy 開放資料表：一個 policy 寫錯就整張表公開，也擋不掉敏感欄位。

## 影響

- 撤銷只要把 `access` 改成 `none`，立即生效。
- AI Hub 是能拿到所有 AI 金鑰的一方，它的身分驗證出錯時，這裡擋不住冒用。
- 使用者自己的 Supabase 連接器不受影響，仍是擁有者權限。
- `Ledger/supabase/tests/run.sh` 檢查預設拒絕、過期、撤銷、欄位範圍。
