import SwiftUI
import HubKit

/// 時間顯示。事件時間一律用 `AdaptiveTime`（剛剛／N 分鐘前／上午 h:mm／M 月 d 日…，裝置時區、12 小時制）；
/// 限時授權的完整到期時間依規格用台北時間。
enum HubTime {
    static let taipei = TimeZone(identifier: "Asia/Taipei") ?? .current

    static func taipeiDateTime(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.timeZone = taipei
        return date.formatted(style)
    }

    /// 完整時間（不用相對說法）：同一天只寫時間、同年寫月日、不同年加年份。
    static func dateTime(_ date: Date, now: Date = .now) -> String {
        AdaptiveTime.absolute(date, now: now)
    }

    /// 過去的事件時間：「剛剛」「5 分鐘前」「下午 6:22」「12 月 13 日 上午 9:30」。
    static func relative(_ date: Date, now: Date = .now) -> String {
        AdaptiveTime.string(date, now: now)
    }

    /// 未來的期限（「3 天後」）：到期時間用，不是事件時間。
    static func countdown(_ date: Date, now: Date = .now) -> String {
        if abs(now.timeIntervalSince(date)) < 60 { return "現在" }
        return date.formatted(.relative(presentation: .named))
    }
}

/// 全 App 共用的時鐘：每個整分更新一次，回到前景時立刻更新。
/// 畫面在 body 裡讀 `now`，Observation 就會在時間變了時重畫（只有用到的畫面）。
@MainActor
@Observable
final class HubClock {
    static let shared = HubClock()

    private(set) var now: Date = .now
    @ObservationIgnored private var ticker: Task<Void, Never>?

    func start() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                let next = AdaptiveTime.nextMinute(after: .now)
                let wait = max(1, next.timeIntervalSinceNow)
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.now = .now
            }
        }
    }

    /// 回到前景：立刻更新（背景時計時器會被暫停）。
    func refresh() {
        now = .now
    }
}

/// 事件時間文字：至少每分鐘更新、回到前景立刻更新。沒有時間時顯示 placeholder，不拿現在時間代替。
struct HubTimestampText: View {
    let date: Date?
    var prefix: String = ""
    var suffix: String = ""
    var placeholder: String = "沒有時間紀錄"

    init(_ date: Date?, prefix: String = "", suffix: String = "", placeholder: String = "沒有時間紀錄") {
        self.date = date
        self.prefix = prefix
        self.suffix = suffix
        self.placeholder = placeholder
    }

    var body: some View {
        let now = HubClock.shared.now
        if let date {
            Text(verbatim: prefix + AdaptiveTime.string(date, now: now) + suffix)
                .accessibilityLabel(Text(verbatim: prefix + AdaptiveTime.accessibilityString(date, now: now) + suffix))
        } else {
            Text(verbatim: placeholder)
        }
    }
}
