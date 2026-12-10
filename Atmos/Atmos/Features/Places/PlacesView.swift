import AtmosCore
import SwiftUI

/// 地點清單（底部列右邊的按鈕）：點一下回首頁那一頁；設定也在這裡。
/// 目前位置固定在第一個，其他是手動加的鄉鎮（可刪、可排序）。
struct PlacesView: View {
    @Environment(PlaceStore.self) private var places
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var editMode: EditMode = .inactive

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    ForEach(places.places) { p in
                        Button {
                            places.selectedID = p.id
                            dismiss()
                        } label: {
                            PlaceRow(place: p, report: model.report(for: p), selected: places.selectedID == p.id)
                        }
                        .buttonStyle(.plain)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        .listRowBackground(Color.clear)
                        .deleteDisabled(p.kind == .current)
                        .moveDisabled(p.kind == .current)
                    }
                    .onDelete { places.remove(at: $0) }
                    .onMove { places.move(from: $0, to: $1) }
                } else {
                    let results = TownDirectory.search(query)
                    if results.isEmpty {
                        Text("找不到「\(query)」").foregroundStyle(.secondary)
                    }
                    ForEach(results) { t in
                        Button {
                            places.add(t)
                            query = ""
                            dismiss()
                        } label: {
                            VStack(alignment: .leading) {
                                Text(t.town)
                                Text(t.county).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .tint(.primary)
                    }
                }
            }
            .listStyle(.plain)
            .environment(\.editMode, $editMode)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "加入鄉鎮，例如 板橋")
            .navigationTitle("天氣")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("設定")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editMode.isEditing ? "完成" : "編輯") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// 一個地點：小卡片，底色是那個地點的天空。
private struct PlaceRow: View {
    var place: Place
    var report: WeatherReport?
    var selected: Bool

    var body: some View {
        let palette = SkyPalette.make(report?.scene ?? SceneState())
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if place.kind == .current { Image(systemName: "location.fill").font(.caption) }
                    Text(report?.town?.town ?? place.title).font(.title3.weight(.semibold))
                }
                Text(place.subtitle).font(.subheadline).foregroundStyle(AtmosColor.secondaryText)
                Spacer(minLength: 6)
                if let rain = report?.rain, rain.forecast.state != .dry {
                    Text(RainSummary.make(rain.forecast, now: report?.isDemo == true ? report!.generatedAt : Date()).headline)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AtmosColor.rainLight)
                } else if let c = report?.condition {
                    Text(c.label).font(.subheadline)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(Fmt.temp(report?.now.temperature?.value)).font(.system(size: 44, weight: .light).monospacedDigit())
                if let r = report {
                    Text("最高 \(Fmt.temp(r.todayHigh?.value)) 最低 \(Fmt.temp(r.todayLow?.value))")
                        .font(.caption).foregroundStyle(AtmosColor.secondaryText)
                }
            }
        }
        .padding(16)
        .frame(minHeight: 104)
        .foregroundStyle(AtmosColor.primaryText)
        .background {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(LinearGradient(colors: [palette.top, palette.bottom], startPoint: .top, endPoint: .bottom))
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(.white.opacity(0.6), lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
