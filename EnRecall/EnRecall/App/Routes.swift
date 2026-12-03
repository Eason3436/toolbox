import SwiftUI

/// 各分頁 NavigationStack 共用的推入目的地
enum Route: Hashable {
    case store
    case pack(StorePack)
    case deck(Deck)
    /// 牌組（設定 → 牌組）
    case decks
    /// 首頁 → 考前清單
    case examLists
    /// 首頁 → 自主單字書
    case wordbook
}

/// 開始一輪複習（fullScreenCover 用）
struct ReviewSession: Identifiable {
    let id = UUID()
    /// nil = 全部
    var category: DeckCategory?
    /// 只複習某個牌組
    var deckID: String?
    /// 從清單的哪一區開始（考前清單的今日／逾期／未安排，或自主單字書）。
    /// nil 是原本的複習（首頁今日複習、練習模式、牌組頁）
    var scope: StudyScope?
    /// 一次背幾個（3／5／專注）
    var batch: StudyBatch = .focus
    /// 接著上次沒背完的那一輪
    var resume: ReviewSessionSnapshot?

    /// 清單的一輪（固定字序、逐字存檔、可以中斷續接）
    static func list(deckID: String, scope: StudyScope, batch: StudyBatch) -> ReviewSession {
        ReviewSession(category: nil, deckID: deckID, scope: scope, batch: batch)
    }

    static func resuming(_ snapshot: ReviewSessionSnapshot) -> ReviewSession {
        ReviewSession(category: nil, deckID: snapshot.deckID, scope: snapshot.scope,
                      batch: snapshot.limit.map { StudyBatch.quick($0) } ?? .focus, resume: snapshot)
    }
}

extension View {
    func appDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .store:
                StoreView()
            case .pack(let pack):
                PackDetailView(pack: pack)
            case .deck(let deck):
                DeckRouteView(deck: deck)
            case .decks:
                DecksView()
            case .examLists:
                ExamListsView()
            case .wordbook:
                WordbookView()
            }
        }
    }
}

/// 牌組頁：考前清單用清單的版面（今日／逾期／未安排），其他用單字列表。
/// 在頁面裡改用途時直接換版面，不用退出再進來
private struct DeckRouteView: View {
    let deck: Deck

    var body: some View {
        if deck.isExam {
            ExamListDetailView(deck: deck)
        } else {
            DeckDetailView(deck: deck)
        }
    }
}
