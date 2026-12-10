# Atmos Design System 2.0

程式在 `Atmos/DesignSystem/`。顏色、間距、字級只寫在這裡；畫面用語意名稱。

## Typography（`AtmosFont`）

| 用途 | 字 |
|---|---|
| 主氣溫 | 系統字 thin、等寬數字，`@ScaledMetric` 92 pt（規格 80–96） |
| 卡片主要數值 | `.title` medium／`.largeTitle` medium，等寬數字 |
| 卡片標題 | `.subheadline` semibold，次要色，前面一個 SF Symbol |
| 次要文字 | `.subheadline`、`.footnote` |

全部跟著 Dynamic Type。

## Color（`AtmosColor`）

- 文字：疊在天空上一律白色系（主要 100%、次要 72%、第三 50%），細線 14%。
- 降雨：藍到青（`rainLight`／`rain`／`rainDeep`），降雨機率 `probability`。
- 警示：特報 `advisory`（琥珀）、警報 `warning`（紅）。這是 App 的嚴重度色，不是官方色。
- 估計資料：`estimate`（淡青）＋文字標「估計」，形狀或文字一定有，不只靠顏色。
- 氣溫色帶 `temperature(_:)`：0 °C 藍 → 35 °C 紅，用在一週區間條、詳細頁曲線。
- 官方色：AQI（環境部）、紫外線（WHO／CWA）、雷達 dBZ（從 CWA 雷達圖實測反推，見 RADAR_ENGINE.md）。

## Spacing／Radius

頁面左右 20、卡片間距 12、卡片內距 16（小卡 14）、卡片圓角 24、控制項 22、小元件 14。
底部浮動列高度 76，內容底部留白。

## Materials

- **卡片不用模糊材質**：背景是 30 fps 的天空動畫，模糊會一直重算。卡片＝`sceneTint`（隨天空換）42% 不透明＋0.6 pt 漸層細邊（`AtmosCard`）。
- **Liquid Glass 只用在控制層**：底部列的圓鈕、雷達地圖的浮動控制、時間軸面板（`.buttonStyle(.glass)`、`.glassEffect`）。

## 卡片與頁面

首頁順序：地點 → 氣溫 → 天氣 → 高低溫 → 體感 → 警特報 → 一小時降雨 → 逐時 → 一週 → 空氣品質 → 雷達 → 數值卡 → 資料來源。
動態：`rainIsRelevant`（快下雨、正在下、變大、減弱）時降雨卡變完整版、雷達緊接在下；沒雨時降雨卡一行。
警特報永遠在最上面、不收合；過舊、缺資料、示範資料一定有標示。

## Accessibility

- 每張卡 `accessibilityElement(children: .combine)`，標題 `.isHeader`。
- Wake 時間軸是 adjustable：上下滑一次跳一個有效時間（36 刻度的降雨時間軸一次跳一段 10 分鐘）。
- 減少動態效果：天空靜止、Wake 不彈、版面換位用 0.15 s 淡入。
- 低電量模式：天空靜止。
- 方向用 leading／trailing；數字、時間全用 `FormatStyle`。
