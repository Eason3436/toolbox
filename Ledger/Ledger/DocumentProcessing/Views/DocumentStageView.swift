import SwiftUI

/// 解析面板中央的文件：先出現縮圖，掃描圖在背景畫好就接著播。
/// 開啟「減少動態效果」時只放靜止的縮圖，由下方的狀態文字說明進度。
struct DocumentStageView: View {
    let image: UIImage?
    let bounds: CGSize
    let motion: ScanMotion
    let clock: ScanClock
    @Binding var assets: DocumentScanAssets?
    /// 每開始一次就加一；重試時掃描圖已經在了，直接重新計時
    var run = 0
    /// 掃描圖畫好，可以開始計時
    var onReady: () -> Void = {}
    /// 收尾動畫播完（減少動態效果時是一收到結果就算播完）
    var onSettled: () -> Void = {}

    @Environment(\.self) private var environment
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Theme.key) private var themeRaw = "rose"
    @State private var hasArrived = false

    private struct AssetKey: Equatable {
        var image: ObjectIdentifier?
        var size: CGSize
        var appearance: DocumentScanAssets.Appearance
        var reduceMotion: Bool
    }

    private var documentSize: CGSize { ScanLayout.fit(image?.size ?? CGSize(width: 3, height: 4), in: bounds) }

    private var appearance: DocumentScanAssets.Appearance {
        let accent = Theme.color(for: themeRaw).resolve(in: environment)
        return .init(accent: .init(red: Double(accent.red), green: Double(accent.green), blue: Double(accent.blue)),
                     isDark: colorScheme == .dark, scale: displayScale)
    }

    var body: some View {
        ZStack {
            if let image {
                if let assets, assets.layout.documentSize == documentSize, !reduceMotion {
                    DocumentScanEffect(assets: assets, motion: motion, clock: clock, onSettled: onSettled)
                        .transition(.identity)
                } else {
                    DocumentThumbnailView(image: image, cornerRadius: ScanLayout(documentSize: documentSize).cornerRadius)
                        .transition(.identity)
                }
            }
        }
        .frame(width: documentSize.width, height: documentSize.height)
        // 選好的文件從近處縮小、移到面板中央
        .scaleEffect(hasArrived || reduceMotion ? 1 : 1.22)
        .offset(y: hasArrived || reduceMotion ? 0 : 56)
        .opacity(hasArrived ? 1 : 0)
        .onChange(of: image == nil, initial: true) { _, isMissing in
            guard !isMissing, !hasArrived else { return }
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.86)) { hasArrived = true }
        }
        .onChange(of: run) {
            if assets != nil { onReady() }
        }
        .onChange(of: motion.isFinishing, initial: true) { _, isFinishing in
            if isFinishing, reduceMotion { onSettled() }
        }
        .task(id: AssetKey(image: image.map { ObjectIdentifier($0) }, size: documentSize, appearance: appearance, reduceMotion: reduceMotion)) {
            await renderAssets()
        }
    }

    private func renderAssets() async {
        guard let image, !reduceMotion else { return }
        let made = await DocumentScanAssets.make(image: image, documentSize: documentSize, appearance: appearance)
        guard !Task.isCancelled else { return }
        guard let made else {
            // 圖畫不出來就不播掃描，流程照走
            onSettled()
            return
        }
        assets = made
        onReady()
    }
}
