import Foundation

/// 情境回想：從例句挖掉這張卡的字（含變化形），先看句子想出是哪個字，再翻面看答案。
/// 只用單字庫或卡片原本就有的例句，不自己造句；找不到含這個字的例句就照原本的正面出題
struct Cloze: Equatable {
    var before: String
    var answer: String
    var after: String
    var zh: String?

    /// 答案有幾個字母（空格、連字號不算）
    var letterCount: Int { answer.filter(\.isLetter).count }

    /// 前 letters 個字母照出，其他字母換成底線；空格、連字號、撇號保留
    func hint(_ letters: Int) -> String {
        var shown = 0
        return String(answer.map { character -> Character in
            guard character.isLetter else { return character }
            if shown < letters {
                shown += 1
                return character
            }
            return "_"
        })
    }

    /// 一句例句挖掉第一個符合的字
    static func make(sentence: String, zh: String?, highlighter: Highlighter) -> Cloze? {
        guard let regex = highlighter.regex else { return nil }
        let ns = sentence as NSString
        guard let match = regex.firstMatch(in: sentence, range: NSRange(location: 0, length: ns.length)),
              let range = Range(match.range, in: sentence), !range.isEmpty else { return nil }
        return Cloze(before: String(sentence[..<range.lowerBound]),
                     answer: String(sentence[range]),
                     after: String(sentence[range.upperBound...]),
                     zh: zh)
    }

    /// 這張卡第一句含有這個字的例句；句型卡不出（句型本身就是一整句）
    static func make(card: Card, detail: CardDetail?) -> Cloze? {
        if detail?.pattern != nil || card.deck?.category == .pattern { return nil }
        let highlighter = Highlighter(word: card.word, forms: detail?.word?.forms)
        var candidates: [(en: String, zh: String?)] = []
        for meaning in detail?.word?.meanings ?? [] {
            for example in meaning.examples {
                candidates.append((example.en, example.zh))
            }
        }
        if let phrase = detail?.phrase, let example = phrase.ex, !example.isEmpty {
            candidates.append((example, phrase.exZh))
        }
        if let example = card.example, !example.isEmpty {
            candidates.append((example, card.exampleZh))
        }
        for candidate in candidates {
            if let cloze = make(sentence: candidate.en, zh: candidate.zh, highlighter: highlighter) {
                return cloze
            }
        }
        return nil
    }
}
