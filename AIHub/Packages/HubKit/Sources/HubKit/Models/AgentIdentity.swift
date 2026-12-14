import Foundation

/// Agent 的顯示名稱與種類（畫面用顏色＋圖示＋文字一起辨識，不只靠顏色）。
public struct AgentIdentity: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case dot, claude, chatgpt, codex, gemini, antigravity, muse, cue, user, unknown
    }

    public let raw: String
    public let kind: Kind

    public init(_ raw: String?) {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.raw = trimmed
        let key = trimmed.lowercased()
        if key.isEmpty {
            kind = .unknown
        } else if key == "antigravity" {
            // 只認完全相同的 id（大小寫不分），避免把名字裡剛好有這個字的其他 Agent 誤認。
            kind = .antigravity
        } else if key.hasPrefix("dot") {
            kind = .dot
        } else if key.contains("claude") {
            kind = .claude
        } else if key.contains("chatgpt") || key.contains("openai") || key == "gpt" {
            kind = .chatgpt
        } else if key.contains("codex") {
            kind = .codex
        } else if key.contains("gemini") {
            kind = .gemini
        } else if key.contains("muse") {
            kind = .muse
        } else if key.contains("cue") {
            kind = .cue
        } else if key == "user" || key == "owner" || key == "ios" || key.hasPrefix("user:") {
            kind = .user
        } else {
            kind = .unknown
        }
    }

    public var displayName: String {
        switch kind {
        case .dot: return raw.count > 3 ? raw : "Dot"
        case .claude: return raw.lowercased() == "claude" ? "Claude" : raw
        case .chatgpt: return raw.lowercased() == "chatgpt" ? "ChatGPT" : raw
        case .codex: return raw.lowercased() == "codex" ? "Codex" : raw
        case .gemini: return raw.lowercased() == "gemini" ? "Gemini" : raw
        case .antigravity: return "Antigravity"
        case .muse: return raw.lowercased() == "muse" ? "Muse" : raw
        case .cue: return raw.lowercased() == "cue" ? "Cue" : raw
        case .user: return "你"
        case .unknown: return raw.isEmpty ? "未知" : raw
        }
    }

    public var isKnown: Bool { kind != .unknown }
}
