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
        Entry(version: "0.2.1", date: "2026-12-10", items: [
            "移除待辦功能：擷取待辦事項、首頁今日待辦、搜尋的「未完成待辦」、設定的待辦資料庫",
            "筆記裡的待辦方塊照常顯示、編輯，閱讀時一樣可以勾",
        ]),
        Entry(version: "0.2.0", date: "2026-12-09", items: [
            "可以編輯了（規劃書 Phase 2）：點右上角鉛筆編輯文字、標題、清單、待辦，Enter 新增一行、在開頭刪除和上一行合併，可以轉換區塊類型、刪除後 5 秒內復原",
            "App 不認得的區塊（表格、同步區塊等）在編輯時鎖起來原樣保留，不會被改掉",
            "閱讀時也能直接勾待辦；資料庫可以新增項目、改屬性（文字、數字、核取、日期、狀態、選項、多選）",
            "離線也能改：修改先存在 iPhone，連線後依序送出；Notion 那邊也改過時會請你選保留哪一份，或兩份都留",
            "摘要改成一張卡片，生成時邊框會轉動；⋯ 選單可以換摘要形式",
            "擷取待辦事項：用裝置端模型從筆記找出要做的事，附原句和期限，確認後才加到這頁或待辦資料庫",
            "首頁改成卡片：今日待辦（到期的資料庫項目＋最近筆記裡沒勾的待辦）、收藏、最近編輯、最近瀏覽；右上角直接寫新筆記",
            "搜尋看得懂「上週的辯論筆記」「最近未完成待辦」這種句子，會顯示怎麼解讀，也可以改回只用關鍵字",
            "設定可以選新增筆記的位置、待辦資料庫和日期欄位",
        ]),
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
