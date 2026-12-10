import AtmosCore
import MapKit
import SwiftUI
import UIKit

/// 首頁的雷達摘要：用算一小時降雨時抓的那一塊回波（附近約 ±0.5°），疊在地圖快照上。
/// 不另外下載；點了打開全螢幕雷達地圖。
struct RadarSummaryCard: View {
    var report: WeatherReport
    var onOpen: () -> Void

    @State private var snapshot: UIImage?
    @State private var snapshotKey: String?

    private var overlay: (CGImage, GeoBounds)? {
        guard let s = report.rain?.radar else { return nil }
        let g = SparseGrid(product: s.product, dateTime: s.dateTime, window: s.window, stride: 1,
                           width: s.window.width, height: s.window.height, values: s.values)
        return RadarImage.reflectivity(g)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "雷達", systemImage: "dot.radiowaves.left.and.right",
                       trailing: report.rain?.radar.map { Fmt.time($0.dateTime) })
            GeometryReader { geo in
                let o = overlay
                // 地圖快照和回波圖用同一個（麥卡托）長寬比，疊起來才對得上；再裁成卡片的高度
                let aspect = o.map { Self.aspect($0.1) } ?? 1
                ZStack {
                    if let snapshot {
                        Image(uiImage: snapshot).resizable()
                    } else {
                        Rectangle().fill(Color.black.opacity(0.25))
                    }
                    if let o {
                        Image(decorative: o.0, scale: 1).resizable().interpolation(.none).opacity(0.85)
                    }
                    // 這裡（切片的中心就是這個地點的格點）
                    if o != nil {
                        Circle().fill(.white).frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1))
                            .shadow(radius: 2)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.width * aspect)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .overlay {
                    if o == nil {
                        Text(report.rain == nil ? "沒有雷達資料" : "雷達資料無法使用")
                            .font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
                    }
                }
            }
            .frame(height: 170)
            .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .accessibilityHidden(true)

            Text(motionText).font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
        }
        .atmosCard()
        .cardButton(action: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("雷達。\(motionText)")
        .accessibilityHint("打開雷達地圖")
        .task(id: report.rain?.radar?.window) { await makeSnapshot() }
    }

    private var motionText: String {
        guard let rain = report.rain else { return "點一下看雷達地圖" }
        guard let v = rain.motion, v.support >= 80 else {
            let maxZ = rain.radar?.values.compactMap { $0 }.max() ?? 0
            return maxZ < ReflectivityRain.minimumDBZ ? "附近沒有降雨回波" : "雨區移動不明顯，無法估計方向"
        }
        let speed = v.speedKmPer10Min(spec: .radar, latitude: report.coordinate.latitude)
        if speed < 0.5 { return "雨區幾乎不動" }
        // dx 往東、dy 往北為正
        let bearing = atan2(v.dx, v.dy) * 180 / .pi
        let toward = (Fmt.compass((bearing + 360).truncatingRemainder(dividingBy: 360)) ?? "").replacingOccurrences(of: "風", with: "")
        return "雨區往\(toward)移動，每 10 分鐘約 \(Fmt.number(speed)) 公里（App 估計）"
    }

    /// 高／寬（麥卡托投影下）。
    static func aspect(_ b: GeoBounds) -> Double {
        func y(_ lat: Double) -> Double { log(tan(.pi / 4 + lat * .pi / 360)) }
        let w = (b.east - b.west) * .pi / 180
        return w > 0 ? (y(b.north) - y(b.south)) / w : 1
    }

    private func makeSnapshot() async {
        guard let b = overlay?.1 else { return }
        let key = "\(b.south)-\(b.west)"
        guard key != snapshotKey else { return }
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (b.south + b.north) / 2, longitude: (b.west + b.east) / 2),
            span: MKCoordinateSpan(latitudeDelta: b.north - b.south, longitudeDelta: b.east - b.west))
        options.size = CGSize(width: 360, height: 360 * Self.aspect(b))
        options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        options.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
        if let s = try? await MKMapSnapshotter(options: options).start() {
            snapshot = s.image
            snapshotKey = key
        }
    }
}
