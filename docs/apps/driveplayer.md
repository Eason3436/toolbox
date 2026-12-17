# DrivePlayer 雲端播放器（`DrivePlayer/`）

> 改這個 App 前先讀這份；共用規則（工作流程、品質檢查、限制）在根目錄 `AGENTS.md`。
> 內容是 2026-12-17 從 `CLAUDE.md` 原文搬來的，之後這個 App 的現況只更新這裡。

- 原始碼：`DrivePlayer/`
- Workflow：`.github/workflows/driveplayer.yml`
- 更新日誌：`DrivePlayer/App/UI/Settings/ChangelogView.swift`（每次更新加一筆，同步改 `project.yml` 的 `MARKETING_VERSION`）

## 現況與決定

依使用者的「DrivePlayer 開發規劃書（第一階段：MP4／MOV）」做的 Google Drive 影音播放器（類似 Infuse）。M0–M6 都寫完（2026-11-21），實機驗收待使用者確認。
- 播放：AVPlayer → `LocalStreamProxy`（NWListener 只聽 127.0.0.1，每個請求帶最新 token 轉送 Range 到 Drive；token 一小時過期，不能直接塞進 AVURLAsset）。`PlaybackEngine` protocol 是給第二階段 MPVKit（MKV）預留的
- `Packages/Core`：純 Swift（不准 import UIKit／AVFoundation／SwiftUI／SwiftData），沙盒可以裝 Linux 版 Swift 跑 `swift test`（`curl` swift.org 的 ubuntu24.04 tarball 解到 /opt/swift）；CI 另外在 ubuntu-latest 跑
- Google 登入（GoogleSignIn-iOS，SPM，規劃書唯一允許的第三方套件）：iOS 用戶端 ID 寫在 `Config/App.xcconfig`（使用者的 Muse 2026-11-21 在 Google Cloud 建的；iOS 用戶端沒有 secret、本來就在 IPA 裡，所以放 repo）。有設 Actions Secret `GOOGLE_CLIENT_ID` 時 CI 寫成 `Config/Secrets.xcconfig`（gitignore）蓋過去
- **TMDB API Key 不編進 IPA**（使用者 2026-11-21 要求不要公開；Release 是公開的）：在 App「設定 → TMDB」輸入，`/configuration` 檢查後存鑰匙圈（`Util/Keychain.swift`）。不要再把它加回 Secrets／Info.plist
- **Bundle ID 是 `com.yueze.driveplayer`**（規劃書指定，Google OAuth iOS 用戶端綁這個），不是 `com.eason3436.` 前綴；使用者照規劃書用 Sideloadly（不改 Bundle ID）安裝
- iOS 18 起、**Swift 6 語言模式**（strict concurrency complete）；SwiftData 存在 `Application Support/DrivePlayer.store`
- 0.3.0（使用者給了參考 App 的截圖）：詳細頁整張海報＋片名 logo＋海報主色底（`UI/Detail/DetailComponents.swift`）、規格 logo、播放／字幕設定（`Util/Prefs.swift`、`UI/Settings/PlaybackSettingsView.swift`、`SubtitleSettingsView.swift`）、外掛字幕自己畫（`Core/Subtitles.swift`、`Player/PlayerView.swift`）、全 App `softScrollEdges()`。TMDB 資料加欄位時把 `MetadataMatcher.metadataVersion` 加 1，讀規格加欄位時把 `SpecProbe.version` 加 1，舊資料會自己補
- 0.4.2：MP4 裡只有杜比 TrueHD 音軌時，代理把它換成邊播邊解的 PCM（`Packages/Core/Sources/Core/TrueHD/`，解碼器照 FFmpeg mlpdec 移植、LGPL；`App/Streaming/TrueHDTranscoder.swift`），播放器還是 AVPlayer。DTS 還是不行
- 0.5.0：播放前的載入畫面（片名 logo 當進度條，`Player/PlayerLoadingView.swift`）；音軌選單（`Core/AudioTracks.swift`，電影記 `MediaItem.audioTrackChoice`、劇集記 `Show.audioKey`），所有 TrueHD 音軌都轉；首頁輪播海報不動、logo 層滑動，首頁底色跟著輪播海報的主色（`CarouselTint`）
- 0.6.0：多音軌的 MP4 沒排成擇一播放（alternate_group 0、全部 enabled）時 AVPlayer 會全部一起播、聲音重疊：代理改 tkhd（`Core/AudioAlternates.swift`，TrueHD 轉換的新 moov 也套）；播放中點一下畫面，右上角音軌鍵換音軌（`PlayerView.swift` 的 `AudioMenuButton`；0.6.1 起跟著系統控制列顯示，`systemControlsVisible` 看畫面上有沒有系統的控制鍵），選的記到跟詳細頁同一份
- 0.4.0：首頁推薦輪播＋分類（類型／評分／年代／分級）、詳細頁用 TMDB 無字海報疊 logo、集數橫排、「不需要配對」（`MatchState.ignored`，放首頁「其他影片」）。更新日誌：`DrivePlayer/App/UI/Settings/ChangelogView.swift`（設定 → 關於 → 更新日誌），每次更新加一筆並同步改 `DrivePlayer/project.yml` 的 `MARKETING_VERSION`
- 細節、跟規劃書不同的地方、驗收步驟見 `DrivePlayer/README.md`
