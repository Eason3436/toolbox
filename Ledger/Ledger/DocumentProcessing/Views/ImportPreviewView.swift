import SwiftUI
import SwiftData

/// 匯入預覽：總筆數、可匯入、需要確認、重複。勾選和修改都在這裡，按下匯入才寫入帳本
struct ImportPreviewView: View {
    let batch: ImportBatch
    let errorText: String?
    /// 改動整份預覽（勾選、換帳戶、編輯）
    var update: (@escaping (inout ImportBatch) -> Void) -> Void
    var onCommit: () -> Void

    @Query(sort: \Account.order) private var accounts: [Account]
    @State private var editing: ImportRow?

    private var openAccounts: [Account] { accounts.filter { !$0.archived } }

    var body: some View {
        List {
            Section {
                ImportCountsView(batch: batch)
            } footer: {
                Text(footer)
            }
            if let errorText {
                Section { Label(errorText, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            ImportRowSection(title: "需要確認", note: "這些不會自動匯入。看過沒問題就勾選，或點進去修改。",
                             rows: batch.rows.filter { $0.status == .needsReview }, accounts: accounts, update: update) { editing = $0 }
            ImportRowSection(title: "可匯入", rows: batch.rows.filter { $0.status == .ready }, accounts: accounts, update: update) { editing = $0 }
            ImportRowSection(title: "已經在帳本裡", rows: batch.rows.filter { $0.status == .duplicate }, accounts: accounts,
                             update: update) { editing = $0 }
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: onCommit) {
                Text(commitTitle).font(.headline).frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.glassProminent)
            .disabled(!canCommit)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .sheet(item: $editing) { row in
            ImportRowEditor(row: row, allowsMapping: batch.allowsMapping) { edited in
                update { batch in
                    guard let i = batch.rows.firstIndex(where: { $0.id == edited.id }) else { return }
                    batch.rows[i] = edited
                }
            }
        }
    }

    private var footer: String {
        var parts: [String] = []
        if batch.mergedTransfers > 0 { parts.append("有 \(batch.mergedTransfers) 筆轉出和轉入是同一筆錢，已合成轉帳。") }
        if !batch.extras.isEmpty { parts.append("另外會加入\(batch.extras.joined(separator: "、"))。") }
        parts.append("按下匯入之前不會寫入帳本。")
        return parts.joined()
    }

    private var canCommit: Bool { batch.includedCount > 0 || !batch.extras.isEmpty }

    private var commitTitle: String {
        if batch.includedCount > 0 { return "匯入 \(batch.includedCount) 筆" }
        return batch.extras.isEmpty ? "沒有要匯入的交易" : "匯入其他資料"
    }
}

private struct ImportCountsView: View {
    let batch: ImportBatch

    var body: some View {
        // 字級放大時改成直排，數字不會擠在一起
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { counts }
            VStack(spacing: 12) { counts }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var counts: some View {
        count("總筆數", batch.total)
        count("可匯入", batch.count(.ready))
        count("需要確認", batch.count(.needsReview))
        count("重複", batch.count(.duplicate))
    }

    private func count(_ title: String, _ value: Int) -> some View {
        VStack(spacing: 2) {
            Text(value, format: .number).font(.title2.weight(.semibold)).monospacedDigit()
                .foregroundStyle(value == 0 ? .secondary : .primary)
                .contentTransition(.numericText(value: Double(value)))
            Text(title).font(.footnote).foregroundStyle(.secondary).fixedSize()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct ImportRowSection: View {
    let title: String
    var note: String?
    let rows: [ImportRow]
    let accounts: [Account]
    var update: (@escaping (inout ImportBatch) -> Void) -> Void
    var onEdit: (ImportRow) -> Void

    var body: some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    HStack(spacing: 12) {
                        Button(row.isIncluded ? "取消勾選\(row.title)" : "勾選\(row.title)",
                               systemImage: row.isIncluded ? "checkmark.circle.fill" : "circle") { toggle(row) }
                            .labelStyle(.iconOnly)
                            .font(.title3)
                            .foregroundStyle(row.isIncluded ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                            .frame(minWidth: 32, minHeight: 44)
                            .buttonStyle(.plain)
                            // 重複的不能直接勾：要匯入就點進去看過、改過
                            .disabled(row.status == .duplicate || !row.isComplete)
                        Button { onEdit(row) } label: {
                            ImportRowSummary(row: row, detail: detail(row)).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                Text("\(title)（\(rows.count)）")
            } footer: {
                if let note { Text(note) }
            }
        }
    }

    private func toggle(_ row: ImportRow) {
        update { batch in
            guard let i = batch.rows.firstIndex(where: { $0.id == row.id }) else { return }
            batch.rows[i].isIncluded.toggle()
        }
    }

    private func detail(_ row: ImportRow) -> String {
        var parts = [row.date.map { DateText.localized($0, "yMMMd") } ?? "沒有日期"]
        if let name = row.accountID.flatMap({ id in accounts.first { $0.id == id }?.name }) ?? (row.accountName.isEmpty ? nil : row.accountName) {
            let target = row.toAccountID.flatMap { id in accounts.first { $0.id == id }?.name }
            parts.append(row.kind == .transfer ? "\(name) → \(target ?? "未指定")" : name)
        }
        if let duplicate = row.duplicateOf { parts.append("跟「\(duplicate)」重複") }
        parts += row.issues.map(\.message)
        return parts.joined(separator: "・")
    }
}

extension ImportRow.Issue {
    var message: String {
        switch self {
        case .missingDate: "沒有日期"
        case .missingAmount: "沒有金額"
        case .unclearDirection: "檔案沒寫是收入還是支出"
        case .unknownAccount(let name): "沒有「\(name)」這個帳戶"
        case .foreignCurrency(let code): "幣別是 \(code)"
        case .similarEntry(let title): "帳本裡有同金額的「\(title)」"
        case .repeatedInFile: "檔案裡有一樣的一筆"
        case .possibleTransfer(let reason): reason
        }
    }
}
