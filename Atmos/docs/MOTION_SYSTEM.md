# Motion System 與 Wake 時間軸

## 原則

動畫只用在回饋、引導、維持空間脈絡；時間短、全部 spring、可以中斷，不用固定延遲串動畫（`DesignSystem/Motion.swift`）。

| 名稱 | 用途 | 參數 |
|---|---|---|
| `Motion.layout` | 卡片展開、順序改變 | spring 0.42 / 0.86 |
| `Motion.press` | 按壓縮放 0.975 | spring 0.25 / 0.7 |
| `Motion.chartMorph` | 逐時卡切模式 | spring 0.38 / 0.9 |
| `Motion.scene` | 天空換天氣 | easeInOut 1.2 s |
| `Motion.numeric` | 數字更新 | spring 0.35 / 0.9 |

減少動態效果時 `Motion.layout(reduceMotion:)` 改成 0.15 s 淡入。

## Haptics

`Haptics.selection()`：只在跨過一個有效時間點時給，45 ms 內最多一次（快速拖曳不會變成持續震動）。
`Haptics.impact()`：確認動作（加入地點）。設定可關（`haptics.enabled`）。

## Wake 時間軸（Bencho Wake slider 的原生移植，MIT）

物理在 `AtmosCore/WakePhysics.swift`（有單元測試），畫面在 `DesignSystem/Components/WakeTimeline.swift`。
原版 WakeSlider.tsx／CSS 沒有附在需求裡，實作依規格給的公式：

| 常數 | 值 |
|---|---|
| 刻度數 | 預設 36（12–64） |
| 靜止高度／寬／間距 | 20 pt／3 pt／4 pt（實際寬度依可用寬度縮） |
| 強度 I | 60 |
| 衰減 | 6.5／秒（指數） |
| 停止門檻 | 0.002 |

- 推力：`push = (1 − e^(−v/900)) · (I/60)`，v 是手指速度（pt/s），速度做 0.5/0.5 平滑。
- 每個被手指經過的刻度：`energy = min(1, max(energy, push))`。
- 每格：`energy *= e^(−6.5·dt)`，dt 上限 0.05 s；低於門檻歸零。
- 高度：`scale = 1 + energy · 1.6`，從中線往上下長，容器高 2.6 倍靜止高度。
- 全部靜止後 `TimelineView` 暫停（不空轉）。
- 慢慢拖：只有選取、填色；快拖：尾波跟著手指。
- **Wake 只是互動回饋，刻度高度不代表任何氣象數值**；資料畫在上方的圖表。

用在：一小時降雨（36 刻度對 6 段 10 分鐘）、詳細頁逐時、雷達影格、雷達透明度／速度（`WakeSlider`）。

## 天空場景（`Scene/WeatherScene.swift`）

晴、少雲、多雲、陰、夜晚、霧、小雨／雨／大雨、雷雨、日出日落金色時段。
`TimelineView(.animation(minimumInterval: 1/30))`＋`Canvas`；Reduce Motion、低電量、設定關閉、App 不在前景時暫停（畫靜態一格）。
雷達說正在下雨、但測站描述不是雨時，場景照雷達下雨。
