# 介面規範（UI Design System）

所有 App 都是 Apple 原生 App。**Apple Human Interface Guidelines（HIG）是最高設計規範**；這份只整理這個 repo 怎麼套用 HIG、各 App 的配色和元件放在哪裡。動介面前先讀 `apple-design` Skill（`AGENTS.md`「Agent Skills」），衝突時的優先順序也照那一節。

## 共同原則

- **原生優先**：用系統元件（`List`、`Form`、`NavigationStack`、`TabView`、`.sheet`、`Menu`、`ContentUnavailableView`），不要自己畫一套看起來像系統的元件。分頁列用原生的。
- **字型**：系統字型＋Dynamic Type 文字樣式（`.body`、`.headline`…）。不指定 Inter、MiSans 等字型；數字對齊用 `.monospacedDigit()`。
- **圖示**：SF Symbols。例外：Ledger、LedgerMagnet vendor 的 PulsoIcon（只放用到的，在 `Vendor/`）、AI Hub 的 AI 品牌標誌（來源與授權見 `AIHub/README.md`）。
- **顏色**：語意色或各 App 自己的配色檔（下表）。畫面程式碼不要散落十六進位色碼。
- **間距、圓角**：系統元件的預設間距、同心圓角。App 自己有間距常數的（AI Hub `HubSpacing`／`HubRadius`）就用常數。
- **材質**：Liquid Glass 只放在控制層（工具列、浮動按鍵、輸入列），內容層不用玻璃。
- **深色模式**：每個畫面都要在淺色、深色下看過；有規定 `#Preview` 的 App（EnRecall 每個畫面淺色、深色兩個）照做。
- **無障礙**：Dynamic Type 放大不截斷、VoiceOver 標籤、點擊區域至少 44×44 pt、不只靠顏色傳達狀態。
- **方向與語系**：leading／trailing，不用 left／right；方向性圖示要能 RTL 鏡像；數字、金額、日期用 `formatted()`／`FormatStyle`。
- **動畫**：有目的、短、可以中斷（spring／`withAnimation`），不用固定延遲串動畫；尊重「減少動態效果」。
- **觸覺回饋**：`sensoryFeedback`／`UIFeedbackGenerator`，跟視覺事件同步，不要過度使用。
- **文案**：繁體中文台灣用語、全形標點；安靜、具體，不寫空話、驚嘆號、裝飾 Emoji，少用「AI」字眼（使用者偏好）。空狀態一句話就好。
- **App 圖示**：Icon Composer 格式（`AppIcon.icon`，Liquid Glass）。
- 使用者選定的介面（配色主題、分頁列樣式、版面）是專案決定，Skill 不能推翻；`apple-design` 說「不要 App 內外觀切換」，但 Recap、EnRecall、Ledger 的配色主題是使用者要的，不要移除。

## 各 App 的配色與元件

| App | 顏色放哪裡 | 規則 |
|---|---|---|
| Toolbox | `Toolbox/Views/Theme.swift`（`Color.tb*`，Asset Catalog 同名 Color Set） | 用 `Color.tb*` |
| Recap | `Recap/Recap/Views/Theme.swift`（`AppPalette` 9 組、`ThemeStore`、`Theme.bg/card/accent…`） | **顏色只寫在這個檔案**；List／Form 用 `.themedList()`＋`.listRowBackground(Theme.card)`。`quality.py check` 對其他檔案的新色碼發警告（SW308） |
| Ledger／LedgerMagnet | `Ledger/Ledger/Models/Theme.swift`（12 組配色＋自訂） | 主題色從 `Theme` 取 |
| EnRecall（Lexi） | Asset Catalog colorset，`Color.er.*`（`DesignSystem/Theme.swift`），色票由 `EnRecall/scripts/palettes.py` 產生 | **畫面程式碼不准有 hex、`Color.white`、`Color.black`**（`quality.py check` 擋，SW308）；要改色改腳本重跑，不手改 colorset；主題色只給主要按鍵、評分、狀態 |
| Sweep | 系統色；照片分頁整個用深色配色 | 共用元件在 `Features/Shared/` |
| DrivePlayer | 系統色＋海報主色 | — |
| Atmos | 系統色 | — |
| AI Hub | `AIHub/AIHub/DesignSystem/`（`HubTheme`、`HubSpacing`、`HubRadius`、`HubComponents`、`HubSkeleton`、`HubTimestamp`、`MarkdownView`） | 新元件放這裡，畫面不重複寫一份 |
| Screenshots | 系統色 | — |

## 介面審查

改介面的 PR 照 `docs/quality/review-checklist.md` 的「介面」一節檢查，並附淺色、深色截圖（模擬器或 CI artifact）。範圍外看到的 HIG 問題列給使用者，不順手改。
