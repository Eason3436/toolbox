import SwiftUI

/// 更新日誌：每次更新在最上面加一筆，並同步改 project.yml 的 MARKETING_VERSION。
struct ChangelogView: View {
    private struct Entry: Identifiable {
        var version: String
        var date: String
        var notes: [String]
        var id: String { version }
    }

    private let entries: [Entry] = [
        Entry(version: "0.1.0", date: "2026-12-10", notes: [
            "第一版：今日頁（目前天氣、警特報、接下來一小時降雨、逐時與 3 小時預報、一週、空氣品質、紫外線、風、濕度、日出日落）",
            "接下來一小時降雨：雷達回波外延，每 10 分鐘一格，附開始／停止的時間範圍與信心",
            "快下雨、下雨中時在動態島與鎖定畫面倒數，並畫出接下來每 10 分鐘的雨（LiveContainer 的通用即時動態）",
            "地點：目前位置＋手動加入的鄉鎮",
            "離線時顯示上次的資料",
        ]),
    ]

    var body: some View {
        List(entries) { e in
            Section {
                ForEach(e.notes, id: \.self) { Text($0) }
            } header: {
                Text("\(e.version) · \(e.date)")
            }
        }
        .navigationTitle("更新日誌")
    }
}
