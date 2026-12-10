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
        Entry(version: "2.0.0", date: "2026-12-10", notes: [
            "全新首頁：跟著天氣、日出日落變化的天空動畫（低電量、減少動態效果時改靜態），大氣溫、高低溫、體感",
            "左右滑換地點；底部左邊雷達地圖、中間頁碼、右邊地點清單（設定移到地點清單裡）",
            "一小時降雨卡：快下雨、下雨中時放大並排到前面，沒雨時縮成一行；拖曳時間軸看每 10 分鐘的估計雨強",
            "逐時預報可切換天氣／降雨機率／雨量／風，日出日落插在時間中間；中央氣象署 3 小時一段的降雨機率照實畫成一段",
            "一週預報用同一個溫度刻度，今天有「現在」的點；點一天看那天的詳細",
            "新的數值卡：空氣品質、風向羅盤、紫外線、濕度與露點、日出日落、體感溫度、氣壓趨勢、能見度、今天雨量",
            "每一項都有詳細頁：切換項目、選日期、一天的曲線、拖曳時間軸逐時讀值、說明與資料來源",
            "雷達地圖：過去兩小時＋App 外延的未來一小時、播放、圖層（回波／過去 1 小時雨量／未來 1 小時雨量）、透明度與速度、點地圖看回波與加入地點",
            "警特報顯示中央氣象署官方全文",
            "新增 Open-Meteo（CC BY 4.0）補充逐時資料；設定可選預報來源（智慧選擇／中央氣象署／Open-Meteo／ECMWF）",
            "正在下雨而且雨勢會變大時，即時動態顯示「雨勢會變大」",
            "快下雨時可以通知（開始前 5 分鐘，在打開 App 時排定）",
            "時間軸、滑桿用 Wake 互動（移植自 Bencho，MIT）",
        ]),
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
