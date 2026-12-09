import Foundation

/// 長文切分與上下文預算。裝置端模型的上下文有限（實際大小依模型版本），
/// 所以這裡用保守的估算切段；實測後只要改這裡的預算。
enum ContextManager {
    /// 每段送進模型的內文上限（估算 tokens），留空間給指示與輸出
    static var chunkBudget = 1_800

    /// 粗估 tokens：中日韓字約 1.2，其他字元約 0.3
    static func estimateTokens(_ text: String) -> Int {
        var total = 0.0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3000...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFFEF: total += 1.2
            default: total += 0.3
            }
        }
        return Int(total.rounded(.up))
    }

    /// 依段落切塊（盡量在換行處切，單行太長再硬切）
    static func chunk(_ text: String, budget: Int = chunkBudget) -> [String] {
        var chunks: [String] = []
        var current = ""
        var currentTokens = 0
        func push() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { chunks.append(trimmed) }
            current = ""
            currentTokens = 0
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let pieces = estimateTokens(line) > budget ? splitLong(line, budget: budget) : [line]
            for piece in pieces {
                let tokens = estimateTokens(piece) + 1
                if currentTokens + tokens > budget { push() }
                current += piece + "\n"
                currentTokens += tokens
            }
        }
        push()
        return chunks
    }

    static func splitLong(_ line: String, budget: Int) -> [String] {
        var pieces: [String] = []
        var current = ""
        for ch in line {
            current.append(ch)
            if estimateTokens(current) >= budget {
                pieces.append(current)
                current = ""
            }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}
