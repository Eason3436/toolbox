import SwiftUI
import SwiftData
import PhotosUI

/// 設定 → 匯入發票照片：一次選很多張，辨識後用時間＋金額找到原本的記帳，確認後填進去
struct ReceiptBatchView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Prefs.hideAmountsKey) private var hidden = false

    @State private var picked: [PhotosPickerItem] = []
    @State private var rows: [Row] = []
    @State private var running = false
    @State private var runTask: Task<Void, Never>?

    // 掃描動畫：整批共用一條時間軸，換下一張時掃描線不會重頭來
    @State private var thumbnail: UIImage?
    @State private var assets: DocumentScanAssets?
    @State private var motion = ScanMotion()
    @State private var clock = ScanClock()
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase

    struct Row: Identifiable {
        enum Status {
            case waiting, working
            /// 找到對應的記帳，還沒寫入
            case matched(Entry, Receipt)
            case filled(Entry)
            case added(Entry)
            case unmatched(Receipt, category: String)
            case failed(String)
        }
        let id = UUID()
        var item: PhotosPickerItem
        var state: Status = .waiting
    }

    private var pendingCount: Int { rows.count { if case .matched = $0.state { true } else { false } } }

    private var doneCount: Int {
        rows.filter { if case .waiting = $0.state { return false }; if case .working = $0.state { return false }; return true }.count
    }

    var body: some View {
        List {
            Section {
                PhotosPicker(selection: $picked, maxSelectionCount: nil, selectionBehavior: .ordered, matching: .images) {
                    Label("選擇發票照片", systemImage: "photo.on.rectangle.angled")
                }
                .disabled(running)
            } footer: {
                Text("在 iPhone 上辨識，照片不會存起來。用發票上的金額和前後一兩天內的時間找對應的記帳（店名對得上的優先），找到的按「填入」才會寫進記帳；找不到的可以直接新增一筆。")
            }

            if !rows.isEmpty {
                Section {
                    if running {
                        VStack(spacing: 14) {
                            DocumentStageView(image: thumbnail, bounds: CGSize(width: 190, height: 230), motion: motion, clock: clock,
                                              assets: $assets, onReady: { if !clock.isRunning { clock.start(at: .now) } })
                                .padding(.top, 10)
                            Text("正在辨識第 \(min(doneCount + 1, rows.count)) 張，共 \(rows.count) 張")
                                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                                .accessibilityAddTraits(.updatesFrequently)
                            Button("停止", action: stop).buttonStyle(.glass)
                        }
                        .frame(maxWidth: .infinity, minHeight: 330)
                    } else {
                        summary
                    }
                }
                if !running, pendingCount > 0 {
                    Section {
                        Button(action: fillAll) {
                            Text("填入 \(pendingCount) 筆記帳").font(.headline).frame(maxWidth: .infinity)
                        }
                    }
                }
                Section("結果") {
                    ForEach($rows) { $row in
                        rowView($row)
                    }
                }
            }
        }
        .navigationTitle("匯入發票照片")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            rows = items.map { Row(item: $0) }
            picked = []
            motion = ScanMotion()
            clock = ScanClock()
            runTask = Task { await runAll() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard running else { return }
            if phase == .background { clock.pause(at: .now) } else if assets != nil { clock.resume(at: .now) }
        }
        // 離開這一頁就停：之後才回來的結果不會再寫進記帳
        .onDisappear(perform: stop)
    }

    private var summary: some View {
        let matched = pendingCount
        let added = rows.count { row in
            switch row.state {
            case .filled, .added: true
            default: false
            }
        }
        let unmatched = rows.filter { if case .unmatched = $0.state { return true }; return false }.count
        let failed = rows.filter { if case .failed = $0.state { return true }; return false }.count
        return HStack(spacing: 0) {
            stat("可填入", matched, .primary)
            stat("已寫入", added, .green)
            stat("找不到", unmatched, .orange)
            stat("失敗", failed, .secondary)
        }
    }

    private func stat(_ title: String, _ n: Int, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func rowView(_ row: Binding<Row>) -> some View {
        switch row.wrappedValue.state {
        case .waiting:
            Label("等待中", systemImage: "clock").foregroundStyle(.secondary)
        case .working:
            HStack(spacing: 10) { ProgressView(); Text("辨識中…").foregroundStyle(.secondary) }
        case .matched(let e, _), .filled(let e), .added(let e):
            HStack(spacing: 12) {
                MerchantLogo(name: e.title, size: 32) {
                    Image(systemName: isPending(row.wrappedValue) ? "circle.dotted" : "checkmark.circle.fill")
                        .font(.title2).foregroundStyle(isPending(row.wrappedValue) ? Color.secondary : .green)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).lineLimit(1)
                    Text(e.date.formatted(.dateTime.month().day().hour().minute()) + "・" + label(for: row.wrappedValue))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Money.format(e.amount, hidden: hidden)).monospacedDigit()
            }
        case .unmatched(let r, let cat):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    MerchantLogo(name: r.store, size: 32) {
                        Image(systemName: "questionmark.circle.fill").font(.title2).foregroundStyle(.orange)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.store.isEmpty ? "發票" : r.store).lineLimit(1)
                        Text(r.date.isEmpty ? "沒有對應的記帳" : "\(r.date)・沒有對應的記帳")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(Money.format(r.total, hidden: hidden)).monospacedDigit()
                }
                Button("新增成一筆記帳", systemImage: "plus.circle") {
                    let e = add(r, category: cat)
                    row.wrappedValue.state = .added(e)
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
            }
        case .failed(let msg):
            Label(msg, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
        }
    }

    private func isPending(_ row: Row) -> Bool {
        if case .matched = row.state { return true }
        return false
    }

    private func label(for row: Row) -> String {
        switch row.state {
        case .matched: "可以填入"
        case .added: "新增"
        default: "已填入"
        }
    }

    // MARK: 處理

    private func runAll() async {
        running = true
        defer { running = false }
        var used: Set<UUID> = []
        for i in rows.indices {
            guard !Task.isCancelled else { return }
            rows[i].state = .working
            guard let data = try? await rows[i].item.loadTransferable(type: Data.self) else {
                rows[i].state = .failed("讀不到這張照片")
                continue
            }
            let image = await DocumentThumbnail.load(.photo(data), scale: displayScale)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { thumbnail = image }
            do {
                let (r, cat) = try await ReceiptService.analyze(imageData: data, income: false)
                guard !Task.isCancelled else { return }
                if let e = findEntry(for: r, excluding: used) {
                    used.insert(e.id)
                    rows[i].state = .matched(e, r)
                } else {
                    rows[i].state = .unmatched(r, category: cat)
                }
            } catch {
                guard !Task.isCancelled else { return }
                rows[i].state = .failed(error.localizedDescription)
            }
        }
    }

    private func stop() {
        guard running else { return }
        runTask?.cancel()
        runTask = nil
        clock = ScanClock()
        for i in rows.indices {
            switch rows[i].state {
            case .waiting, .working: rows[i].state = .failed("已停止，沒有辨識")
            default: break
            }
        }
    }

    /// 使用者確認後才把發票寫進對到的記帳。先全部標成已填入再補分店，連點兩下也只會寫一次
    private func fillAll() {
        var pending: [(Entry, Receipt)] = []
        for i in rows.indices {
            guard case .matched(let e, let r) = rows[i].state else { continue }
            // 等待確認時那筆記帳可能已經被刪掉
            guard !e.isDeleted, e.modelContext != nil else {
                rows[i].state = .failed("對應的記帳已經刪除")
                continue
            }
            pending.append((e, r))
            rows[i].state = .filled(e)
        }
        guard !pending.isEmpty else { return }
        Haptics.shared.success()
        Task {
            for (e, r) in pending { await fill(e, with: r) }
            try? context.save()
        }
    }

    /// 找對應的記帳（放寬：記帳時間常常跟發票時間對不上）
    /// - 金額相同（±1 元）；店名對得上時允許差 3%（折扣、四捨五入）
    /// - 發票有時間：前後 36 小時內；只有日期：前後 2 天內；沒有日期：最近 90 天且店名對得上
    /// - 分數越小越好：時間差＋金額差，店名對得上大幅加分，已經有發票的排後面
    private func findEntry(for r: Receipt, excluding used: Set<UUID>) -> Entry? {
        guard r.total > 0 else { return nil }
        let parsed = StatementValue.date(r.date)
        let slack: Double = max(1, r.total * 0.03)
        let lo = r.total - slack, hi = r.total + slack
        let expense = EntryKind.expense.rawValue
        let fetch = FetchDescriptor<Entry>(predicate: #Predicate<Entry> { e in
            e.kindRaw == expense && e.amount >= lo && e.amount <= hi
        })
        let candidates = ((try? context.fetch(fetch)) ?? []).filter { !used.contains($0.id) }
        guard !candidates.isEmpty else { return nil }
        let storeKey = BrandLogo.groupKey(for: r.store)
        let storeName = BranchMatcher.searchName(r.store)

        func sameStore(_ e: Entry) -> Bool {
            guard !r.store.isEmpty else { return false }
            if BrandLogo.groupKey(for: e.title) == storeKey { return true }
            return storeName.count >= 2 && e.title.localizedCaseInsensitiveContains(storeName)
        }

        func score(_ e: Entry) -> Double? {
            let store = sameStore(e)
            let amountDiff = abs(e.amount - r.total)
            // 金額不完全一樣時，一定要店名對得上
            if amountDiff > 1 && !store { return nil }
            var s: Double = amountDiff * 600
            if let p = parsed {
                let date = p.date, hasTime = p.hasTime
                let diff = abs(e.date.timeIntervalSince(date))
                if hasTime {
                    guard diff <= 36 * 3600 else { return nil }
                    s += diff
                } else {
                    let days = abs(Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: e.date),
                                                                   to: Calendar.current.startOfDay(for: date)).day ?? 99)
                    guard days <= 2 else { return nil }
                    s += 3600 + Double(days) * 86400
                }
            } else {
                guard e.date > .now.addingTimeInterval(-90 * 86400), store else { return nil }
                s += 86400
            }
            if store { s -= 6 * 3600 }
            if e.receiptJSON != nil { s += 30 * 86400 }
            return s
        }
        return candidates.compactMap { e in score(e).map { (e, $0) } }.min { $0.1 < $1.1 }?.0
    }

    private func fill(_ e: Entry, with r: Receipt) async {
        e.receiptJSON = r.json
        if e.title.trimmingCharacters(in: .whitespaces).isEmpty || e.title == "未命名" || PayMethod.isPayMethod(e.title),
           !r.store.isEmpty {
            e.title = r.store
        }
        await BranchMatcher.apply(receipt: r, to: e)
        await BranchMatcher.refineBranchName(e)
    }

    private func add(_ r: Receipt, category: String) -> Entry {
        let cat = Store.categories(income: false).first { $0.name == category }
        let account = Store.account(id: Prefs.defaultAccountID) ?? Store.accounts().first
        let date = StatementValue.date(r.date)?.date ?? .now
        let e = Entry(title: r.store.isEmpty ? "未命名" : r.store, amount: r.total, kind: .expense, date: date,
                      category: cat, account: account)
        e.receiptJSON = r.json
        context.insert(e)
        try? context.save()
        Task {
            await BranchMatcher.apply(receipt: r, to: e)
            await BranchMatcher.refineBranchName(e)
            try? context.save()
        }
        return e
    }
}
