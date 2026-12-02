import SwiftUI
import SwiftData

/// #Preview 用的假資料：in-memory ModelContainer + 商店清單
@MainActor
enum PreviewData {
    static let container: ModelContainer = {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        // swiftlint:disable:next force_try
        let container = try! ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
        seed(container.mainContext)
        return container
    }()

    static let emptyContainer: ModelContainer = {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        // swiftlint:disable:next force_try
        return try! ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
    }()

    static let store = StoreModel(packs: packs)
    static let inbox = InboxService(previewCode: "Pv3kQ9wZr7TnB2xLm5HcY8dF")

    struct Sample {
        let word: String
        let phonetic: String
        let pos: String
        let zh: String
        let example: String
        let exampleZh: String
    }

    static let level4: [Sample] = [
        Sample(word: "abstract", phonetic: "/ˈæbstrækt/", pos: "adj. / n.", zh: "adj. 抽象的；理論的\nn. 摘要；概要", example: "The teacher used pictures to explain an abstract idea.", exampleZh: "老師用圖片解釋一個抽象的概念。"),
        Sample(word: "accommodate", phonetic: "/əˈkɑːmədeɪt/", pos: "v.", zh: "容納；提供住宿", example: "The new library can accommodate 500 students.", exampleZh: "新圖書館可以容納 500 名學生。"),
        Sample(word: "accelerate", phonetic: "/əkˈseləreɪt/", pos: "v.", zh: "加速", example: "The car accelerated down the hill.", exampleZh: "車子加速衝下山坡。"),
        Sample(word: "access", phonetic: "/ˈækses/", pos: "n.", zh: "接近；使用權", example: "Students have access to the lab after school.", exampleZh: "學生放學後可以使用實驗室。"),
        Sample(word: "accompany", phonetic: "/əˈkʌmpəni/", pos: "v.", zh: "陪伴", example: "My mother accompanied me to the hospital.", exampleZh: "媽媽陪我去醫院。"),
        Sample(word: "accomplish", phonetic: "/əˈkɑːmplɪʃ/", pos: "v.", zh: "完成；達成", example: "We accomplished the task in two days.", exampleZh: "我們兩天就完成了這項任務。"),
        Sample(word: "reluctant", phonetic: "/rɪˈlʌktənt/", pos: "adj.", zh: "不情願的", example: "He was reluctant to admit his mistake.", exampleZh: "他不願意承認自己的錯誤。"),
        Sample(word: "record", phonetic: "/ˈrekərd/", pos: "n. / v.", zh: "n. 紀錄\nv. 記錄", example: "She broke the world record.", exampleZh: "她打破了世界紀錄。"),
        Sample(word: "ability", phonetic: "/əˈbɪləti/", pos: "n.", zh: "能力；才能", example: "Amy has the ability to learn new languages quickly.", exampleZh: "Amy 有快速學習新語言的能力。"),
    ]

    static let claudeWords: [Sample] = [
        Sample(word: "photosynthesis", phonetic: "", pos: "n.", zh: "光合作用", example: "Plants make their own food through photosynthesis.", exampleZh: "植物透過光合作用自己製造養分。"),
        Sample(word: "ecosystem", phonetic: "", pos: "n.", zh: "生態系", example: "Coral reefs are fragile ecosystems.", exampleZh: "珊瑚礁是脆弱的生態系。"),
        Sample(word: "erosion", phonetic: "", pos: "n.", zh: "侵蝕", example: "Trees help prevent soil erosion.", exampleZh: "樹木有助於防止土壤侵蝕。"),
    ]

