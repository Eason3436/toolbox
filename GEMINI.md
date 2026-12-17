# GEMINI.md

給 Antigravity（及其他讀 `GEMINI.md` 的 Gemini 工具）的接手說明。使用者寫繁體中文，回覆也用繁體中文（台灣用語、全形標點）。

## 先讀這兩份

1. **`CLAUDE.md`**：完整的專案說明、各 App 現況、建置與發佈、限制與慣例、AI Hub 共同記憶規則。不只給 Claude，所有 AI 都照它做。**這個 repo 是公開的**，金鑰、專案網址、個人資料都不能進 repo。
2. **`AGENTS.md`**：Agent Skills 的完整使用規則與衝突處理。

## Agent Skills（專案層級）

Skill 只有一份，在 `.agents/skills/`（Antigravity 原生讀這個資料夾；來源、授權、審查紀錄見 `.agents/README.md`）。

| 情況 | 動手前先讀 |
|---|---|
| 新增或修改 Apple 原生 App 的介面（畫面、元件、導覽、版面、配色、字體、圖示、動畫、深色模式、Liquid Glass、Widget、Live Activity）、介面審查 | `.agents/skills/apple-design/SKILL.md` |
| 撰寫、修改或審查 Swift／SwiftUI 程式 | `.agents/skills/swiftui-pro/SKILL.md` |
| 介面廉價、AI 感、要「去 AI 味」；做網頁、HTML、Figma | `.agents/skills/de-ai-ui/SKILL.md` |

- 先完整讀 SKILL.md，再照它的說明只載入需要的 `references/`；同時碰到好幾種就都讀。回覆時用一句話說讀了哪些 Skill。
- Skill 的建議是檢查標準，不是改程式的授權：只改任務範圍內的東西，範圍外的問題列給使用者。

**優先順序（衝突時上面的贏）**：

1. 使用者這次明確的要求，以及 `CLAUDE.md` 的專案限制與使用者決定（SideStore、不加第三方套件、各 App 的 Swift 語言模式與最低 iOS 版本、已選定的配色主題等）。使用者要求違反 HIG 時照做，但先說明違反哪一條。
2. **Apple HIG：Apple 原生 App 的最高設計規範。** 需要原文時讀 `https://developer.apple.com/design/human-interface-guidelines/<頁面名稱>`（Skill 沒有附 Apple 原文）。
3. `apple-design` → 4. `swiftui-pro` → 5. `de-ai-ui`（原生 App 只用不違反 HIG 的部分：系統字型＋Dynamic Type、SF Symbols、`.monospacedDigit()`、系統間距與圓角、Liquid Glass 只在控制層、文案用繁體中文）。

細節（每個 Skill 跟專案衝突的地方）見 `AGENTS.md` 的「衝突時怎麼辦」。
