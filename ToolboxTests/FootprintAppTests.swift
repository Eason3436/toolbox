import XCTest
import MapKit
import FootprintCore
@testable import Toolbox

/// 足跡修復的 App 端規則：Apple 地圖只給開車、步行、自行車參考；錯誤訊息；設定裡的交通方式。
@MainActor
final class FootprintAppTests: XCTestCase {
    func testAppleMapsOnlyForRoadModes() {
        XCTAssertEqual(AppleMapsReference.transportType(for: .car), .automobile)
        XCTAssertEqual(AppleMapsReference.transportType(for: .bus), .automobile)
        XCTAssertEqual(AppleMapsReference.transportType(for: .walking), .walking)
        XCTAssertEqual(AppleMapsReference.transportType(for: .running), .walking)
        XCTAssertEqual(AppleMapsReference.transportType(for: .cycling), .cycling)
        // MapKit 沒有軌道、航空、船舶的路線幾何：一律不提供。
        for mode: TravelMode in [.train, .highSpeedRail, .subway, .monorail, .tram, .ferry, .flying, .cableCar, .stationary, .unknown] {
            XCTAssertNil(AppleMapsReference.transportType(for: mode), mode.rawValue)
        }
        XCTAssertNil(AppleMapsReference.transportType(for: nil))
    }

    func testAppleMapsErrorMessages() {
        let throttled = MKError(.loadingThrottled)
        XCTAssertTrue(AppleMapsReference.message(for: throttled).contains("限制查詢次數"))
        let offline = URLError(.notConnectedToInternet)
        let text = AppleMapsReference.message(for: offline)
        XCTAssertTrue(text.contains("沒有網路"))
        XCTAssertTrue(text.contains("本機的路網修復不受影響"))
        XCTAssertTrue(AppleMapsReference.message(for: MKError(.directionsNotFound)).contains("沒有這段的路線"))
    }

    func testFallbackChoices() {
        XCTAssertEqual(FootprintModel.FallbackChoice.cycling.fallback, .fixed(.cycling))
        XCTAssertEqual(FootprintModel.FallbackChoice.train.fallback, .fixed(.train))
        XCTAssertEqual(FootprintModel.FallbackChoice.automatic.fallback, .automatic)
    }

    func testSymbolsAndSourceLabels() {
        for mode in TravelMode.allCases {
            XCTAssertNotNil(UIImage(systemName: FootprintLegEditor.symbol(for: mode)), mode.rawValue)
        }
        var leg = LegResult(mode: .walking, status: .repaired, geometry: [], cumulativeSeconds: [], source: .manual)
        XCTAssertTrue(FootprintLegEditor.sourceLabel(leg).contains("手繪"))
        leg.source = nil
        XCTAssertTrue(FootprintLegEditor.sourceLabel(leg).contains("原軌跡"))
    }
}
