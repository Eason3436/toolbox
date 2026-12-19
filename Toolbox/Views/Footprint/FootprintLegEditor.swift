import SwiftUI
import FootprintCore

/// 選取一段後的編輯面板：交通方式（這一段或連續幾段）、修正方式（沿路網／手繪／保留原軌跡）、
/// 控制點、Apple 地圖參考路線（只暫時顯示）。
struct FootprintLegEditor: View {
    @Bindable var model: FootprintModel
    let segmentIndex: Int
    let leg: Int
    let onDeselect: () -> Void
    @State private var askReference = false

    /// 可以手動指定的交通方式（停留、未知不給選）。
    private static let modes: [TravelMode] = [.walking, .running, .cycling, .motorcycling, .car, .bus,
                                              .train, .highSpeedRail, .subway, .monorail, .tram,
                                              .ferry, .flying, .cableCar]

    var body: some View {
        if let segment = model.result?.segments[safe: segmentIndex], segment.legs.indices.contains(leg) {
            content(segment, segment.legs[leg])
        }
    }

    private func content(_ segment: SegmentResult, _ current: LegResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Self.summary(segment, leg))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Color.tbInk)
            Text(provenance(current))
                .font(.footnote)
                .foregroundStyle(Color.tbInkSecondary)
            if let note = current.status.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Color.tbWarning)
            }
            HStack(spacing: 8) {
                modeMenu(current)
                fixMenu(current)
                if model.canRequestReference(segment: segmentIndex, leg: leg) {
                    Button {
                        if model.reference?.leg == leg && model.reference?.segment == segmentIndex {
                            model.clearReference()
                        } else {
                            askReference = true
                        }
                    } label: {
                        Label("Apple 地圖", systemImage: model.reference == nil ? "map" : "map.fill")
                    }
                    .disabled(model.referenceLoading)
                }
                Spacer(minLength: 0)
            }
            .buttonStyle(.glass)
            .font(.subheadline.weight(.medium))
            referenceStatus
            Button("取消選取", action: onDeselect)
                .font(.subheadline)
        }
        .confirmationDialog("向 Apple 地圖要這段的參考路線？", isPresented: $askReference, titleVisibility: .visible) {
            Button("顯示參考路線") { model.requestReference(segment: segmentIndex, leg: leg) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("會把這段兩端的位置和交通方式送給 Apple，不送時間和其他足跡。參考線只在畫面上暫時顯示，不會存進修復結果，也不會匯出。")
        }
    }

    // MARK: 交通方式

    private func modeMenu(_ current: LegResult) -> some View {
        let run = model.sameModeRun(segment: segmentIndex, containing: leg)
        return Menu {
            Section("只改這一段") {
                ForEach(Self.modes, id: \.self) { mode in
                    modeButton(mode, legs: leg...leg, current: current.mode)
                }
            }
            if run.count > 1 {
                Menu("連續 \(run.count.formatted()) 段\(current.mode?.label ?? "未知")一起改") {
                    ForEach(Self.modes, id: \.self) { mode in
                        modeButton(mode, legs: run, current: current.mode)
                    }
                }
            }
        } label: {
            Label(current.mode?.label ?? "交通方式", systemImage: Self.symbol(for: current.mode))
        }
        .accessibilityLabel("交通方式，目前\(current.mode?.label ?? "未知")")
    }

    private func modeButton(_ mode: TravelMode, legs: ClosedRange<Int>, current: TravelMode?) -> some View {
        Button {
            model.setMode(segment: segmentIndex, legs: legs, mode: mode)
        } label: {
            if mode == current {
                Label(mode.label, systemImage: "checkmark")
            } else {
                Text(mode.label)
            }
        }
    }

    // MARK: 修正方式

    private func fixMenu(_ current: LegResult) -> some View {
        Menu {
            if current.mode?.profile != nil {
                if current.source == .manual {
                    Button("沿路網找路", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                        model.followNetwork(segment: segmentIndex, leg: leg)
                    }
                } else {
                    Button("手繪（直線連接控制點）", systemImage: "scribble") {
                        model.drawManually(segment: segmentIndex, leg: leg)
                    }
                }
            } else if current.source != .manual {
                Button("手繪（直線連接控制點）", systemImage: "scribble") {
                    model.drawManually(segment: segmentIndex, leg: leg)
                }
            }
            Button("保留原軌跡", systemImage: "line.diagonal") {
                model.keepStraight(segment: segmentIndex, leg: leg)
            }
            Button("重設這段", systemImage: "arrow.counterclockwise") {
                model.resetLeg(segment: segmentIndex, leg: leg)
            }
            if !current.vias.isEmpty {
                Section("控制點") {
                    ForEach(current.vias.indices, id: \.self) { v in
                        Button("移除第 \((v + 1).formatted()) 個控制點", systemImage: "minus.circle", role: .destructive) {
                            model.removeVia(segment: segmentIndex, leg: leg, via: v)
                        }
                    }
                }
            }
        } label: {
            Label("修正", systemImage: "slider.horizontal.3")
        }
    }

    // MARK: Apple 地圖參考

    @ViewBuilder
    private var referenceStatus: some View {
        if model.referenceLoading {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在向 Apple 地圖查詢…")
            }
            .font(.footnote)
            .foregroundStyle(Color.tbInkSecondary)
        } else if let error = model.referenceError {
            Text(error)
                .font(.footnote)
                .foregroundStyle(Color.tbWarning)
        } else if let r = model.reference, r.segment == segmentIndex, r.leg == leg {
            let distance = Measurement(value: r.distance, unit: UnitLength.meters)
                .formatted(.measurement(width: .abbreviated, usage: .road))
            let time = Duration.seconds(r.expectedTravelTime)
                .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
            Text("虛線是 Apple 地圖的\(r.transportLabel)參考路線（\(distance)、約 \(time)），只暫時顯示，不會存進結果或匯出。照著它拖曳控制點修正。")
                .font(.footnote)
                .foregroundStyle(Color.tbInkSecondary)
        }
    }

    // MARK: 文字

    private func provenance(_ leg: LegResult) -> String {
        let mode = (leg.mode?.label ?? "未知") + "（依" + leg.modeOrigin.label + "）"
        return "交通方式：" + mode + " · 路線：" + Self.sourceLabel(leg)
    }

    static func sourceLabel(_ leg: LegResult) -> String {
        switch leg.source {
        case .osmRoad: return "OpenStreetMap 道路（推估）"
        case .osmRail: return "OpenStreetMap 軌道（推估）"
        case .manual: return "手繪（推估）"
        case nil: return "原軌跡（沒有補點）"
        }
    }

    static func summary(_ s: SegmentResult, _ k: Int) -> String {
        let a = s.anchors[k].point.time, b = s.anchors[k + 1].point.time
        let leg = s.legs[k]
        let distance = Measurement(value: leg.length, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
        return a.formatted(date: .omitted, time: .standard) + " → " + b.formatted(date: .omitted, time: .standard)
            + " · " + distance + (leg.mode.map { " · " + $0.label } ?? "")
    }

    static func symbol(for mode: TravelMode?) -> String {
        switch mode {
        case .walking: return "figure.walk"
        case .running: return "figure.run"
        case .cycling: return "bicycle"
        case .motorcycling: return "motorcycle"
        case .car: return "car"
        case .bus: return "bus"
        case .train, .highSpeedRail: return "train.side.front.car"
        case .subway: return "tram.fill.tunnel"
        case .monorail: return "lightrail"
        case .tram: return "tram"
        case .ferry: return "ferry"
        case .flying: return "airplane"
        case .cableCar: return "cablecar"
        case .stationary: return "mappin"
        case .unknown, nil: return "questionmark.circle"
        }
    }
}

fileprivate extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
