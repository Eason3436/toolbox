import SwiftUI

/// 間距、圓角、字級。畫面統一從這裡取，不在各處寫數字。
enum Metrics {
    static let pagePadding: CGFloat = 20
    static let blockSpacing: CGFloat = 6
    static let sectionSpacing: CGFloat = 28
    static let rowSpacing: CGFloat = 12
    static let corner: CGFloat = 14
    static let smallCorner: CGFloat = 8
    /// 卡片（摘要、首頁區塊、待辦）的圓角與內距，跟系統分組清單一致
    static let cardCorner: CGFloat = 22
    static let cardPadding: CGFloat = 16
    /// 卡片之間的距離
    static let cardSpacing: CGFloat = 16
    /// 每層縮排
    static let indent: CGFloat = 22
    /// 閱讀行寬上限（iPad 之後用得到）
    static let readableWidth: CGFloat = 680
}

enum Typography {
    static let pageTitle = Font.system(.largeTitle, design: .default, weight: .bold)
    static let body = Font.body
    static let meta = Font.footnote
    static func heading(_ level: Int) -> Font {
        switch level {
        case 1: .title2.weight(.bold)
        case 2: .title3.weight(.semibold)
        default: .headline
        }
    }
}

/// 外觀設定
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "跟隨系統"
        case .light: "淺色"
        case .dark: "深色"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum SettingsKeys {
    static let appearance = "appearance"
    static let haptics = "haptics"
    static let displayName = "displayName"
    /// 「新增筆記」預設放在哪一頁
    static let newNoteParent = "newNote.parentID"
    /// 擷取的待辦要寫進哪個資料來源、用哪個日期欄位
    static let todoDataSource = "todo.dataSourceID"
    static let todoDateProperty = "todo.dateProperty"
}

extension View {
    /// 閱讀區：限制行寬並置中
    func readableColumn() -> some View {
        frame(maxWidth: Metrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}
