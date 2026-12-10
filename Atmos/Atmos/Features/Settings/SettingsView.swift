import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Keys.self) private var keys
    @State private var confirmClear = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Toggle("下雨時顯示即時動態", isOn: $model.liveActivityEnabled)
                } header: {
                    Text("即時動態")
                } footer: {
                    Text(RainActivity.isSupported
                         ? "快下雨、正在下雨時在動態島和鎖定畫面倒數。沒有推播伺服器，所以只有打開 Atmos、資料更新時才會開始或更新；超過預估時間會標成過時。"
                         : "Atmos 的即時動態要裝在 LiveContainer 裡才會顯示（用 LiveContainer 的通用即時動態）。")
                }

                Section {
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
                    Text("金鑰只存在這支 iPhone 的鑰匙圈，不會上傳到任何地方。")
                }

                Section("流量") {
                    LabeledContent("今天", value: Int64(Usage.shared.todayBytes).formatted(.byteCount(style: .file)))
                    Button("清除快取資料", role: .destructive) { confirmClear = true }
                }

                Section("關於") {
                    NavigationLink("資料來源與授權") { SourcesView() }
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
                Text("下次更新會重新下載測站、預報等資料。")
            }
        }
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
                row("天氣警特報", "W-C0033-001")
            }
            Section("環境部") {
                row("空氣品質指標（AQI）", "AQX_P_432 · 每小時")
            }
            Section("App 自己的估計") {
                row("一小時降雨", "用前後 30 分鐘兩張雷達圖估計雨區移動，往後外延 60 分鐘；回波用 Z = 200R^1.6 換成雨強。不處理雨區生成、消散與地形。")
                row("雨強分級", "小雨 < 2.5、中雨 < 10、大雨 < 50、豪大雨 ≥ 50 mm/h，是 App 自訂，不是 CWA 的大雨／豪雨特報（那是 24 小時累積雨量）。")
                row("日出日落", "用天文公式在 iPhone 上計算，跟 CWA 公布的時間差 2 分鐘內。")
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