    static func seed(_ context: ModelContext) {
        let now = Date()
        let day: TimeInterval = 86_400

        let l4 = Deck(id: "gsat-4", name: "學測 Level 4", kind: .storePack, mode: .active, order: .random, dailyNewLimit: 10, sortIndex: 0, packVersion: 2, level: 4)
        let custom = Deck(id: "custom:preview", name: "手寫單字 11/16", kind: .custom, mode: .active, dailyNewLimit: 5, sortIndex: 1)
        custom.lastImportedAt = now.addingTimeInterval(-3600)
        let l5 = Deck(id: "gsat-5", name: "學測 Level 5", kind: .storePack, mode: .paused, dailyNewLimit: 5, sortIndex: 2, packVersion: 2, level: 5)
        let phrases = Deck(id: "phrasebook", name: "學測片語總表", kind: .storePack, category: .phrase, dailyNewLimit: 5, sortIndex: 3, packVersion: 1)
        let patterns = Deck(id: "custom:patterns", name: "雜誌句型", kind: .custom, category: .pattern, dailyNewLimit: 5, sortIndex: 4)
        // 考前清單（雜誌小考，三天後考）
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let exam = Deck(id: "custom:exam-preview", name: "Enjoy English 12 月小考", kind: .custom, sortIndex: 5)
        exam.studyPurpose = .exam
        exam.examSource = .schoolMagazine
        exam.examDate = calendar.date(byAdding: .day, value: 3, to: today)
        let tutor = Deck(id: "custom:exam-tutor", name: "家教單字 Unit 5", kind: .custom, sortIndex: 6)
        tutor.studyPurpose = .exam
        tutor.examSource = .tutor
        tutor.examDate = calendar.date(byAdding: .day, value: 8, to: today)
        [l4, custom, l5, phrases, patterns, exam, tutor].forEach(context.insert)

        var abstractCard: Card?
        var l4Cards: [Card] = []
        for (i, s) in level4.enumerated() {
            let card = Card(id: Normalizer.wordID(s.word), word: s.word, pos: s.pos, zh: s.zh, example: s.example, exampleZh: s.exampleZh, phonetic: s.phonetic, sortIndex: i)
            if i < 5 {
                card.state = i < 3 ? .review : .learning
                card.stability = Double(5 + i * 8)
                card.difficulty = 5
                card.reps = i + 2
                card.lastReview = now.addingTimeInterval(-day * 2)
                card.due = now.addingTimeInterval(i < 4 ? -3600 : day * 3)
            }
            if s.word == "abstract" {
                context.insert(CardContent(id: card.id, data: abstractDetail))
                abstractCard = card
            }
            card.deck = l4
            context.insert(card)
            l4Cards.append(card)
        }
        for (i, s) in claudeWords.enumerated() {
            let card = Card(id: "claude:preview-\(i)", word: s.word, pos: s.pos, zh: s.zh, example: s.example, exampleZh: s.exampleZh, source: .claude, sortIndex: i)
            card.deck = custom
            context.insert(card)
        }
        // 學測的字也放進雜誌牌組（同一張卡、同一份進度）
        if let abstract = abstractCard {
            DeckLink.insert(deck: custom, card: abstract, sortIndex: claudeWords.count, into: context)
        }
        // 考前清單：同一張卡、同一份 FSRS；排定日和完成狀態放在這份清單的連結上
        let offsets: [Int?] = [-1, -1, 0, 0, 0, 1, 2, nil, 0]
        for (i, card) in l4Cards.enumerated() {
            let link = DeckLink.insert(deck: exam, card: card, sortIndex: i, addedAt: now.addingTimeInterval(-day * 2), into: context)
            link.scheduledDate = offsets[i % offsets.count].flatMap { calendar.date(byAdding: .day, value: $0, to: today) }
            if i == 8 { link.assignmentCompletedAt = now.addingTimeInterval(-3600) }
        }
        for (i, card) in l4Cards.prefix(4).enumerated() {
            let link = DeckLink.insert(deck: tutor, card: card, sortIndex: i, into: context)
            link.scheduledDate = calendar.date(byAdding: .day, value: i % 2, to: today)
        }

        let l5Card = Card(id: "w:surveillance", word: "surveillance", pos: "n.", zh: "監視", example: "The building is under 24-hour surveillance.", exampleZh: "這棟建築有 24 小時監控。", phonetic: "/sɜːrˈveɪləns/")
        l5Card.deck = l5
        context.insert(l5Card)
        let phrase = Card(id: "p:such as", word: "such as", pos: "轉折／連接用語", zh: "例如；像是", example: "Fruits such as apples and oranges are rich in vitamins.", exampleZh: "蘋果和柳橙等水果富含維生素。")
        context.insert(CardContent(id: phrase.id, data: suchAsDetail))
        phrase.deck = phrases
        context.insert(phrase)
        let pattern = Card(id: "pt:it is not until … that", word: "It is not until + 時間／子句 + that + S + V", zh: "直到…才…",
                           example: "It was not until the 1990s that the internet became popular.", exampleZh: "直到 1990 年代網路才普及。")
        context.insert(CardContent(id: pattern.id, data: notUntilDetail))
        pattern.deck = patterns
        context.insert(pattern)

        // 近 90 天的複習紀錄（固定的假資料，每次預覽都一樣）
        for offset in 0..<90 {
            let count = Int(StudyPlanner.stableHash("preview-\(offset)") % 9)
            for n in 0..<count * 4 {
                let log = ReviewLog(
                    cardId: "w:ability",
                    deckId: "gsat-4",
                    rating: Rating(rawValue: n % 4 + 1) ?? .good,
                    stateBefore: n % 5 == 0 ? .new : .review,
                    reviewedAt: now.addingTimeInterval(-Double(offset) * day - Double(n) * 60)
                )
                context.insert(log)
            }
        }
    }

