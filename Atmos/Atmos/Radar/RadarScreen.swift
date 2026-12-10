import AtmosCore
import MapKit
import SwiftUI

/// 全螢幕雷達地圖：浮動玻璃控制、圖例、Wake 時間軸（過去兩小時觀測｜最新｜App 外延的未來一小時）。
struct RadarScreen: View {
    var focus: Coordinate?
    @Environment(AppModel.self) private var model
    @Environment(PlaceStore.self) private var places
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var probe: Probe?
    @State private var recenter = 0
    @State private var showSettings = false
    @State private var scrubbing = false

    struct Probe: Equatable {
        var coordinate: Coordinate
        var dBZ: Double?
        var rainfall: Double?
        var town: Town?
    }

    private var radar: RadarController { model.radar }

    var body: some View {
        @Bindable var radar = radar
        ZStack(alignment: .bottom) {
            RadarMapView(image: displayedImage, bounds: displayedBounds, opacity: radar.opacity,
                         places: places.places, focus: focus, recenterToken: recenter, onTap: inspect)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                if let probe { probeCard(probe).transition(.move(edge: .bottom).combined(with: .opacity)) }
                legend
                if radar.layer == .reflectivity { timelinePanel } else { rainfallPanel }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .animation(Motion.layout(reduceMotion: reduceMotion), value: probe)
        }
        .overlay(alignment: .top) { topBar }
        .preferredColorScheme(.dark)
        .onAppear { radar.load() }
        .onDisappear { radar.stop() }
        .sheet(isPresented: $showSettings) { settingsSheet.presentationDetents([.height(220)]) }
    }

    private var displayedImage: CGImage? {
        radar.layer == .reflectivity ? radar.current?.image : radar.rainfallImage?.0
    }

    private var displayedBounds: GeoBounds? {
        radar.layer == .reflectivity ? (radar.current?.bounds ?? radar.frames.first(where: { $0.bounds != nil })?.bounds)
            : radar.rainfallImage?.1
    }

    // MARK: - 上方

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("關閉雷達地圖")

            Spacer()

