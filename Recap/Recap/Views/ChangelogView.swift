import SwiftUI

/// 每次更新的日期與內容。新的放最上面。
enum Changelog {
    struct Entry: Identifiable {
        let date: String
        let title: String
        let items: [String]
        var id: String { date + title }
    }

    static let entries: [Entry] = [
        Entry(date: "2026-12-16", title: "1.9.0 只留重點、中文課也能看最近重點", items: [
            "不再製作詳細課程筆記，課堂只整理重點摘要（以前做好的筆記還看得到）",
            "中文課上課中按 ✨「最近 15 分鐘重點」：會先把最近 15 分鐘的錄音切成幾段、同時在手機上轉成文字，再送去整理重點；再按一次只轉上次之後的新錄音。下課後一樣會完整轉文字",
            "移除 Muse 同步和「Muse」整理選項；Supabase 專案網址、publishable key 和連線改到「設定 → AI Hub 同步」，原本填的不用重填",
        ]),
        Entry(date: "2026-12-16", title: "1.8.0 同步課堂到 AI Hub", items: [
            "設定 → AI Hub 同步：把課堂送到 AI Hub，其他 AI 也讀得到。用「Muse 同步」那組專案和這支手機的私人 Token，不用另外登入",
            "只傳課堂的科目、日期、標題、錄音編號、Claude 校正版逐字稿（附版本）、課堂筆記和重點；不傳錄音檔、原始辨識，也不傳全天錄音",
            "可以打開「課堂整理好後自動同步」：轉好文字、校正完、筆記做好就自動送；也可以一次補傳舊課，或在課堂頁最下面單獨同步、重試",
            "「測試連線」會確認 AI Hub 收得到；同步過而且內容沒變的課不重傳，重送只會更新、不會多一筆。沒有網路或失敗時不影響閱讀和播放",
        ]),
        Entry(date: "2026-12-06", title: "1.7.1 校正版更乾淨", items: [
            "Claude 校正時會清掉沒有意思的口頭禪、贅字、重複的話和看不懂的雜訊；整句都是雜訊的不顯示（切到「原文」還看得到）。上課內容、數字、作業和考試資訊不會刪",
            "標點一律用全形（，。？！）",
            "問號只標重要但聽不清的詞（術語、數字、人名、作業或考試），句子其他部分照樣校正；點問號會說明是什麼意思",
            "用舊規則校正過的課，逐字稿上方會出現「重新校正」",
        ]),
        Entry(date: "2026-12-06", title: "1.7.0 逐字稿校正、多個錄音檔", items: [
            "用 Claude 時，轉好的逐字稿會自動逐句校正錯字、標點和術語（例如「膜正三價」→「錳正三價」），不翻譯、不摘要；不確定的句子保留原文並標「待核對」",
            "原始辨識一直保留：逐字稿上方的「原文」打開看原始辨識、關掉看校正版；校正中可以取消，失敗可以重試，不影響播放",
            "已經錄好的課和錄音可以從更多選單「AI 校正逐字稿」，直接用現有的逐字稿，不用重新辨識",
            "新的重點、筆記、追問會用校正版；之前做好的筆記不會被覆蓋，可以自己按「重新整理」",
            "第一次校正前會問一次：逐字稿文字會送到 Claude，錄音檔不會上傳",
            "匯入錄音檔可以一次選多個檔案，拖動調整順序，合成同一堂課；顯示每個檔案的長度、總長，讀不到或重複的檔案會標出來，按取消不會留下任何資料",
            "多個檔案的課：時間接著算（第一個 30 分鐘，第二個的 00:10 就是 30:10），播放器自動接下一個；點逐字稿的時間從那裡播",
            "每個檔案各自轉文字，失敗的可以單獨重試；還有檔案沒轉好時重點會標「不完整」，補齊後自動重新整理",
            "移除「加到提醒事項」和提醒事項權限；待辦一樣看得到，有日期的還是可以加到行事曆",
        ]),
        Entry(date: "2026-12-06", title: "兩組新配色", items: [
            "設定 → 外觀 → 配色新增「陶土」（焦糖、蜜桃、長春花藍、開心果綠配深青）和「港灣」（午夜藍、青、鼠尾草灰、橄欖配霧白），跟 Lexi 同一組顏色",
        ]),
        Entry(date: "2026-12-02", title: "在 LiveContainer 裡顯示即時動態", items: [
            "裝在 LiveContainer 裡時，錄音的即時動態改用 LiveContainer 的格式，一樣會出現在動態島和鎖定畫面",
            "LiveContainer 裡的即時動態沒有暫停、停止按鈕，點一下會打開 Recap",
        ]),
        Entry(date: "2026-12-02", title: "追問換新樣子", items: [
            "追問頁改成跟 EnRecall 助理一樣的版面：上面一層淡淡的主題色漸層，中間一句話，輸入框上面一排可以橫滑的建議（依課堂、某一天或最近幾天換內容）",
            "標題點一下可以切換範圍（那天、最近 7 天、最近 30 天），右上角開新對話",
            "回答的粗體、條列照格式顯示；出錯時可以直接重試",
        ]),
        Entry(date: "2026-12-02", title: "修正匯入選不到檔案", items: [
            "匯入錄音檔、匯入筆記和從備份還原的檔案選擇器改成先複製一份到 App 裡，在 LiveContainer 裡也點得到檔案",
            "匯入錄音檔的上課時間預設取檔案的建立或修改時間裡比較早的那個",
        ]),
        Entry(date: "2026-12-02", title: "上課專注畫面與老師提問", items: [
            "非中文授課時螢幕不會自動熄掉",
            "15 秒沒碰螢幕會進專注畫面：藏起導覽列、分頁列和控制列，只留中英字幕和「最近 15 分鐘重點」，背景改成 OLED 純黑省電；碰一下就回來",
            "課堂的「最近 15 分鐘重點」會找出老師問的問題並給參考答案，放在「老師提問」區塊；英文問題同時附英文回答",
        ]),
        Entry(date: "2026-12-02", title: "字幕放大中文、重點接續", items: [
            "上課的字幕模式改成中文翻譯放大、英文原文小字放在下面",
            "「最近 15 分鐘重點」再按一次時，只送出上次之後新增的內容，把新內容併進原本的重點；沒有新內容就直接沿用，不再重新摘要",
            "用 Claude 時，最近 N 分鐘重點、每段錄音的重點和追問的關鍵詞改用 Claude Haiku 5.5；用量花費依模型分開計價",
        ]),
        Entry(date: "2026-12-02", title: "非中文授課開關", items: [
            "課表上有課的時段，「非中文授課」開關又可以切換了：課表只決定預設（英文課開、其他課只錄音），手動切換只影響今天這一節",
        ]),
        Entry(date: "2026-12-02", title: "Claude", items: [
            "設定 → 整理筆記與摘要 → 新增 Claude：貼上自己的 API Key，整理重點、課程筆記、每日摘要和追問改用 Claude Sonnet 5.5",
            "只送逐字稿文字，不送錄音檔；筆記用串流接收，長筆記不會逾時",
            "追問先在手機上找出最相關的片段才送出，可以設定每次最多帶入多少 tokens（4K～32K），上一題只帶開頭幾十個字",
            "設定頁顯示這支手機累計用了多少 tokens 和約略花費",
        ]),
        Entry(date: "2026-12-02", title: "紀錄頁與配色修正", items: [
            "最近三週的月曆格子不會再被擠成「…」，也不會多一個箭頭；上課的時間也算進顏色深淺",
            "只有上課的日子用課名當標題，不再顯示「沒有全天錄音」和「0 段」",
            "配色縮圖改成用那組配色畫的小預覽（底色、錄音卡、色帶），比較容易分辨；選中的打勾",
            "上課畫面下面的控制列跟分頁列分開一點，不再疊在一起",
        ]),
        Entry(date: "2026-12-02", title: "介面重新設計與配色", items: [
            "今天頁改成方塊：最上面是深色錄音卡，下面是一天的色帶（哪些時段在對話、上課，紅線是現在）、Recap、待辦和下一節課、追問",
            "時間軸改成一張張卡片：時間・長度、標題、摘要可展開，提到的待辦直接在卡片裡加到提醒事項；有日期的可以加到行事曆。課堂也放進時間軸",
            "上課畫面分「閱讀」和「字幕」：閱讀以中文翻譯為主、最新一句加大；字幕是深色底大字，只顯示最新幾句。上方隨時切換，預設在設定 → 外觀",
            "設定 → 外觀：9 組配色（系統、Nord、Rosé Pine、Everforest、Flexoki、Gruvbox、Solarized、Iceberg、Melange），每組都有淺色和深色，可以固定淺色或深色",
            "紀錄頁最上面加最近三週的熱度月曆，每天下面一條小色帶",
            "追問的回答和出處放進同一張卡片",
        ]),
        Entry(date: "2026-11-12", title: "思考中的光球", items: [
            "整理重點、轉文字、追問和課程筆記的轉圈圈換成點狀光球，每種工作有自己的動畫",
            "開啟「減少動態效果」時光球會停在靜止畫面",
        ]),
        Entry(date: "2026-11-06", title: "移除小米健康同步", items: [
            "免費開發者帳號拿不到 Apple 健康權限，捷徑也寫不進睡眠分期，先拿掉這個功能",
        ]),
        Entry(date: "2026-11-06", title: "即時波形、15 分鐘摘要與備份", items: [
            "動態島外面的波形改成即時的，每秒跟著實際音量跳動",
            "即時動態和動態島加回「最近 15 分鐘摘要」按鈕",
            "設定 → 儲存空間與備份：把所有紀錄、筆記、課表和設定匯出成一個備份檔，之後可以全部還原（可選擇包含錄音檔）",
        ]),
        Entry(date: "2026-11-06", title: "儲存空間、動畫與即時動態", items: [
            "儲存空間改成用量長條圖，分全天錄音、課堂錄音、文字與筆記、學習記憶",
            "可以一次匯出所有文字紀錄",
            "動畫改成系統原生的平滑過場，數字變動會滾動",
            "即時動態與動態島照系統計時器和語音備忘錄的樣式重做：左邊圓形暫停與停止，右邊大計時，秒數滾動",
            "停止錄音後即時動態顯示「錄音已儲存」和總長度，15 分鐘後自動消失",
            "紀錄頁：分類切換固定在上方，課堂依日期分組",
            "設定最下面新增更新日誌",
            "照 Apple 設計規範調整：設定子頁標題一致、字級跟著系統字體大小、只有圖示的按鈕補上 VoiceOver 名稱、開啟「減少動態效果」時改用淡入淡出",
            "Siri 和捷徑的結果改成卡片：開始、暫停、繼續錄音時可以直接在卡片上暫停或停止；今日 Recap 和最近幾分鐘重點會顯示重點與待辦",
        ]),
        Entry(date: "2026-11-06", title: "介面重新整理", items: [
            "設定分成 AI、錄音與辨識、資料三組",
            "課堂頁最上面顯示現在這節課和開始按鈕，下面列出今天的課",
            "「歷史」改名「紀錄」，可以搜尋",
        ]),
        Entry(date: "2026-11-06", title: "Muse", items: [
            "AI 模型新增 Muse；選了 Muse 就不再用 Gemini 或 Apple Intelligence 寫筆記和摘要",
            "Muse 寫回來的整理直接顯示在 Recap 和課堂頁，支援 Markdown 和 HTML",
            "可以貼上整份課表",
            "Apple Intelligence 會確認這堂課是不是課表上那堂",
        ]),
        Entry(date: "2026-11-06", title: "匯入錄音檔", items: [
            "過去的課移到紀錄 → 課堂",
            "可以匯入語音備忘錄或其他錄音，轉成文字並整理成課堂筆記",
        ]),
        Entry(date: "2026-11-06", title: "用任何 AI 做筆記", items: [
            "一鍵匯出逐字稿和提示詞，貼給任何 AI 整理",
            "AI 給的 HTML 或 Markdown 筆記可以匯回來，用卡片排版顯示",
            "筆記開頭改成高層次摘要",
        ]),
        Entry(date: "2026-11-05", title: "同步", items: [
            "逐字稿和摘要同步到自己的 Supabase，Muse 可以讀取並寫回筆記",
        ]),
        Entry(date: "2026-11-04", title: "Whisper 補強與課表", items: [
            "AI 判斷辨識不好的段落，送 Groq Whisper 重新轉文字，每天有用量上限",
            "中文課只錄音，下課再轉文字，比較省電",
            "課表自動選科目；上課和講座有不同的筆記格式",
            "Gemini 忙碌時自動換模型",
            "Siri 與捷徑支援",
        ]),
        Entry(date: "2026-11-04", title: "辨識與筆記", items: [
            "自動省電：附近沒人說話時暫停收音",
            "可以改用 Gemini 整理，高中科目專有名詞，中英夾雜辨識",
            "詳細的課堂筆記與高層次摘要",
            "自訂詞彙與 AI 校正，辨識更準",
        ]),
        Entry(date: "2026-11-04", title: "第一版", items: [
            "全天錄音，背景也能收音",
            "裝置上轉文字，每天自動整理成 Recap",
            "課堂模式：即時字幕與翻譯",
            "追問、待辦加入提醒事項、排程錄音、即時動態",
        ]),
    ]

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? version : "\(version)（\(build)）"
    }

    static func dateText(_ iso: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: iso) else { return iso }
        return date.formatted(.dateTime.year().month().day())
    }
}

struct ChangelogView: View {
    var body: some View {
        List {
            ForEach(Changelog.entries) { entry in
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(entry.title).font(.headline)
                        ForEach(entry.items, id: \.self) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(.tint).frame(width: 5, height: 5)
                                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                                Text(item).font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text(Changelog.dateText(entry.date))
                }
            }
        }
        .navigationTitle("更新日誌")
        .navigationBarTitleDisplayMode(.inline)
    }
}
