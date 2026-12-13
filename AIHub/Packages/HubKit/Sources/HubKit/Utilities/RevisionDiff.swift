import Foundation

/// 兩個版本的本機差異（逐段；繁中長段落再依句號等分句）。歷史版本只讀，不會改原稿。
public enum RevisionDiff {
    public enum Change: Sendable, Hashable {
        case unchanged
        case inserted
        case removed
    }

    public struct Line: Sendable, Hashable, Identifiable {
        public var id: Int
        public var change: Change
        public var text: String
    }

    public struct TextDiff: Sendable, Equatable {
        public var lines: [Line]

        public var insertedCount: Int { lines.lazy.filter { $0.change == .inserted }.count }
        public var removedCount: Int { lines.lazy.filter { $0.change == .removed }.count }
        public var hasChanges: Bool { insertedCount > 0 || removedCount > 0 }
    }

    /// 超過這個字數的段落再分句比較。
    public static let sentenceSplitThreshold = 60

    /// 把文字切成比較單位：先依換行分段（略過空行），長段落再分句。
    public static func units(of text: String) -> [String] {
        var result: [String] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.count > sentenceSplitThreshold {
                result.append(contentsOf: sentences(of: line))
            } else {
                result.append(line)
            }
        }
        return result
    }

    /// 依中英文句末標點分句，標點留在句尾；結尾的引號、括號跟著前一句。
    public static func sentences(of line: String) -> [String] {
        let terminators: Set<Character> = ["。", "！", "？", "；", "!", "?", ";", "…"]
        let closers: Set<Character> = ["」", "』", "）", ")", "\"", "”", "’", "】", "》"]
        var sentences: [String] = []
        var current = ""
        var pendingBreak = false
        for character in line {
            if pendingBreak && !closers.contains(character) && !terminators.contains(character) {
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { sentences.append(trimmed) }
                current = ""
                pendingBreak = false
            }
            current.append(character)
            if terminators.contains(character) {
                pendingBreak = true
            } else if character == "." {
                // 英文句點後面接空白才算句尾（避免 3.14、U.S. 被切開）
                pendingBreak = false
            }
        }
        let trimmed = current.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { sentences.append(trimmed) }
        return sentences.isEmpty ? [line] : sentences
    }

    /// 比較兩段文字。
    public static func diff(old: String, new: String) -> TextDiff {
        diff(oldUnits: units(of: old), newUnits: units(of: new))
    }

    /// 比較兩組已切好的單位（例如要求清單）。
    public static func diff(oldUnits: [String], newUnits: [String]) -> TextDiff {
        let difference = newUnits.difference(from: oldUnits)
        var removedOffsets = Set<Int>()
        var insertedOffsets = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removedOffsets.insert(offset)
            case .insert(let offset, _, _): insertedOffsets.insert(offset)
            }
        }
        var lines: [Line] = []
        lines.reserveCapacity(max(oldUnits.count, newUnits.count))
        var oldIndex = 0
        var newIndex = 0
        var id = 0
        while oldIndex < oldUnits.count || newIndex < newUnits.count {
            if oldIndex < oldUnits.count, removedOffsets.contains(oldIndex) {
                lines.append(Line(id: id, change: .removed, text: oldUnits[oldIndex]))
                oldIndex += 1
            } else if newIndex < newUnits.count, insertedOffsets.contains(newIndex) {
                lines.append(Line(id: id, change: .inserted, text: newUnits[newIndex]))
                newIndex += 1
            } else if oldIndex < oldUnits.count, newIndex < newUnits.count {
                lines.append(Line(id: id, change: .unchanged, text: newUnits[newIndex]))
                oldIndex += 1
                newIndex += 1
            } else if oldIndex < oldUnits.count {
                // 理論上不會發生（剩下的舊單位一定在 removedOffsets）；保守當成刪除。
                lines.append(Line(id: id, change: .removed, text: oldUnits[oldIndex]))
                oldIndex += 1
            } else {
                lines.append(Line(id: id, change: .inserted, text: newUnits[newIndex]))
                newIndex += 1
            }
            id += 1
        }
        return TextDiff(lines: lines)
    }
}

/// 兩個快照的整體差異。
public struct SnapshotDiff: Sendable, Equatable {
    public var baseRevision: Int
    public var targetRevision: Int
    public var draft: RevisionDiff.TextDiff
    public var requirements: RevisionDiff.TextDiff
    public var nextSteps: RevisionDiff.TextDiff
    public var sources: RevisionDiff.TextDiff
    public var summary: RevisionDiff.TextDiff

    public init(base: WorkspaceVersion, target: WorkspaceVersion) {
        baseRevision = base.revision
        targetRevision = target.revision
        draft = RevisionDiff.diff(old: base.snapshot.draft, new: target.snapshot.draft)
        requirements = RevisionDiff.diff(
            oldUnits: base.snapshot.requirements.map(\.displayText),
            newUnits: target.snapshot.requirements.map(\.displayText)
        )
        nextSteps = RevisionDiff.diff(
            oldUnits: base.snapshot.nextSteps.map(\.displayText),
            newUnits: target.snapshot.nextSteps.map(\.displayText)
        )
        sources = RevisionDiff.diff(
            oldUnits: base.snapshot.sources.map(\.displayText),
            newUnits: target.snapshot.sources.map(\.displayText)
        )
        summary = RevisionDiff.diff(old: base.snapshot.summary, new: target.snapshot.summary)
    }

    public var totalInserted: Int {
        draft.insertedCount + requirements.insertedCount + nextSteps.insertedCount + sources.insertedCount
    }

    public var totalRemoved: Int {
        draft.removedCount + requirements.removedCount + nextSteps.removedCount + sources.removedCount
    }

    public var hasChanges: Bool {
        draft.hasChanges || requirements.hasChanges || nextSteps.hasChanges || sources.hasChanges || summary.hasChanges
    }
}
