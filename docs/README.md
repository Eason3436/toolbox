# 文件

所有 AI 共用的規範在根目錄的 `AGENTS.md`（`CLAUDE.md`、`GEMINI.md` 引用它）。這個資料夾放規範引用的細節。

| 檔案 | 內容 | 什麼時候讀 |
|---|---|---|
| `apps/<app>.md` | 各 App 的現況、使用者的決定、檔案位置 | 改那個 App 之前 |
| `architecture.md` | 整體架構、各 App 技術設定、分層、資料存放、LiveContainer 整合、已經有的實作 | 跨 App 的改動、新增功能前 |
| `design-system.md` | HIG 的套用方式、各 App 的配色檔與元件 | 改介面前 |
| `api-contracts.md` | 跟 LiveContainer、後端、使用者檔案之間的格式與規則 | 改資料格式、後端呼叫前 |
| `adr/` | 架構決策紀錄（為什麼這樣做） | 想推翻既有做法前；做了重大決定後寫一份 |
| `quality/README.md` | 品質檢查指令、規則、例外、工具、CI | PR 前 |
| `quality/review-checklist.md` | Code Review 清單 | 審查 PR 時 |
| `quality/tech-debt.md` | 技術債清單與優先度 | 排計畫、改到相關程式時 |
| `quality/baseline.md`、`baseline.json` | 全 repo 審計的基準數字（`quality.py audit --write` 產生，不要手改） | 每週審計比較用 |

各 App 資料夾的 `README.md`（Screenshots、Sweep、DrivePlayer、Atmos、AI Hub、LiveContainer、EnRecall）有更細的檔案表和驗收步驟；後端規格在 `EnRecall/supabase/DEPLOY*.md`、`AIHub/docs/`。

寫文件的規則：繁體中文台灣用語、全形標點；不放金鑰、後端網址、個人資料、設計畫布連結（畫布連結在 AI Hub）；跟程式不一致時以程式為準，順手修文件。
