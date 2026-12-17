# AGENTS.md

給 Codex、Antigravity 和其他讀 `AGENTS.md` 的 AI 的接手說明。

使用者寫繁體中文，回覆也用繁體中文（台灣用語、全形標點）。

## 先讀 CLAUDE.md

這個 repo（`Eason3436/toolbox`）是使用者自用的 iOS App 合集。**完整的專案說明、各 App 的現況、建置與發佈流程、限制與慣例、AI Hub 共同記憶規則都在根目錄的 `CLAUDE.md`**，它不只是給 Claude 看的，所有 AI 都照它做。開始工作前先讀，特別是：

- 「分支」、「各 App 功能」裡你要改的那個 App
- 「建置與發佈」（沙盒沒有 Xcode，CI 就是編譯器）、「給使用者 IPA 的規則」
- 「限制與慣例」（SideStore 免費帳號、不加第三方套件、SwiftData 存放位置、使用者不付費 API 等）
- 「AI Hub 共同記憶」（開始前、工作中、結束前都要同步）
- **這個 repo 是公開的**：金鑰、專案網址、個人資料都不能進 repo（含 commit 訊息）

## Agent Skills（專案層級）

Skill 的原始檔只有一份，在 `.agents/skills/`（Codex、Antigravity 原生讀這裡；Claude Code 透過 `.claude/skills/` 的符號連結讀同一份）。來源、授權、審查紀錄、更新方法見 `.agents/README.md`。

| Skill | 檔案 | 什麼時候**一定要先讀** |
|---|---|---|
| `apple-design` | `.agents/skills/apple-design/SKILL.md` | 新增或修改任何 Apple 原生 App 的介面：畫面、元件、導覽、版面、配色、字體、圖示、動畫、觸覺回饋、深色模式、Liquid Glass、Widget、Live Activity、App Intents／Siri 的介面；介面審查、設計稿或截圖評論 |
| `swiftui-pro` | `.agents/skills/swiftui-pro/SKILL.md` | 撰寫、修改或審查 Swift／SwiftUI 程式（包含修 bug 和新功能，不只審查） |
| `de-ai-ui` | `.agents/skills/de-ai-ui/SKILL.md` | 使用者說介面廉價、塑膠感、AI 感、要「去 AI 味」、要更精緻；做網頁、HTML artifact、Figma 稿 |

讀法：

1. 任務碰到上表的情況，**動手前**先完整讀那個 SKILL.md，再照它的說明只載入需要的 `references/`（不要整個資料夾讀進來）。同時碰到好幾種就都讀，例如改 SwiftUI 畫面＝`apple-design`＋`swiftui-pro`。
2. 回覆時用一句話說這次讀了哪些 Skill。
3. Skill 的建議是**檢查標準，不是改程式的授權**：只改這次任務範圍內的東西；範圍外看到的問題（例如舊 API）列出來給使用者決定，不要順手改。

### 規範的優先順序（衝突時上面的贏）

1. **使用者這次明確的要求，以及 `CLAUDE.md` 記錄的專案限制與使用者決定**：SideStore 免費帳號的限制、不加第三方套件、各 App 的 Swift 語言模式與最低 iOS 版本、Bundle ID、資料存放位置、使用者已經選定的介面（配色主題、分頁列樣式等）。這些是技術限制和使用者的選擇，Skill 不能推翻。使用者的明確要求如果違反 HIG，照使用者的做，但要先說明違反 HIG 的哪一條、可能的代價。
2. **Apple Human Interface Guidelines（HIG）**：所有 Apple 原生 App（這個 repo 的每個 App，以及它們的 Widget、Live Activity、App Intents 介面）**最高的設計規範**。任何 Skill、個人偏好或「看起來比較好看」都不能蓋過 HIG。
3. `apple-design`：套用 HIG 的審查與改善方法（五個檢查面向、嚴重度、引用格式）。
4. `swiftui-pro`：Swift／SwiftUI 程式的正確性、現代 API、效能、無障礙。
5. `de-ai-ui`：去 AI 味的檢查清單。對原生 App **只用不違反 HIG 的部分**；網頁、HTML artifact 才能完整套用。

### HIG 原文

`apple-design` 沒有附 Apple 的 HIG 原文（Apple 的文字不在 MIT 授權範圍，repo 又是公開的）。需要引用或確認最新內容時，到 Apple 官方頁面讀：`https://developer.apple.com/design/human-interface-guidelines/<頁面名稱>`（例如 `buttons`、`tab-bars`、`layout`；頁面名稱對照在 `apple-design/SKILL.md` 的表格）。沒辦法連網時照 SKILL.md 的說明，標明引用沒有對照原文確認。引用用「頁面 › 標題」格式，原文引述每段少於 15 個字。

### 衝突時怎麼辦

**de-ai-ui 用在原生 App 時**（它原本是為網頁寫的）：

- 字型：用系統字型（SF Pro，中文由系統自動用蘋方-繁）和 Dynamic Type 文字樣式（`.body`、`.headline`…），**不要**指定 Inter、Plus Jakarta Sans、MiSans、PingFang SC 等字型。
- 數字對齊：`tabular-nums` 在 SwiftUI 是 `.monospacedDigit()`。
- 圖示：用 SF Symbols，**不要**換成 Lucide、Phosphor、Tabler（Ledger 已 vendor 的 PulsoIcon 例外，照原樣）。
- 間距、圓角：用系統元件的預設間距與同心圓角，不要硬套 8px 栅格和它的圓角階梯。
- 顏色：用語意色，或各 App 自己的配色檔（例如 Recap `Views/Theme.swift`、EnRecall `Color.er.*`），不要把整個 App 改成純灰。
- 材質：Liquid Glass 只放控制層，照 HIG，不要因為「去玻璃擬態」就拿掉系統的 Liquid Glass。
- 文案：它的詞庫是簡體中文；概念照用（去空話、去驚嘆號、去裝飾 Emoji），寫出來一律繁體中文、台灣用語。

**apple-design**：

- 它說「不要在 App 裡放外觀切換」。Recap、EnRecall、Ledger 的配色主題是使用者要的功能，**不要移除**；審查時最多提出建議。
- `pt-br-copy.md`（巴西葡萄牙文）、`web-build.md`（做網頁）跟原生 App 無關，不用讀。

**swiftui-pro**：

- 它預設 iOS 27、Swift 6.4。**不要**為了它改任何 App 的最低 iOS 版本或 Swift 語言模式（例如 Recap 刻意用 Swift 5 模式）；用新 API 要看該 App 的 deployment target 或加 `#available`，這也是 swiftui-pro 自己的規則。
- 「一個型別一個檔案」只用在新寫的程式，不要為此重構既有檔案。
- 「避免 UIKit」：既有的 UIKit 橋接（例如 Ledger 的 `SaveWave`）是刻意的，不要改。
- 「不要加第三方套件」跟專案規則一致。

## 新增 Skill

放進 `.agents/skills/<名稱>/`，在 `.claude/skills/` 建符號連結，再把觸發時機同步加到 `AGENTS.md`、`CLAUDE.md`、`GEMINI.md`。步驟見 `.agents/README.md`。不要全域安裝，也不要在 `.claude/skills/` 放另一份。
