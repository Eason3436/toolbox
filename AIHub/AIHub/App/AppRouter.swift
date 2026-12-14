import SwiftUI
import Observation
import HubKit

enum AppTab: Hashable {
    case overview, workspaces, memories, tasks, settings
}

/// 從列表進入工作區詳情。
struct WorkspaceRoute: Hashable {
    let id: UUID
    let title: String
}

/// 比較兩個版本。
struct CompareRoute: Hashable {
    let workspaceID: UUID
    let title: String
    let base: Int
    let target: Int
    let availableRevisions: [Int]
}

/// 設定 → Agent 管理 → 單一 Agent（畫面用 id 從最新資料讀，重新讀取後自動更新）。
struct AgentRoute: Hashable {
    let id: String
}

/// 異動紀錄；`agentID` 是 nil 時列出全部。
struct AgentAuditRoute: Hashable {
    let agentID: String?
}

/// 記憶詳情（畫面用 id 讀最新資料；title 只在讀到之前當標題）。
struct MemoryRoute: Hashable, Identifiable {
    let id: String
    let title: String
}

/// 一筆記憶的歷史版本列表。
struct MemoryVersionsRoute: Hashable {
    let memoryID: String
}

/// 一筆記憶的某個版本。
struct MemoryVersionRoute: Hashable {
    let memoryID: String
    let revision: Int
}

/// 共用任務詳情。
struct TaskRoute: Hashable {
    let id: String
    let title: String
}

/// 分頁與各分頁的導覽路徑。登出時清空。
@MainActor
@Observable
final class AppRouter {
    var selectedTab: AppTab = .overview
    var overviewPath = NavigationPath()
    var workspacesPath = NavigationPath()
    var memoriesPath = NavigationPath()
    var tasksPath = NavigationPath()

    func showWorkspacesTab() {
        selectedTab = .workspaces
    }

    func reset() {
        selectedTab = .overview
        overviewPath = NavigationPath()
        workspacesPath = NavigationPath()
        memoriesPath = NavigationPath()
        tasksPath = NavigationPath()
    }
}
