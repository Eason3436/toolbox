import AtmosCore
import SwiftUI

/// 詳細頁可以切換的項目（同一個詳細頁，上方選單切換）。
enum Metric: String, CaseIterable, Identifiable {
    case conditions, precipitation, wind, uv, humidity, feelsLike, pressure, visibility, airQuality, sun

    var id: String { rawValue }

    var title: String {
        switch self {
        case .conditions: "天氣狀況"
        case .precipitation: "降雨"
        case .wind: "風"
        case .uv: "紫外線"
        case .humidity: "濕度"
        case .feelsLike: "體感溫度"
        case .pressure: "氣壓"
        case .visibility: "能見度"
        case .airQuality: "空氣品質"
        case .sun: "日出日落"
        }
    }

    var systemImage: String {
        switch self {
        case .conditions: "thermometer.medium"
        case .precipitation: "drop.fill"
        case .wind: "wind"
        case .uv: "sun.max.fill"
        case .humidity: "humidity.fill"
        case .feelsLike: "thermometer.variable.and.figure"
        case .pressure: "gauge.with.dots.needle.33percent"
        case .visibility: "eye.fill"
        case .airQuality: "aqi.medium"
        case .sun: "sunrise.fill"
        }
    }

    /// 有逐時資料、可以畫一天曲線的項目。
    var hasHourly: Bool { self != .airQuality && self != .sun }

    var unit: String {
        switch self {
        case .conditions, .feelsLike: "°C"
        case .precipitation: "mm"
        case .wind: "km/h"
        case .uv: ""
        case .humidity: "%"
        case .pressure: "hPa"
        case .visibility: "km"
        case .airQuality, .sun: ""
        }
    }

    /// 主要曲線。
    func value(_ p: HourPoint) -> Double? {
        switch self {
        case .conditions: p.temperature
        case .precipitation: p.precipitation
        case .wind: p.windSpeed
        case .uv: p.uvIndex
        case .humidity: p.humidity
        case .feelsLike: p.apparentTemperature
        case .pressure: p.pressureMSL
        case .visibility: p.visibility.map { $0 / 1000 }
        case .airQuality, .sun: nil
        }
    }

    /// 第二條（虛線）：體感／陣風／露點／實際氣溫。
    func secondary(_ p: HourPoint) -> Double? {
        switch self {
        case .conditions: p.apparentTemperature
        case .wind: p.windGust
        case .feelsLike: p.temperature
        default: nil
        }
    }

    var secondaryName: String? {
        switch self {
        case .conditions: "體感"
        case .wind: "陣風"
        case .feelsLike: "實際氣溫"
        default: nil
        }
    }

    var primaryName: String {
        switch self {
        case .conditions: "氣溫"
        case .precipitation: "雨量"
        case .wind: "風速"
        case .uv: "紫外線指數"
        case .humidity: "相對濕度"
        case .feelsLike: "體感溫度"
        case .pressure: "海平面氣壓"
        case .visibility: "能見度"
        case .airQuality, .sun: title
        }
    }

    func format(_ v: Double) -> String {
        switch self {
        case .conditions, .feelsLike: Fmt.temp(v)
        case .precipitation: Fmt.mm(v)
        case .wind: Fmt.wind(v)
        case .uv: Fmt.number(v, digits: 0)
        case .humidity: Fmt.percent(v)
        case .pressure: "\(Fmt.number(v, digits: 0)) hPa"
        case .visibility: "\(Fmt.number(v)) km"
        case .airQuality, .sun: Fmt.number(v)
        }
    }

    /// 這是什麼、怎麼看（短）。
    var explanation: String {
        switch self {
        case .conditions:
            "實線是氣溫，虛線是體感溫度。現在的氣溫優先用最近的中央氣象署測站，預報曲線依「設定 › 資料來源」選的模型。"
        case .precipitation:
            "長條是每小時雨量（mm），線是降雨機率。中央氣象署的鄉鎮預報降雨機率是每 3 小時一個時段，不是逐小時，所以會看到一段一段的值。"
        case .wind:
            "風速是 10 分鐘平均，陣風是短時間內的最大風速。風向是風「吹來」的方向。"
        case .uv:
            "紫外線指數 0–2 低量、3–5 中量、6–7 高量、8–10 過量、11 以上危險。指數 3 以上建議防曬。"
        case .humidity:
            "相對濕度是空氣中的水氣量跟這個溫度最多能容納的量之比。露點是空氣冷卻到會凝結的溫度，露點越高越悶。"
        case .feelsLike:
            "體感溫度考慮了濕度與風：濕度高時感覺比實際熱，風大時感覺比實際冷。中央氣象署有提供時用官方的體感溫度。"
        case .pressure:
            "曲線是海平面氣壓（模型）。測站量到的是測站高度的氣壓，和海平面氣壓不同，不能直接比較。氣壓快速下降常常代表天氣要變差。"
        case .visibility:
            "能見度是能清楚看到遠方物體的距離。霧、霾、大雨都會讓能見度變差；1 公里以下開車要特別小心。"
        case .airQuality:
            "空氣品質指標（AQI）由環境部依臭氧、細懸浮微粒、懸浮微粒、一氧化碳、二氧化硫、二氧化氮的濃度計算，顏色是環境部的官方分級。"
        case .sun:
            "日出、日落是太陽上緣碰到地平線的時間；民用曙暮光是太陽在地平線下 6° 以內，天色還夠亮。時間由 App 依座標計算。"
        }
    }
}

/// 打開詳細頁要看哪一項、哪一天。
struct DetailRoute: Identifiable, Equatable {
    var metric: Metric
    var day: Date?
    var id: String { metric.rawValue + (day.map { "\($0.timeIntervalSince1970)" } ?? "") }
}
