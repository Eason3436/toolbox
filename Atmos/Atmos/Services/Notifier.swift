import AtmosCore
import Foundation
import UserNotifications

/// 本機通知（路線 B：沒有推播伺服器）。
///
/// 能做到的：App 打開、資料更新時，如果預估一段時間後會下雨，排一則「快下雨了」在開始前 5 分鐘響；
/// 每次更新都重排（預報變了就換掉或取消）。通知內容寫資料時間，不假裝是即時的。
/// 做不到的：App 沒開時不會更新，所以不會有「新的警特報」「雨勢變大」這種要伺服器判斷的通知
/// （見 docs/NOWCAST_ENGINE.md）。裝在 LiveContainer 裡時，要在 LiveContainer 對 Atmos 打開「修復本地通知」。
@MainActor
final class Notifier {
    static let shared = Notifier()

    private let center = UNUserNotificationCenter.current()
    private let rainID = "atmos.rain.onset"

    var rainEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "notify.rain") }
        set { UserDefaults.standard.set(newValue, forKey: "notify.rain") }
    }

    /// 設定裡打開時才問權限。
    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func sync(_ r: WeatherReport, now: Date = Date()) {
        center.removePendingNotificationRequests(withIdentifiers: [rainID])
        guard rainEnabled, !r.isDemo, let f = r.rain?.forecast, f.state == .approaching,
              let onset = f.onsetWindow, f.confidence >= .medium else { return }
        let fire = onset.earliest.addingTimeInterval(-5 * 60)
        guard fire.timeIntervalSince(now) >= 5 * 60 else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(r.place.title)快下雨了"
        content.body = "預估 \(Fmt.time(onset.earliest))–\(Fmt.time(onset.latest)) 開始下雨（雷達 \(Fmt.time(f.issuedAt)) 的估計）"
        content.sound = .default
        content.threadIdentifier = "rain"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fire.timeIntervalSince(now), repeats: false)
        center.add(UNNotificationRequest(identifier: rainID, content: content, trigger: trigger))
    }
}
