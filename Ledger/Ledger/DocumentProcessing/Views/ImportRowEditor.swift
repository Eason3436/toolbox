import SwiftUI
import SwiftData

/// 修改匯入預覽裡的一筆
struct ImportRowEditor: View {
    @State private var row: ImportRow
    @State private var amountText: String
    @State private var date: Date
    /// 備份檔照原樣還原，帳戶、分類、類型不能改
    let allowsMapping: Bool
    var onSave: (ImportRow) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.order) private var accounts: [Account]
    @Query(sort: \Category.order) private var categories: [Category]

    init(row: ImportRow, allowsMapping: Bool, onSave: @escaping (ImportRow) -> Void) {
        _row = State(initialValue: row)
        _amountText = State(initialValue: row.amount.map { Money.plain($0) } ?? "")
        _date = State(initialValue: row.date ?? .now)
        self.allowsMapping = allowsMapping
        self.onSave = onSave
    }

    private var openAccounts: [Account] { accounts.filter { !$0.archived || $0.id == row.accountID || $0.id == row.toAccountID } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名稱", text: $row.title)
                    LabeledContent("金額") {
                        TextField("0", text: $amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                    }
                    DatePicker("日期", selection: $date)
                }
                if allowsMapping {
                    Section {
                        Picker("類型", selection: $row.kind) {
                            ForEach(EntryKind.allCases) { Text($0.label).tag($0) }
                        }
                        Picker(row.kind == .transfer ? "轉出帳戶" : "帳戶", selection: $row.accountID) { accountOptions }
                        if row.kind == .transfer {
                            Picker("轉入帳戶", selection: $row.toAccountID) { accountOptions }
                        } else {
                            Picker("分類", selection: $row.categoryID) {
                                Text("未分類").tag(UUID?.none)
                                ForEach(categories.filter { $0.isIncome == (row.kind == .income) }) { Text($0.fullName).tag(Optional($0.id)) }
                            }
                        }
                    } footer: {
                        if row.kind == .transfer { Text("轉帳只移動帳戶餘額，不算收入也不算支出。") }
                    }
                }
                Section("備註") { TextField("備註", text: $row.note, axis: .vertical).lineLimit(1...4) }
            }
            .navigationTitle("修改這筆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(role: .confirm, action: save).disabled(!isValid) }
            }
        }
    }

    @ViewBuilder
    private var accountOptions: some View {
        Text("未指定").tag(UUID?.none)
        ForEach(openAccounts) { Text($0.name).tag(Optional($0.id)) }
    }

    private var isValid: Bool {
        guard (Money.parse(amountText) ?? 0) > 0, !row.title.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        guard allowsMapping, row.kind == .transfer else { return true }
        return row.accountID != nil && row.toAccountID != nil && row.accountID != row.toAccountID
    }

    private func save() {
        var edited = row
        edited.title = row.title.trimmingCharacters(in: .whitespaces)
        edited.amount = Money.parse(amountText)
        edited.date = date
        if edited.kind != .transfer { edited.toAccountID = nil }
        if let id = edited.categoryID, let category = categories.first(where: { $0.id == id }), category.isIncome != (edited.kind == .income) {
            edited.categoryID = nil
        }
        edited.markReviewed()
        onSave(edited)
        dismiss()
    }
}
