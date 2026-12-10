import AtmosCore
import SwiftUI

/// 今日頁（規劃書的首頁順序）：地點＋更新時間 → 氣溫 → 警特報 → 一小時降雨 → 逐時／3 小時 → 一週 → AQI → 細節。
/// 正在下雨或快下雨時，降雨卡移到氣溫上面。
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlaceStore.self) private var places
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let place = places.selected
        let report = model.report(for: place)
        NavigationStack {
            ZStack {
                SkyBackground(kind: WeatherSymbol.kind(weather: report?.weatherText),
                              daytime: report?.isDaytime ?? true)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: report?.weatherText)
                ScrollView {
                    if let report {
                        content(report)
                    } else {
                        placeholder(place)
                    }
                }
                .refreshable { await model.refresh(force: true) }
                .scrollIndicators(.hidden)
            }
            .environment(\.colorScheme, .dark)
            .toolbar {
                ToolbarItem(placement: .principal) { placeMenu(place) }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: -

    @ViewBuilder private func content(_ r: WeatherReport) -> some View {
        let rainFirst = r.rain.map { [RainState.approaching, .raining, .easing].contains($0.forecast.state) } ?? false
        LazyVStack(spacing: 14) {
            HeaderView(report: r, loading: model.loading.contains(r.place.id))
            if !r.warnings.isEmpty { WarningsCard(warnings: r.warnings) }
            if rainFirst, let rain = r.rain { RainCard(output: rain, now: Date()) }
            CurrentView(report: r)
            if !rainFirst, let rain = r.rain { RainCard(output: rain, now: Date()) }
            if !r.hourly.isEmpty || !r.periods.isEmpty { HourlyCard(points: r.hourly, periods: r.periods, report: r) }
            if !r.days.isEmpty { WeekCard(days: r.days) }
            AirCard(air: r.air, missingKey: r.airMissingKey)
            DetailsGrid(report: r)
            SourcesFooter(report: r)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
    }

    @ViewBuilder private func placeholder(_ place: Place) -> some View {
        VStack(spacing: 12) {
            if place.kind == .current && place.coordinate == nil {
                if model.locationDenied {
                    ContentUnavailableView {
                        Label("沒有定位權限", systemImage: "location.slash")
                    } description: {
                        Text("到「設定 › 隱私權 › 定位服務」允許，或在「地點」加一個鄉鎮。")
                    }
                } else {
                    ProgressView("正在定位…")
                }
            } else {
                ProgressView("正在讀取 \(place.title) 的天氣…")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 400)
    }

    private func placeMenu(_ selected: Place) -> some View {
        Menu {
            Picker("地點", selection: Binding(get: { places.selectedID }, set: { places.selectedID = $0 })) {
                ForEach(places.places) { p in
                    Label(p.title, systemImage: p.kind == .current ? "location.fill" : "mappin").tag(p.id)
                }
            }
        } label: {
            HStack(spacing: 4) {
                if selected.kind == .current { Image(systemName: "location.fill").font(.caption) }
                Text(selected.title).font(.headline)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
        }
        .accessibilityLabel("切換地點，目前是\(selected.title)")
    }
}

/// 地點副標＋更新時間。
private struct HeaderView: View {
    var report: WeatherReport
    var loading: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(report.place.subtitle)
            Text("·")
            if loading {
                ProgressView().controlSize(.mini)
                Text("更新中")
            } else if report.isStale {
                Image(systemName: "wifi.slash")
                Text("離線資料")
            } else {
                Text("更新於 \(Fmt.time(report.generatedAt))")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }
}

/// 大字氣溫、天氣、體感、今日高低溫。
private struct CurrentView: View {
    var report: WeatherReport

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: report.symbol)
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 44))
                .accessibilityHidden(true)
            Text(Fmt.temp(report.current?.temperature))
                .font(.system(size: 84, weight: .thin, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            if let w = report.weatherText { Text(w).font(.title3) }
            HStack(spacing: 14) {
                if let a = report.apparentTemperature { Text("體感 \(Fmt.temp(a))") }
                if let hi = report.todayHigh, let lo = report.todayLow {
                    Text("最高 \(Fmt.temp(hi))  最低 \(Fmt.temp(lo))")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if let c = report.current {
                Text("\(c.stationName)測站 · \(Fmt.distance(c.distance)) · \(Fmt.time(c.observedAt)) 觀測")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                Text("附近沒有可用的測站觀測").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// 警特報：照官方文字，不改寫。
private struct WarningsCard: View {
    var warnings: [WeatherWarning]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "天氣警特報", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            ForEach(Array(warnings.enumerated()), id: \.offset) { _, w in
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.title).font(.headline)
                    if !w.areas.isEmpty { Text(w.areas.joined(separator: "、")).font(.subheadline) }
                    if let end = w.validUntil {
                        Text("到 \(end.formatted(.dateTime.month().day().hour().minute()))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text("中央氣象署 W-C0033-001").font(.caption2).foregroundStyle(.tertiary)
        }
        .card()
    }
}