    static let packs: [StorePack] = (1...6).map { level in
        StorePack(
            id: "gsat-\(level)", kind: "word", level: level,
            title: "學測 Level \(level)",
            subtitle: ["最基礎的生活單字", "國中到高一的常用字", "學測常考的核心字", "閱讀測驗常出現的字", "拉開分數的進階字", "最難的一級，頂標必備"][level - 1],
            desc: "大考中心《高中英文參考詞彙表》第 \(level) 級：字義、例句與中文翻譯。",
            author: "EnRecall", official: true, version: 2,
            words: [960, 993, 1006, 997, 998, 997][level - 1],
            updated: "2026-11-08",
            preview: [
                .init(w: "ability", zh: "能力；才能", pos: "n."),
                .init(w: "class", zh: "班級；課程；課堂", pos: "n."),
                .init(w: "front", zh: "前面的；正面的", pos: "adj."),
                .init(w: "happen", zh: "發生", pos: "v."),
            ],
            files: [.init(name: "level\(level).json", path: "store/gsat-\(level)/v2/level\(level).json.gz", size: 806_000, rawSize: 4_600_000)]
        )
    } + [
        StorePack(
            id: "phrasebook", kind: "phrase", level: nil, title: "學測片語總表", subtitle: "2,159 個學測片語",
            desc: "片語記憶卡的 2,159 個學測片語：詞性、用法、例句與翻譯。",
            author: "EnRecall", official: true, version: 2, words: 2159, updated: "2026-10-24",
            preview: [.init(w: "such as", zh: "例如；像是", pos: "轉折／連接用語")],
            files: [.init(name: "phrasebook.json", path: "phrasebook/v2/phrasebook.json.gz", size: 223_377, rawSize: 720_156)]
        ),
    ]
}

extension View {
    /// 預覽需要的環境：假資料、商店、toast、主色 tint
    @MainActor
    func previewEnvironment(empty: Bool = false) -> some View {
        self
            .modelContainer(empty ? PreviewData.emptyContainer : PreviewData.container)
            .environment(PreviewData.store)
            .environment(ToastCenter())
            .environment(PreviewData.inbox)
            .environment(ChatSession())
            .environment(StudySummaryCache())
            .tint(Color.er.primary)
    }
}
