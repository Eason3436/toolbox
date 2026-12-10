import Foundation

// 公開的建構子：App 的示範資料、SwiftUI Preview 要自己組這些值。

extension StationObservation {
    public init(id: String, name: String, coordinate: Coordinate, observedAt: Date, temperature: Double?) {
        self.init(id: id, name: name, coordinate: coordinate, altitude: nil, county: "", town: "", townCode: "",
                  observedAt: observedAt, weather: nil, temperature: temperature, humidity: nil, windSpeed: nil,
                  windDirection: nil, gust: nil, pressure: nil, precipitationToday: nil, uvIndex: nil, dailyHigh: nil, dailyLow: nil)
    }
}
