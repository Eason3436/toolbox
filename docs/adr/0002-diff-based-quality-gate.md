# 0002. 品質檢查只擋新的技術債

- 狀態：已採用
- 日期：2026-12-17
- 範圍：`scripts/quality/`、`.github/workflows/quality.yml`

## 背景

2026-12-17 的全 repo 審計（`docs/quality/baseline.md`）有約 14.5 萬行 Swift、上千筆格式差異、126 個強制解包、13 個 `try!`、幾個循環依賴。如果用「全 repo 零違規」當 CI 條件，所有正常開發都會被歷史問題擋住；一次修完又等於大量改寫正常運作的程式，風險比問題本身大。

## 決定

- `quality.py check` 只看**這次新增或修改的行**（跟 merge base 的 `git diff -U0`，含改名和還沒追蹤的檔案）。舊程式的問題不會讓 CI 失敗。
- 規則分兩級：錯誤（error）讓 CI 失敗，只放「新增就一定是錯」的事（`try!`、SwiftData 預設位置、副本不一致、提交 `.xcodeproj`／機密、新 workflow 沒權限設定等）；警告（warning）只提示，交給審查判斷。
- 要例外時在程式裡寫 `quality-ignore: <規則> <原因>`，原因必填，PR 上看得到。
- 全 repo 的數字放在 `docs/quality/baseline.json`，每週排程比較；變差的才處理。歷史問題整理成 `docs/quality/tech-debt.md`，依優先度慢慢修。

## 考慮過的其他做法

- **基準檔（baseline file）列出所有舊違規、只擋不在檔裡的**：要維護一個很大的清單，程式一移動行號就失效。
- **全 repo 零違規**：擋住所有開發。
- **只有警告、不擋**：新的 `try!`、SwiftData 預設位置這種會掉資料的問題還是會進來。

## 影響

- 改到舊檔案的某一行時，那一行要符合新規則（「動到就順便修好那一行」），但不用修整個檔案。
- 機密掃描（gitleaks）例外：看的是這個分支所有新 commit，不只最後的 diff，因為刪掉的機密還留在歷史裡。
- 規則和例外寫在 `docs/quality/README.md`；改規則要更新測試（`scripts/quality/tests/`）。
