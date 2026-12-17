# HealthMi（只有 workflow）

> 改這個 App 前先讀這份；共用規則（工作流程、品質檢查、限制）在根目錄 `AGENTS.md`。
> 內容是 2026-12-17 從 `CLAUDE.md` 原文搬來的，之後這個 App 的現況只更新這裡。

- 原始碼：（沒有原始碼，CI 直接 clone 上游）
- Workflow：`.github/workflows/healthmi.yml`

## 現況與決定

第三方開源 App [ShawnDiego/HealthMi](https://github.com/ShawnDiego/HealthMi)（Apache-2.0，小米運動健康 → Apple 健康）。`healthmi.yml` clone 上游、xcodegen、ad-hoc 簽 HealthKit entitlement 後打包。手動觸發時可用 `ref` 指定上游版本。注意：SideStore 免費帳號會把 HealthKit entitlement 拿掉。
