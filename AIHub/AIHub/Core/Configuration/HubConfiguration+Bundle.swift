import Foundation
import HubKit

extension HubConfiguration {
    /// 從 Info.plist 讀（值由 Config/App.xcconfig 與 CI 產生的 Secrets.xcconfig 填入）。
    static func fromMainBundle() -> HubConfiguration {
        let info = Bundle.main.infoDictionary ?? [:]
        return HubConfiguration(
            host: info["AIHubSupabaseHost"] as? String,
            publishableKey: info["AIHubPublishableKey"] as? String,
            nativeFunctionName: info["AIHubNativeFunction"] as? String
        )
    }
}

enum AppInfo {
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(short)（\(build)）"
    }
}
