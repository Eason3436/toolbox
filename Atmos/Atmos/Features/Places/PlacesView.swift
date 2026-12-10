import AtmosCore
import SwiftUI

/// 地點管理：目前位置固定在第一個，其他是手動加的鄉鎮（可刪、可排序）。
struct PlacesView: View {
    @Environment(PlaceStore.self) private var places
    @Environment(AppModel.self) private var model
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(places.places) { p in
                    Button {
                        places.selectedID = p.id
                    } label: {
                        row(p)
                    }
                    .tint(.primary)
                    .deleteDisabled(p.kind == .current)
                }
                .onDelete { places.remove(at: $0) }
                .onMove { places.move(from: $0, to: $1) }
            }
            .navigationTitle("地點")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("加入鄉鎮", systemImage: "plus") { adding = true }
                }
            }
            .sheet(isPresented: $adding) { TownSearchView() }
        }
    }

    private func row(_ p: Place) -> some View {
        let r = model.report(for: p)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if p.kind == .current { Image(systemName: "location.fill").font(.caption) }
                    Text(p.title).font(.headline)
                }
                Text(p.subtitle).font(.subheadline).foregroundStyle(.secondary)
                if let rain = r?.rain, rain.forecast.state != .dry, rain.forecast.state != .unknown {
                    Text(RainSummary.make(rain.forecast, now: Date()).headline)
                        .font(.caption).foregroundStyle(.cyan)
                }
            }
            Spacer()
            if let r {
                Image(systemName: r.symbol).symbolRenderingMode(.multicolor)
                Text(Fmt.temp(r.current?.temperature)).font(.title2).monospacedDigit()
            }
            if places.selectedID == p.id {
                Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("目前顯示")
            }
        }
        .contentShape(Rectangle())
    }
}

/// 搜尋全台 368 個鄉鎮市區。
private struct TownSearchView: View {
    @Environment(PlaceStore.self) private var places
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List(TownDirectory.search(query)) { t in
                Button {
                    places.add(t)
                    dismiss()
                } label: {
                    VStack(alignment: .leading) {
                        Text(t.town)
                        Text(t.county).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tint(.primary)
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "縣市或鄉鎮，例如 板橋")
            .navigationTitle("加入鄉鎮")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
        }
    }
}
