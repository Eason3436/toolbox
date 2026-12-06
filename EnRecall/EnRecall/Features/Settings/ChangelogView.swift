import SwiftUI

/// 設定 → 更新日誌。每次更新在最上面加一筆，並同步改 project.yml 的 MARKETING_VERSION
struct ChangelogView: View {
    struct Entry: Identifiable {
        let version: String
        let date: DateComponents
        let notes: [String]

        var id: String { version }
    }

    static let entries: [Entry] = [
        Entry(version: "0.31.0", date: day(6, month: 12), notes: [
            "新增兩組配色（設定 → 外觀 → 配色）：「陶土」焦糖、蜜桃、長春花藍、開心果綠配深青；「港灣」午夜藍、青、鼠尾草灰、橄欖配霧白",
        ]),
        Entry(version: "0.30.0", date: day(4, month: 12), notes: [
            "分頁列改成系統原生的黑白樣子：選中的是灰色膠囊＋實心圖示；助理在背景還沒回完時，助理圖示會變成「…」泡泡",
            "助理頁更簡單：空白時畫面中間只有一句話；輸入框是一整條，＋在左邊（掃描、照片、常用問題），右邊空白時是相機、打了字變送出",
            "左上的圓鍵切換一般／精準模式、看這次用量；右上是新對話",
            "有輸入框的地方往下拖就能收鍵盤，在助理的輸入框上往下滑也可以；測驗作答時也一樣",
            "按鍵和圖示改成黑白，主題色只留給主要按鍵、評分和狀態（今天、逾期）；自己傳的訊息改成淺灰泡泡",
        ]),
        Entry(version: "0.29.0", date: day(3, month: 12), notes: [
            "單字 PDF 先選範圍和字數再產生：範圍可以一次勾好幾個牌組，字數 5–300 個自己調，下面會寫這次印幾個字",
            "新的紙張「對折小書」：每頁是 A5、字排得比較密，兩頁並排印在 A4 正反面，整疊對折就是一本小書，頁序已經排好；按印表機鍵直接列印會自動設好雙面",
            "印過的字會記下來，下次做 PDF 預設跳過，同一個牌組會接著往下印；要重印就打開「印過的也印」",
            "做了 PDF 但沒印的話，可以把那一批取消；也可以把全部當成沒印過",
        ]),
        Entry(version: "0.28.0", date: day(3, month: 12), notes: [
            "首頁改成「今天一件事」：最上面一張卡告訴你下一步背什麼、幾個字，一鍵開始，也可以只背 3 個或 5 個",
            "考前清單總覽：每份清單一張卡，看得到倒數天數和一條完成／今天／逾期的進度；分「要考的」和「考完的」",
            "清單詳情：上面一個完成環和每天的份量，逾期的字放最前面；底部一條「背 N 個」先背逾期、再背今天",
            "改考試日前先看每天的份量怎麼變（原本 → 改了以後），確認了才重排",
            "複習時卡片上標出這個字是逾期、今天的新進度還是提前背；上方一條這一輪的進度",
            "一輪背完會列出每個字的評分和下次什麼時候出現，可以接著「再 3 個」或背完剩下的",
            "新的「情境回想」：卡片正面改成例句挖空，想不起來可以一次給一個字母（複習畫面右上角打開）",
            "自主單字書每本一條熟悉度，分類練習（記憶卡／片語／句型）移到這一頁",
            "助理頁換成素色背景，建議改成一列一列放在輸入框上面；確認卡的「AI 撰寫」改叫「新寫的」",
            "紀錄頁每日複習的圖表移到熱度圖上面",
        ]),
        Entry(version: "0.27.0", date: day(3, month: 12), notes: [
            "App 名稱改成 Lexi（資料、進度都不變）",
            "首頁新增「學習路徑」：考前清單和自主單字書分開，不再混在一起",
            "考前清單：家教、學校雜誌、課堂的單字設好考試日，新字從今天平均排到考試前一天，考試當天不排；沒背完的留在「逾期未背」，不會擠進今天",
            "清單分成今日新進度、逾期未背、尚未安排；改考試日時先看重新安排的結果，確認了才重排",
            "零碎時間可以只背 3 個或 5 個，也可以專注背完；中途離開，下次從同一個位置接著背",
            "每評一張就存檔；同一個字在兩份清單，只會完成正在背的那一份",
            "自己加的牌組可以在牌組頁「設成考前清單」",
        ]),
        Entry(version: "0.26.1", date: day(2, month: 12), notes: [
            "拍單字表後關掉螢幕不會再失敗：請求交給系統繼續傳，回到 App 就接著做完",
            "辨識圖片比較快：單字表只列英文字、查單字庫和辨識同時進行，單字庫有的字不用再重寫一次",
            "確認卡只列前幾個字，其他的點「全部 N 個字」看，可以全選、編輯、直接加入；卡片和輸入框一樣寬，很長的清單不會再畫錯",
        ]),
        Entry(version: "0.26.0", date: day(2, month: 12), notes: [
            "助理思考時，旁邊的轉圈圈換成跟 Recap 一樣的光球動畫：查單字、看照片、加進牌組、做 PDF 各有自己的動畫",
        ]),
        Entry(version: "0.25.1", date: day(2, month: 12), notes: [
            "助理的＋選「從照片選」會打開照片了（以前只能掃描文件）",
        ]),
        Entry(version: "0.25.0", date: day(23), notes: [
            "設定新增「儲存空間」：一條長條看 App 本體、單字與進度、PDF 講義、快取各佔多少",
            "快取可以一鍵清除，單字和進度不受影響",
        ]),
        Entry(version: "0.24.0", date: day(23), notes: [
            "助理頁換新樣子：上面一層淡淡的主題色漸層，中間一句話和「拍照加單字」，輸入框上面一排可以橫滑的建議",
            "標題點一下可以切換精準模式、看這次用量",
            "按鈕、切分頁、點牌組和單字不會再卡一下：首頁、紀錄、牌組頁的數字改成存起來重複用，只有背完存檔才重算",
        ]),
        Entry(version: "0.23.0", date: day(23), notes: [
            "助理移到下面分頁列的正中間，點一下就能開始",
            "牌組改到設定裡：設定最上面的「牌組」，排順序、暫停、開始複習都跟以前一樣",
        ]),
        Entry(version: "0.22.1", date: day(23), notes: [
            "助理改用 Claude：一般模式回答比較快，右上角切到精準模式會想得更仔細",
            "拍的照片在同一次請求裡照常參考，回答完才換成辨識出來的文字，之後不再重送圖片",
        ]),
        Entry(version: "0.22.0", date: day(23), notes: [
            "新增助理：首頁右上角的對話鍵，可以打字、拍照或選照片，請它把單字、句型加進牌組，或問最近背得怎樣",
            "拍單字表、手寫筆記：先列出辨識結果（看不清楚的字會標出來），可以修改或用精準模式重新辨識",
            "加入牌組前會先給你看一張確認卡：每個字標出來自單字庫還是 AI 撰寫，可以取消勾選、改牌組名稱、修改 AI 寫的字",
            "說「印出最常忘的 30 個字」會直接做好講義、自測卷或速查表，可以預覽和分享",
            "離開 App 超過 30 分鐘，回來就是新的對話；右上角也可以隨時開新對話、切換精準模式、看這次用量",
        ]),
        Entry(version: "0.21.0", date: day(18), notes: [
            "字典改成一個大搜尋框，按搜尋才開始找，結果分成單字、片語、句型；沒搜尋時下面推薦幾個字（最近忘記的優先）",
            "搜尋框旁的按鈕可以拍課本、雜誌（或從照片選），列出照片裡出現的片語和句型，附上原句",
            "複習上方的進度：旁邊第一顆維持清楚，再外面才慢慢變模糊",
        ]),
        Entry(version: "0.20.0", date: day(18), notes: [
            "設定 › 發音可以選朗讀的聲音：列出手機上的英文聲音（高音質、增強音質、標準），點一下就試聽",
            "可以調語速，放開滑桿會唸一句聽聽看",
            "單字和例句都用你選的聲音和語速",
        ]),
        Entry(version: "0.19.0", date: day(18), notes: [
            "卡片背面單字下面標出容易搞混的字，例如 adopt ≠ adapt、adult，不一樣的字母會上色",
            "先用單字包整理好的易混淆字，不夠再從你的牌組裡找拼字只差一兩個字母的",
        ]),
        Entry(version: "0.18.0", date: day(18), notes: [
            "卡片背面的例句下面多了幾個主要搭配，常用的排前面",
            "複習畫面上方的進度只畫評過的字，目前這張在正中間，越往旁邊越淡；後面還沒出現的不再列出來",
        ]),
        Entry(version: "0.17.2", date: day(18), notes: [
            "紀錄頁的牌組熟練度不再跟牌組名稱疊在一起：每個牌組一列，長條看比例，旁邊寫已熟悉幾張",
            "每日複習的長條對齊下面的星期",
        ]),
        Entry(version: "0.17.1", date: day(18), notes: [
            "修正更新後牌組和進度不見：資料庫改放在 App 自己的資料夾，不會再跟 LiveContainer 裡的其他 App 共用同一個檔案",
        ]),
        Entry(version: "0.17.0", date: day(17), notes: [
            "單字商店要輸入下載密碼：單字包不再公開，設定 → 單字商店輸入一次就好，已經下載的牌組和進度都不受影響",
        ]),
        Entry(version: "0.16.3", date: day(17), notes: [
            "牌組卡的每天新卡按一下加減 5 個",
        ]),
        Entry(version: "0.16.2", date: day(17), notes: [
            "牌組頁按暫停、調每天新卡不會再卡：只重算數字，不再每按一下就把幾千張卡重讀一遍",
            "自己加的牌組（雜誌、課本）可以「新卡一次出完」：不分每天幾個，也不佔每日新卡上限。原本的自訂牌組已經幫你打開",
        ]),
        Entry(version: "0.16.1", date: day(17), notes: [
            "配色的底色不再偏黃：每一組的背景都壓成接近白（深色接近黑），主色不變",
            "牌組的「暫停」拿出來變成旁邊一顆小鍵，按繼續會回到原本的出新卡或只出複習",
            "評分按鈕重新做：翻面時從「顯示答案」那一條分出四顆，按下去其他三顆融回你按的那顆，帶著顏色變回下一張的「顯示答案」",
            "上面那排進度小點整排置中",
        ]),
        Entry(version: "0.16.0", date: day(17), notes: [
            "新圖示：一張字卡加一個循環箭頭，背單字就是一直回來複習",
            "配色多四組：暖木、日曬、冰山、焦糖，一樣是設計師配好的低彩度色票",
        ]),
        Entry(version: "0.15.0", date: day(17), notes: [
            "每日提醒會真的跳通知了：到時間還有字要背才提醒，寫還有幾張要複習、幾個新字；背完那天就不吵",
            "桌面小工具：在 LiveContainer 的小工具裡選「App」再選 EnRecall，顯示還有幾張要背、連續幾天，點了直接打開",
        ]),
        Entry(version: "0.14.1", date: day(17), notes: [
            "PDF 講義例句裡的單字不會再被黑色塊蓋住",
        ]),
        Entry(version: "0.14.0", date: day(17), notes: [
            "設定 › 外觀可以換配色：黑白、北境、玫瑰松、常青、紙本、砂金，都是設計師配好的低彩度色票，淺色深色各一套",
            "單字 PDF 換新版面：講義是雙欄字卡、自測卷的答案在右邊往後折就蓋住、速查表照熟不熟分組；強調色跟著 App 的配色",
            "下面的分頁列捲動時不再縮小",
        ]),
        Entry(version: "0.13.0", date: day(16), notes: [
            "首頁新增「單字 PDF」：講義、自測卷、速查表，按「產生」一鍵做好，可以分享或列印",
            "牌組右上角也能把整副牌做成 PDF",
            "從 Claude 加進來的牌組和單字跟其他的一樣顯示，不再標來源",
        ]),
        Entry(version: "0.12.0", date: day(16), notes: [
            "同一個字可以同時在好幾個牌組，複習進度只有一份：從 Claude 送來的雜誌牌組會放齊整篇的字，不會只剩新字",
            "同一個字在兩個牌組，一天也只會考一次",
            "單字詳細多了「所在牌組」，可以放進別的牌組或移出；牌組列表往左滑也能移出",
        ]),
        Entry(version: "0.11.0", date: day(16), notes: [
            "首頁新增測驗：中翻英、英文填空、片語填空、句型填空，答錯的字可以排進今天的複習",
            "句型卡：Claude 整理好的雜誌句型（結構、可以放什麼詞、例句、變化、相近句型、常見錯誤）可以送進 App 背",
            "複習時切換「混合／新字／複習」從下一張開始，現在這張不會被換掉",
            "已下載的單字包會在背景補上測驗題，進度不變",
        ]),
        Entry(version: "0.10.0", date: day(16), notes: [
            "例句裡的單字用淡淡的螢光筆標出來",
            "複習畫面上方不再模糊",
            "剛打開時喇叭按鈕不會先變黑",
            "可以把複習成績分享給 Claude，請它分析或做複習講義（設定 › Claude 連接器）",
        ]),
        Entry(version: "0.9.0", date: day(16), notes: [
            "主畫面下方的分頁列只留圖示",
            "設定裡可以看更新日誌",
        ]),
        Entry(version: "0.8.0", date: day(16), notes: [
            "複習時點上方的「混合／新字／複習」直接切換，字會像拉霸一樣捲動",
            "上方時間軸改成小橢圓，顏色是前面每個字選的記憶程度",
            "「顯示答案」翻面時分開成四個評分按鈕，評完再併回一個",
            "捲動區的邊緣改成柔和淡出，停在頭尾時不會蓋到字",
        ]),
        Entry(version: "0.7.0", date: day(16), notes: [
            "卡片背面用分頁看例句、搭配、句型、近義字、易混淆、字源",
            "上方時間軸可以回頭看前面的卡，也能改當時的評分",
            "可以選只背新字、只複習或混合",
            "評分後不會再卡一下",
        ]),
        Entry(version: "0.6.0", date: day(16), notes: [
            "單字頁加上搭配、句型、片語、近義／反義字、易混淆字、相似字比較、常見錯誤、字源",
            "已下載的單字包會在背景補上這些內容，進度不變",
        ]),
        Entry(version: "0.5.0", date: day(16), notes: [
            "從單字商店下載學測 Level 1–6 和片語總表",
            "用 FSRS 安排複習，評分下面會顯示下次出現的時間",
            "可以復原上一張",
        ]),
        Entry(version: "0.4.0", date: day(16), notes: [
            "連接 Claude：在 Claude 加的單字，打開 App 會自動匯入",
        ]),
        Entry(version: "0.3.0", date: day(16), notes: [
            "第一版：首頁、牌組、紀錄、字典、設定",
        ]),
    ]

