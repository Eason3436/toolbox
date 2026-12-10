import AtmosCore
import SwiftUI

/// 設定（從地點清單左上角進來）。
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Keys.self) private var keys
    @State private var confirmClear = false
    @AppStorage("scene.effects") private var sceneEffects = true
    @AppStorage("haptics.enabled") private var haptics = true
    @State private var notifyRain = Notifier.shared.rainEnabled

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("預報", selection: $model.preference) {
                    ForEach(SourcePreference.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                ForEach(Keys.Kind.allCases) { k in
                    NavigationLink {
                        KeyEditor(kind: k)
                    } label: {
                        LabeledContent(k.title, value: keys.value(k) == nil ? "未設定" : "已設定")
                    }
                }
            } header: {
                Text("資料來源")
            } footer: {
                Text("智慧選擇：一週與現在的天氣用中央氣象署，逐時曲線用 Open-Meteo 的最佳組合；中央氣象署沒有的項目（雲量、氣壓、能見度預報）由 Open-Meteo 補。每個數值的出處在詳細頁都看得到。金鑰只存在這支 iPhone 的鑰匙圈。")
            }

            Section {
                Toggle("下雨時顯示即時動態", isOn: $model.liveActivityEnabled)
                Toggle("快下雨時通知我", isOn: $notifyRain)
                    .onChange(of: notifyRain) { _, on in
                        Task {
                            if on, !(await Notifier.shared.requestAuthorization()) { notifyRain = false }
                            Notifier.shared.rainEnabled = notifyRain
                        }
                    }
            } header: {
                Text("提醒")
            } footer: {
                Text(RainActivity.isSupported
                     ? "沒有推播伺服器（免費側載），即時動態與通知都是打開 Atmos、資料更新時在 iPhone 上排好的：預計開始下雨前 5 分鐘通知一次。關著 App 很久，就不會有新的判斷。"
                     : "即時動態要裝在 LiveContainer 裡才會顯示（用 LiveContainer 的通用即時動態）。通知：預計開始下雨前 5 分鐘，只在打開 Atmos 更新資料時排定。")
            }

            Section {
                Toggle("天空動畫", isOn: $sceneEffects)
                Toggle("觸覺回饋", isOn: $haptics)
            } header: {
                Text("外觀與回饋")
            } footer: {
                Text("低電量模式、減少動態效果開著時，天空自動改成靜態。")
            }

            Section("流量") {
                LabeledContent("今天", value: Int64(Usage.shared.todayBytes).formatted(.byteCount(style: .file)))
                Button("清除快取資料", role: .destructive) { confirmClear = true }
            }

            Section("關於") {
                NavigationLink("資料來源與授權") { SourcesView() }
                NavigationLink("第三方授權") { ThirdPartyView() }
                NavigationLink("更新日誌") { ChangelogView() }
                LabeledContent("版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            }
        }
        .navigationTitle("設定")
        .confirmationDialog("清除快取資料？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                Task {
                    await Feed.shared.clear()
                    await model.refresh(force: true)
                }
            }
        } message: {
            Text("下次更新會重新下載測站、預報、雷達等資料。")
        }
    }
}

/// App 內的第三方授權（完整文字在 repo 的 Atmos/ThirdPartyNotices.md）。
private struct ThirdPartyView: View {
    var body: some View {
        List {
            Section {
                Text("時間軸與滑桿的 Wake 互動移植自 Bencho 的 Wake slider（React／CSS 版），依 MIT 授權。\n\nCopyright (c) 2026 Lorenzo Cabra\n\nPermission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:\n\nThe above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.\n\nTHE SOFTWARE IS PROVIDED \"AS IS\", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.")
                    .font(.footnote)
            } header: {
                Text("Bencho Wake slider")
            }
            Section("Open-Meteo") {
                Text("天氣資料由 Open-Meteo.com 提供，以 CC BY 4.0 授權。Atmos 是個人非商業使用，符合免費 API 的條件。")
                    .font(.footnote)
            }
        }
        .navigationTitle("第三方授權")
    }
}

private struct KeyEditor: View {
    var kind: Keys.Kind
    @Environment(Keys.self) private var keys
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        Form {
            Section {
                SecureField(kind.title, text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text(kind.help)
            }
            Section {
                Link("前往申請", destination: kind.signupURL)
                if keys.value(kind) != nil {
                    Button("移除", role: .destructive) {
                        keys.set(kind, nil)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(kind.title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("儲存") {
                    keys.set(kind, text)
                    Task { await model.refresh(force: true) }
                    dismiss()
                }
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .sensoryFeedback(.success, trigger: keys.value(kind))
    }
}

/// 規劃書要求：資料來源、授權、更新頻率、估計方法都要看得到。
private struct SourcesView: View {
    var body: some View {
        List {
            Section("中央氣象署（政府資料開放授權條款第 1 版）") {
                row("鄉鎮天氣預報", "F-D0047 系列 · 3 天（逐 1／3 小時）與 1 週（12 小時）")
                row("雷達合成回波", "O-A0059-001 · 每 10 分鐘，只下載你附近約 50 公里")
                row("1 小時雷達定量降雨預報", "F-B0046-001 · 每 10 分鐘，只有 1 小時累積量")
                row("自動氣象站、局屬氣象站", "O-A0001-001、O-A0003-001")
                row("自動雨量站", "O-A0002-001 · 附近有回波時才下載")
                row("天氣警特報", "W-C0033-001（縣市）、W-C0033-002（官方全文）")
                row("雷達地圖", "O-A0059-001 最新與歷史（history/Observation），全台 2.5 公里取樣；O-B0045-001 過去 1 小時雨量；F-B0046-001")
            }
            Section("Open-Meteo（CC BY 4.0）") {
                row("逐時、每日預報", "best_match 或 ECMWF IFS 0.25°；補充雲量、氣壓、能見度、紫外線、陣風。依設定的預報來源使用")
            }
            Section("環境部") {
                row("空氣品質指標（AQI）", "AQX_P_432 · 每小時")
            }
            Section("App 自己的估計") {
                row("一小時降雨", "用前後 30 分鐘兩張雷達圖估計雨區移動，往後外延 60 分鐘；回波用 Z = 200R^1.6 換成雨強。不處理雨區生成、消散與地形。")
                row("雨強分級", "小雨 < 2.5、中雨 < 10、大雨 < 50、豪大雨 ≥ 50 mm/h，是 App 自訂，不是 CWA 的大雨／豪雨特報（那是 24 小時累積雨量）。")
                row("日出日落", "用天文公式在 iPhone 上計算，跟 CWA 公布的時間差 2 分鐘內。")
                row("雷達未來一小時", "雷達地圖的「+10～+60 分鐘」是 App 把最新一張整體平移的估計，不是中央氣象署的預報。")
                row("露點", "用氣溫與相對濕度（Magnus 公式）計算。")
            }
        }
        .navigationTitle("資料來源與授權")
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
