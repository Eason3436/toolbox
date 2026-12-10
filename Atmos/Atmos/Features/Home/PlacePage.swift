import AtmosCore
import SwiftUI

/// 一個地點的整頁。順序依規格：地點 → 氣溫 → 天氣 → 高低溫 → 體感 → 警特報 → 一小時降雨 → 逐時 → 一週 → 空氣品質 → 雷達 → 各項數值。
/// 會變的地方：快下雨、正在下雨時降雨卡是完整版、雷達緊接在下面；沒雨時降雨卡縮成一行。
struct PlacePage: View {
    var place: Place
    var onDetail: (DetailRoute) -> Void
    var onWarning: (WeatherReport.ActiveWarning) -> Void
    var onRadar: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let report = model.report(for: place)
        ScrollView {
            VStack(spacing: Spacing.cardGap) {
                HeroHeader(place: place, report: report)
                    .padding(.bottom, Spacing.m)

                if let r = report {
                    content(r)
                } else if model.loading.contains(place.id) || place.coordinate == nil && !model.locationDenied {
                    ProgressView().tint(.white).padding(.top, 40)
                } else {
                    unavailable
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, Spacing.bottomBar + 12)
            .animation(Motion.layout(reduceMotion: reduceMotion), value: report?.rainState)
        }
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(Self.demoAnchor)
        .refreshable { await model.refresh(force: true) }
    }

    @ViewBuilder
    private func content(_ r: WeatherReport) -> some View {
        ForEach(r.warnings) { w in
            WarningCard(warning: w).cardButton { onWarning(w) }
        }

        if r.rainIsRelevant {
            NowcastCard(report: r, compact: false, onRadar: onRadar)
            RadarSummaryCard(report: r, onOpen: onRadar)
        } else {
            NowcastCard(report: r, compact: true, onRadar: onRadar)
                .cardButton { onDetail(DetailRoute(metric: .precipitation)) }
        }

        HourlyCard(report: r, onOpen: { onDetail(DetailRoute(metric: .conditions)) })
        WeekCard(report: r, onOpen: { onDetail(DetailRoute(metric: .conditions, day: $0)) })
        AirQualityCard(report: r).cardButton { onDetail(DetailRoute(metric: .airQuality)) }
        if !r.rainIsRelevant {
            RadarSummaryCard(report: r, onOpen: onRadar)
        }
        MetricGrid(report: r, onDetail: { onDetail(DetailRoute(metric: $0)) })
        SourcesFooter(report: r)
    }

    /// CI 截圖：`-AtmosScreen scrolled-mid`／`scrolled-bottom` 直接停在頁面中間／底部。
    private static var demoAnchor: UnitPoint {
        switch DemoScenario.screenArgument {
        case "scrolled-mid": .center
        case "scrolled-bottom": .bottom
        default: .top
        }
    }

    private var unavailable: some View {
        VStack(spacing: 8) {
            Image(systemName: place.kind == .current ? "location.slash" : "icloud.slash").font(.title2)
            Text(place.kind == .current && model.locationDenied
                 ? "沒有定位權限。到「設定 › 隱私權 › 定位服務」允許 Atmos，或在地點清單加一個鄉鎮。"
                 : "還沒有資料，下拉重新整理")
                .font(AtmosFont.secondary)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(AtmosColor.secondaryText)
        .padding(.top, 40)
    }
}

/// 地點、大氣溫、天氣、高低溫、體感。
struct HeroHeader: View {
    var place: Place
    var report: WeatherReport?
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 92

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 5) {
                if place.kind == .current {
                    Image(systemName: "location.fill").font(.footnote)
                }
                Text(report?.town?.town ?? place.title)
            }
            .font(.title2.weight(.medium))
            .padding(.top, 36)

            Text(Fmt.temp(report?.now.temperature?.value))
                .font(AtmosFont.hero(heroSize))
                .contentTransition(.numericText())
                .padding(.leading, heroSize * 0.12)       // 度數符號讓數字看起來偏左

            if let r = report {
                Text(r.condition?.label ?? "—").font(.title3.weight(.medium))
                HStack(spacing: 10) {
                    Text("最高 \(Fmt.temp(r.todayHigh?.value))")
                    Text("最低 \(Fmt.temp(r.todayLow?.value))")
                }
                .font(.headline)
                if let a = r.now.apparentTemperature {
                    Text("體感 \(Fmt.temp(a.value))")
                        .font(AtmosFont.secondary)
                        .foregroundStyle(AtmosColor.secondaryText)
                }
                badges(r).padding(.top, 6)
            }
        }
        .foregroundStyle(AtmosColor.primaryText)
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func badges(_ r: WeatherReport) -> some View {
        HStack(spacing: 6) {
            if r.isDemo { SourceTag(text: "示範資料", color: AtmosColor.advisory) }
            if r.isStale { SourceTag(text: "離線 · 舊資料", color: AtmosColor.advisory) }
            if let s = r.station {
                Text("\(s.name)站 \(Fmt.distance(s.distance)) · \(Fmt.ago(s.observedAt, now: r.isDemo ? r.generatedAt : Date()))")
                    .font(.caption)
                    .foregroundStyle(AtmosColor.tertiaryText)
            } else if let t = r.now.temperature {
                Text(t.source.shortLabel).font(.caption).foregroundStyle(AtmosColor.tertiaryText)
            }
        }
    }
}

/// 最下面：資料來源、更新時間、各來源的問題（照實列出）。
struct SourcesFooter: View {
    var report: WeatherReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("更新於 \(Fmt.time(report.generatedAt)) · 預報：\(report.preference.label)")
            Text(sourceLine)
            ForEach(report.problems, id: \.self) { p in
                Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(AtmosColor.advisory)
            }
        }
        .font(.caption)
        .foregroundStyle(AtmosColor.tertiaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private var sourceLine: String {
        var s = ["中央氣象署"]
        if report.air != nil { s.append("環境部") }
        if report.openMeteo != nil { s.append("Open-Meteo（CC BY 4.0）") }
        return "資料來源：" + s.joined(separator: "、")
    }
}