            GlassEffectContainer {
                HStack(spacing: 8) {
                    Menu {
                        Picker("圖層", selection: Bindable(radar).layer) {
                            ForEach(RadarProvider.Layer.allCases) { l in
                                Label(l.title, systemImage: l.systemImage).tag(l)
                            }
                        }
                    } label: {
                        Image(systemName: "square.3.layers.3d").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("圖層：\(radar.layer.title)")

                    Button { showSettings = true } label: {
                        Image(systemName: "slider.horizontal.3").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("顯示設定")

                    Button { recenter += 1 } label: {
                        Image(systemName: "location.fill").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("回到目前位置")
                    .disabled(focus == nil)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - 時間軸

    private var timelinePanel: some View {
        @Bindable var radar = radar
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Button { radar.togglePlay() } label: {
                    Image(systemName: radar.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(radar.isPlaying ? "暫停" : "播放")
                .disabled(radar.frames.filter { $0.image != nil }.count < 2)

                VStack(alignment: .leading, spacing: 1) {
                    if let f = radar.current {
                        Text(radar.label(for: f))
                            .font(.headline.monospacedDigit())
                            .contentTransition(.numericText())
                        Text(kindText(f))
                            .font(.caption)
                            .foregroundStyle(f.kind == .forecast ? AtmosColor.estimate : AtmosColor.secondaryText)
                    } else {
                        Text(radar.loading ? "載入雷達…" : (radar.error ?? "沒有雷達資料")).font(.headline)
                    }
                }
                Spacer()
                if radar.loading { ProgressView().controlSize(.small) }
            }

            if radar.frames.count > 1 {
                WakeTimeline(count: radar.frames.count, selection: $radar.selected,
                             tint: { i in tickColor(i) }, labels: timelineLabels,
                             describe: { i in radar.frames.indices.contains(i) ? radar.label(for: radar.frames[i]) + "，" + kindText(radar.frames[i]) : "" },
                             accessibilityLabel: "雷達時間", restHeight: 18,
                             onScrubbing: { s in
                                 scrubbing = s
                                 if s { radar.stop() }
                             })
            }
        }
        .padding(14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    private var timelineLabels: [Int: String] {
        var out: [Int: String] = [:]
        if let first = radar.frames.first { out[0] = Fmt.time(first.time) }
        if let li = radar.latestIndex { out[li] = "現在" }
        if let last = radar.frames.indices.last, radar.frames[last].kind == .forecast { out[last] = "+1 小時" }
        return out
    }

    private func tickColor(_ i: Int) -> Color {
        guard radar.frames.indices.contains(i) else { return .white }
        let f = radar.frames[i]
        if f.image == nil { return .white.opacity(0.35) }
        switch f.kind {
        case .history: return .white
        case .latest: return AtmosColor.rainLight
        case .forecast: return AtmosColor.estimate
        }
    }

    private func kindText(_ f: RadarController.Frame) -> String {
        switch f.kind {
        case .history: return f.image == nil ? (f.failed ? "這張沒有資料" : "載入中") : "雷達觀測"
        case .latest: return "雷達觀測 · \(Fmt.ago(f.time))"
        case .forecast: return radar.motion == nil ? "無法估計移動，沒有預報影格" : "App 外延估計（假設雨區等速移動）"
        }
    }

    private var rainfallPanel: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(radar.layer.title).font(.headline)
                Text([radar.rainfallTime.map { "資料 \(Fmt.time($0))" }, radar.layer.detail].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(AtmosColor.secondaryText)
            }
            Spacer()
            if radar.rainfallImage == nil { ProgressView().controlSize(.small) }
        }
        .padding(14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    // MARK: - 圖例

    private var legend: some View {
        HStack(spacing: 8) {
            if radar.layer == .reflectivity {
                Text("dBZ").font(.caption2.weight(.semibold))
                Text("10").font(.caption2.monospacedDigit())
                LinearGradient(colors: stride(from: RadarColorScale.displayMinimumDBZ, through: 65, by: 5).compactMap { RadarColorScale.color(dBZ: $0).map(AtmosColor.rgba) },
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 6).clipShape(Capsule())
                Text("65").font(.caption2.monospacedDigit())
            } else {
                Text("mm").font(.caption2.weight(.semibold))
                Text("1").font(.caption2.monospacedDigit())
                LinearGradient(colors: RainfallColorScale.thresholds.map { AtmosColor.rgba($0.1) }, startPoint: .leading, endPoint: .trailing)
                    .frame(height: 6).clipShape(Capsule())
                Text("300").font(.caption2.monospacedDigit())
            }
        }
        .foregroundStyle(AtmosColor.secondaryText)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(radar.layer == .reflectivity ? "色階：10 到 65 dBZ，藍、綠、黃、紅、紫" : "色階：1 到 300 毫米")
    }

    // MARK: - 點地圖

    private func inspect(_ c: Coordinate) {
        var p = Probe(coordinate: c, town: TownDirectory.nearest(to: c))
        if radar.layer == .reflectivity {
            p.dBZ = radar.current?.grid?.value(at: c)
        }
        probe = p
        Haptics.selection()
    }

    private func probeCard(_ p: Probe) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(p.town.map { "\($0.county)\($0.town)" } ?? "這裡").font(.headline)
                if radar.layer == .reflectivity {
                    if let z = p.dBZ {
                        let rate = ReflectivityRain.rate(dBZ: z)
                        Text("回波 \(Int(z.rounded())) dBZ").font(.subheadline.monospacedDigit())
                        Text(rate >= RainIntensity.threshold
                             ? "估計雨強約 \(Fmt.number(rate)) mm/h（\(RainIntensity(rate: rate).label)，App 以 Z-R 換算）"
                             : "幾乎沒有降雨回波")
                            .font(.caption).foregroundStyle(AtmosColor.secondaryText)
                    } else {
                        Text("這張雷達圖在這裡沒有資料").font(.subheadline).foregroundStyle(AtmosColor.secondaryText)
                    }
                }
            }
            Spacer()
            if let t = p.town {
                Button("加入地點") {
                    places.add(t)
                    Haptics.impact()
                    dismiss()
                }
                .buttonStyle(.glass)
                .font(.subheadline.weight(.semibold))
            }
            Button { probe = nil } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                .buttonStyle(.plain)
                .foregroundStyle(AtmosColor.secondaryText)
                .accessibilityLabel("關閉")
        }
        .padding(14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    private var settingsSheet: some View {
        @Bindable var radar = radar
        return VStack(alignment: .leading, spacing: 18) {
            Text("顯示設定").font(.headline)
            WakeSlider(title: "透明度", value: $radar.opacity)
            WakeSlider(title: "播放速度", value: $radar.speed, format: { v in "\(Fmt.number(0.5 + v * 3.5))×" })
        }
        .padding(20)
        .presentationBackground(.thinMaterial)
    }
}
