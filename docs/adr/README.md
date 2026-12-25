# 架構決策紀錄（ADR）

重大決定和「為什麼這樣做」寫在這裡，讓下一個 AI 或人不用重新推一次、也不會不小心推翻。

## 什麼時候要寫

- 新增第三方套件（`quality.py check` 的 D401 會要求 ADR 裡寫到套件的 `owner/repo`）
- 改架構：跨 App 共用、資料夾分層、資料存放位置、同步方式
- 改資料格式或跟後端、LiveContainer 的契約（`docs/api-contracts.md`）
- 改 CI、發佈流程、品質規則、這些規範文件本身的結構
- 改 Swift 語言模式、最低 iOS、Bundle ID、新增 extension

小修正、單一 App 內的功能細節寫在 `docs/apps/<app>.md` 就好，不用 ADR。

## 怎麼寫

1. 複製下面的範本成 `docs/adr/NNNN-<英文短名>.md`（編號接著最後一號）。
2. 跟程式改動放在同一個 PR，並加進下面的索引。
3. 決定被推翻時不刪舊的：舊的狀態改成「已取代（見 NNNN）」，新的寫「取代 NNNN」。

```markdown
# NNNN. 標題（一句話說決定了什麼）

- 狀態：提議中／已採用／已取代（見 NNNN）
- 日期：YYYY-MM-DD
- 範圍：哪些 App 或檔案

## 背景
為什麼要決定：問題、限制、使用者的要求。

## 決定
決定做什麼、不做什麼。

## 考慮過的其他做法
每個一兩句：是什麼、為什麼沒選。

## 影響
好處、代價、之後要注意的事、怎麼檢查有沒有被遵守。
```

## 索引

| 編號 | 標題 | 狀態 |
|---|---|---|
| [0001](0001-agents-md-single-source.md) | `AGENTS.md` 是所有 AI 共用規範的唯一來源 | 已採用 |
| [0002](0002-diff-based-quality-gate.md) | 品質檢查只擋新的技術債 | 已採用 |
| [0003](0003-quality-tooling.md) | 品質工具的選擇 | 已採用 |
| [0004](0004-leave-release-workflows.md) | 這次不改既有的發佈 workflow | 部分已取代（見 0012） |
| [0005](0005-independent-apps.md) | 各 App 是獨立專案，不建共用模組（補記） | 已採用 |
| [0006](0006-swiftdata-store-location.md) | SwiftData 一定指定檔案位置（補記） | 已採用 |
| [0007](0007-impeccable-skill-scripts.md) | Impeccable Skill 連同上游腳本一起收進 repo | 已採用 |
| [0009](0009-git-branch-pr-workflow.md) | 分支開發、Draft PR 與合併門檻 | 已採用 |
| [0012](0012-release-only-from-main.md) | 正式 release 只從 main 發佈，套件釘 commit | 已採用 |
| [0013](0013-enrecall-device-approval.md) | EnRecall iOS 將配對註冊與裝置授權分開 | 已採用 |
