import ActivityKit
import AtmosCore
import Foundation

/// 下雨的即時動態（動態島＋鎖定畫面）。
///
/// Atmos 裝在 LiveContainer 裡（使用者 2026-12-10 決定），系統用 LiveContainer 的 widget 畫即時動態，
/// 所以只能用通用格式 LCLiveActivityAttributes。沒有推播伺服器（路線 B）：
/// 只在 App 打開、更新資料時開始／更新／結束；倒數到預估時間，過了 staleDate 系統會標成過時。
@MainActor
final class RainActivity {
    static let shared = RainActivity()

    private var activity: Activity<LCLiveActivityAttributes>?
    private var lastState: LCLiveActivityAttributes.ContentState?

    static var isSupported: Bool { LCLiveActivityAttributes.isInsideLiveContainer }

    var isRunning: Bool { activity != nil }

    private init() {
        // App 重開時接回還在的那一個
        activity = Activity<LCLiveActivityAttributes>.activities.first { $0.attributes.bundleName == Bundle.main.bundleURL.lastPathComponent }
    }

    /// 依照降雨預報開、更新或結束。`enabled` 是設定裡的開關。
    func sync(_ forecast: RainForecast?, placeName: String, enabled: Bool, now: Date = Date()) {
        guard Self.isSupported else { return }
        guard enabled, let forecast, forecast.state.wantsLiveActivity else {
            end(final: enabled ? forecast.map { state(for: $0, placeName: placeName, now: now) } : nil)
            return
        }
        let st = state(for: forecast, placeName: placeName, now: now)
        // 過時：最後一段雨的時間＋10 分鐘，或資料時間＋40 分鐘，取早的
        let stale = min(forecast.validUntil.addingTimeInterval(10 * 60), forecast.issuedAt.addingTimeInterval(40 * 60))
        let content = ActivityContent(state: st, staleDate: max(stale, now.addingTimeInterval(5 * 60)))

        if forecast.state == .ended {
            // 雨停了：留在鎖定畫面 15 分鐘
            if let activity {
                Task { await activity.end(content, dismissalPolicy: .after(now.addingTimeInterval(15 * 60))) }
                self.activity = nil
            }
            return
        }
        if let activity {
            guard st != lastState else { return }
            lastState = st
            // 從「快下雨」變成「下雨了」才亮起提醒，其他更新安靜地換
            let alert = activity.content.state.title != st.title && forecast.state == .raining
            Task {
                if alert {
                    await activity.update(content, alertConfiguration: AlertConfiguration(title: "開始下雨", body: "\(st.title)", sound: .default))
                } else {
                    await activity.update(content)
                }
            }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            activity = try Activity.request(
                attributes: LCLiveActivityAttributes.forCurrentApp(openURL: URL(string: "atmos://today"),
                                                                    systemImage: "cloud.rain.fill", tintHex: Self.rainBlue),
                content: content, pushType: nil)
            lastState = st
        } catch {
            activity = nil
        }
    }

    func end(final: LCLiveActivityAttributes.ContentState? = nil) {
        let current = activity
        activity = nil
        lastState = nil
        for a in Activity<LCLiveActivityAttributes>.activities where a.attributes.bundleName == Bundle.main.bundleURL.lastPathComponent {
            let content = final.map { ActivityContent(state: $0, staleDate: nil) }
            let keep = content != nil && a.id == current?.id
            Task { await a.end(content, dismissalPolicy: keep ? .after(Date().addingTimeInterval(15 * 60)) : .immediate) }
        }
    }

    // MARK: -

    static let rainBlue = "#2F7DF6"

    private func state(for f: RainForecast, placeName: String, now: Date) -> LCLiveActivityAttributes.ContentState {
        let s = RainSummary.make(f, now: now)
        let issued = f.issuedAt.formatted(date: .omitted, time: .shortened)
        // 接下來每 10 分鐘的雨強畫成長條（LiveContainer 的 bars）。用對數刻度，小雨也看得到；20 mm/h 以上滿格。
        // 只有 1 小時累積量時沒有逐 10 分鐘的資料，不畫。
        let tenMinute = f.resolutionMinutes == 10 && !f.segments.isEmpty
        let bars: [Double]? = tenMinute ? f.segments.prefix(6).map { seg in
            guard let rate = seg.rate, RainIntensity(rate: rate) > .none else { return 0 }
            return min(1, log1p(rate) / log1p(20))
        } : nil
        // 第一格被裁到「現在」：時間軸用它原本的 10 分鐘起點
        let barsStart: Date? = tenMinute ? f.segments[0].end.addingTimeInterval(-600) : nil
        let finished = f.state == .ended
        return LCLiveActivityAttributes.ContentState(
            title: s.headline,
            subtitle: "\(placeName) · \(s.detail)",
            systemImage: finished ? "cloud.sun.fill" : (f.state == .approaching ? "cloud.drizzle.fill" : "cloud.rain.fill"),
            timerEnd: finished ? nil : s.countdownTo.flatMap { $0 > now ? $0 : nil },
            compactText: s.compact,
            tintHex: finished ? "#8E8E93" : Self.rainBlue,
            isFinished: finished ? true : nil,
            detail: "資料 \(issued)",
            bars: finished ? nil : bars,
            barsStart: finished ? nil : barsStart,
            barStep: finished || !tenMinute ? nil : 600
        )
    }
}
