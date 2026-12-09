import SwiftUI

/// 更新日誌：每次更新在最上面加一筆，並同步改 project.yml 的 MARKETING_VERSION
struct ChangelogView: View {
    private struct Entry: Identifiable {
        var id: String { version }
        let version: String
        let date: String
        let items: [String]
    }

    private let entries: [Entry] = [
        Entry(version: "0.1.0", date: "2026-12-09", items: [
            "第一版（規劃書 Phase 1）：連接 Notion（Internal Integration Token，存在鑰匙圈）",
            "首頁、工作區、搜尋、設定四個分頁，各自保留瀏覽位置",
            "原生閱讀器：標題、清單、待辦、摺疊、引用、提示、程式碼、表格、圖片、附件、子頁面；不支援的區塊原樣保留並提示",
            "本機快取：打開就先顯示，背景檢查新版本；圖片存到本機，離線也能讀",
            "Safari 式摘要：標題下面一行，點開用裝置端 Apple Intelligence 生成，可停止、重新生成、拷貝；筆記改了會標示過期",
            "搜尋：本機全文索引（中文也能找）＋系統語意搜尋，顯示搜尋範圍與更新時間",
            "還沒連接時有示範資料可以先試",
        ]),
    ]

    var body: some View {
        List(entries) { entry in
            Section {
                ForEach(entry.items, id: \.self) { Text($0).font(.subheadline) }
            } header: {
                Text("\(entry.version) · \(entry.date)")
            }
        }
        .navigationTitle("更新日誌")
    }
}