    private static func day(_ value: Int, month: Int = 11, year: Int = 2026) -> DateComponents {
        DateComponents(year: year, month: month, day: value)
    }

    var body: some View {
        List {
            ForEach(Self.entries) { entry in
                Section {
                    ForEach(entry.notes, id: \.self) { note in
                        Text(note)
                            .font(.body)
                            .foregroundStyle(Color.er.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    header(for: entry)
                }
                .listRowBackground(Color.er.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .erPageBackground()
        .navigationTitle("更新日誌")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func header(for entry: Entry) -> some View {
        HStack(spacing: 8) {
            Text(entry.version)
                .font(.erMono.weight(.semibold))
                .foregroundStyle(Color.er.text)
            if entry.version == AppConfig.shortVersion {
                Chip(text: "目前版本", style: .info)
            }
            Spacer(minLength: 8)
            if let date = Calendar.current.date(from: entry.date) {
                Text(date.formatted(date: .abbreviated, time: .omitted))
                    .font(.erMonoSmall)
                    .foregroundStyle(Color.er.textTertiary)
            }
        }
        .textCase(nil)
    }
}

#Preview("淺色") {
    NavigationStack {
        ChangelogView()
    }
    .previewEnvironment()
}

#Preview("深色") {
    NavigationStack {
        ChangelogView()
    }
    .previewEnvironment()
    .preferredColorScheme(.dark)
}
