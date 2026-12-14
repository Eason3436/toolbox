import Foundation

/// 兩個任務存檔點之間的差異：新完成的、新增／拿掉的待辦、新的決定與資源、摘要有沒有改。
/// 只比對伺服器存的文字（去掉前後空白後完全相同才算同一項），不推測項目之間的對應。
public struct CheckpointDiff: Sendable, Hashable {
    public var fromRevision: Int?
    public var toRevision: Int?
    /// 沒有上一個存檔點（這是第一個，或上一個不在清單裡）。
    public var isFirst: Bool
    public var summaryChanged: Bool
    public var newlyCompleted: [String]
    public var addedNextSteps: [String]
    /// 上一版的待辦這一版不在待辦裡了（可能做完、也可能拿掉；看 newlyCompleted 判斷）。
    public var removedNextSteps: [String]
    public var addedDecisions: [String]
    public var addedResources: [String]

    public init(from old: TaskCheckpoint?, to new: TaskCheckpoint) {
        fromRevision = old?.revision
        toRevision = new.revision
        isFirst = old == nil
        let oldSummary = Self.normalized(old?.summary)
        let newSummary = Self.normalized(new.summary)
        summaryChanged = old != nil && oldSummary != newSummary
        newlyCompleted = Self.added(new.completedSteps.map(\.text), to: old?.completedSteps.map(\.text) ?? [])
        addedNextSteps = Self.added(new.nextSteps.map(\.text), to: old?.nextSteps.map(\.text) ?? [])
        removedNextSteps = Self.added(old?.nextSteps.map(\.text) ?? [], to: new.nextSteps.map(\.text))
        addedDecisions = Self.added(new.decisions.map(\.text), to: old?.decisions.map(\.text) ?? [])
        addedResources = Self.added(new.resources.map(\.title), to: old?.resources.map(\.title) ?? [])
    }

    /// 什麼都沒變（摘要也一樣）。
    public var isEmpty: Bool {
        !summaryChanged && newlyCompleted.isEmpty && addedNextSteps.isEmpty && removedNextSteps.isEmpty
            && addedDecisions.isEmpty && addedResources.isEmpty
    }

    /// 拿掉的待辦裡、這一版出現在已完成的（文字相同）。
    public var finishedNextSteps: [String] {
        let done = Set(newlyCompleted.map { Self.normalized($0) ?? "" })
        return removedNextSteps.filter { done.contains(Self.normalized($0) ?? "") }
    }

    /// 拿掉、但沒有出現在已完成的待辦。
    public var droppedNextSteps: [String] {
        let finished = Set(finishedNextSteps)
        return removedNextSteps.filter { !finished.contains($0) }
    }

    /// 在 history（新的在前）裡找 checkpoint 的上一個存檔點：版本號比它小的裡面最大的；沒有版本號就用清單裡的下一個。
    public static func previous(of checkpoint: TaskCheckpoint, in history: [TaskCheckpoint]) -> TaskCheckpoint? {
        if let revision = checkpoint.revision {
            return history
                .filter { ($0.revision ?? Int.min) < revision && $0.revision != nil }
                .max { ($0.revision ?? 0) < ($1.revision ?? 0) }
        }
        guard let index = history.firstIndex(of: checkpoint), index + 1 < history.count else { return nil }
        return history[index + 1]
    }

    static func normalized(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// new 裡、old 沒有的（依 new 的順序，去重）。
    static func added(_ new: [String], to old: [String]) -> [String] {
        let known = Set(old.compactMap { normalized($0) })
        var seen = Set<String>()
        var result: [String] = []
        for text in new {
            guard let key = normalized(text), !known.contains(key), seen.insert(key).inserted else { continue }
            result.append(key)
        }
        return result
    }
}
