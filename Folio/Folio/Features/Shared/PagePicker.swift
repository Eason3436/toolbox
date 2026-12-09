import SwiftData
import SwiftUI

/// 選一個頁面或資料來源（新增筆記放哪裡、待辦寫進哪個資料庫）
struct PagePickerSheet: View {
    let title: String
    /// 只列這種項目：.page（一般頁面，不含資料庫的列）或 .dataSource
    let kind: PageKind
    var selectedID: String?
    var message: String?
    /// 顯示「以後都放在這裡」的開關
    var offersRemember = false
    var onPick: (PageRecord, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \PageRecord.lastEditedTime, order: .reverse) private var records: [PageRecord]
    @State private var filter = ""
    @State private var remember = true

    private var candidates: [PageRecord] {
        let wanted = kind.rawValue
        let text = filter.trimmingCharacters(in: .whitespaces)
        return records.filter { record in
            guard record.kindRaw == wanted, !record.isExcluded, !NotionID.isLocal(record.notionID) || record.isSample else { return false }
            if kind == .page, record.isDatabaseRow { return false }
            return text.isEmpty || record.title.localizedCaseInsensitiveContains(text)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if offersRemember {
                    Section {
                        Toggle("以後都放在這裡", isOn: $remember)
                    } footer: {
                        Text("之後可以在「設定」改。")
                    }
                }
                Section {
                    ForEach(candidates) { record in
                        Button {
                            onPick(record, remember)
                            dismiss()
                        } label: {
                            HStack {
                                PageRow(page: record, subtitle: PageDirectory.path(of: record, context: context).nilIfEmpty)
                                if record.notionID == selectedID {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                        .accessibilityLabel("目前的選擇")
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    if let message { Text(message) }
                }
            }
            .listStyle(.insetGrouped)
            .overlay {
                if candidates.isEmpty {
                    ContentUnavailableView(filter.isEmpty ? "沒有可以選的項目" : "找不到「\(filter)」",
                                           systemImage: kind == .dataSource ? "tablecells" : "doc.text")
                }
            }
            .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
