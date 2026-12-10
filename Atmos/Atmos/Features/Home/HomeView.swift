import AtmosCore
import SwiftUI

/// 首頁：動態天空＋左右滑換地點；底部浮動列（雷達地圖｜頁碼｜地點清單）。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlaceStore.self) private var places

    @State private var showRadar = false
    @State private var showPlaces = false
    @State private var detail: DetailRoute?
    @State private var warning: WeatherReport.ActiveWarning?

    var body: some View {
        @Bindable var places = places
        let report = model.report(for: places.selected)
        let scene = report?.scene ?? SceneState()
        let palette = SkyPalette.make(scene)

        ZStack {
            WeatherSceneView(state: scene)

            TabView(selection: $places.selectedID) {
                ForEach(places.places) { p in
                    PlacePage(place: p,
                              onDetail: { detail = $0 },
                              onWarning: { warning = $0 },
                              onRadar: { showRadar = true })
                        .tag(p.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .bottom) { bottomBar }
        .environment(\.sceneTint, palette.cardTint)
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showRadar) {
            RadarScreen(focus: report?.coordinate)
        }
        .sheet(isPresented: $showPlaces) {
            PlacesView()
        }
        .sheet(item: $detail) { route in
            if let report {
                DetailSheet(report: report, metric: route.metric, day: route.day)
                    .environment(\.sceneTint, palette.cardTint)
            }
        }
        .sheet(item: $warning) { w in
            WarningDetail(warning: w)
        }
        .onChange(of: places.selectedID) { model.selectionChanged() }
        .task { openDemoScreen() }
    }

    private var bottomBar: some View {
        HStack {
            Button { showRadar = true } label: {
                Image(systemName: "map").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("雷達地圖")

            Spacer()
            PageDots(places: places.places, selectedID: places.selectedID)
            Spacer()

            Button { showPlaces = true } label: {
                Image(systemName: "list.bullet").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("地點與設定")
        }
        .padding(.horizontal, Spacing.page)
        .padding(.bottom, 4)
    }

    /// CI 截圖：`-AtmosScreen radar|radar-live|places|detail-<metric>|warning`（只有啟動參數會帶）
    private func openDemoScreen() {
        guard let s = DemoScenario.screenArgument else { return }
        if s.hasPrefix("radar") { showRadar = true }
        else if s == "places" { showPlaces = true }
        else if s == "warning" { warning = model.report(for: places.selected)?.warnings.first }
        else if s.hasPrefix("detail-"), let m = Metric(rawValue: String(s.dropFirst(7))) { detail = DetailRoute(metric: m) }
    }
}

/// 頁碼：目前位置用定位符號，其他是點。
struct PageDots: View {
    var places: [Place]
    var selectedID: String

    var body: some View {
        HStack(spacing: 7) {
            ForEach(places) { p in
                let on = p.id == selectedID
                Group {
                    if p.kind == .current {
                        Image(systemName: "location.fill").font(.system(size: 9, weight: .bold))
                    } else {
                        Circle().frame(width: 7, height: 7)
                    }
                }
                .foregroundStyle(on ? AtmosColor.primaryText : AtmosColor.tertiaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .animation(Motion.press, value: selectedID)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \((places.firstIndex { $0.id == selectedID } ?? 0) + 1) 頁，共 \(places.count) 頁")
    }
}
