import SwiftUI
import UIKit

/// 圖片區塊：先讀本機快取，沒有才下載
struct ImageBlockView: View {
    let blockID: String
    let source: FileSource
    let caption: RichText

    @State private var image: UIImage?
    @State private var failure: ImageCache.Failure?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: Metrics.smallCorner))
                        .accessibilityLabel(caption.isEmpty ? "圖片" : caption.plain)
                } else if let failure {
                    Label(failure == .expired ? "圖片連結已過期，下拉重新整理頁面" : "圖片無法載入",
                          systemImage: "photo")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                        .background(.fill.quinary, in: .rect(cornerRadius: Metrics.smallCorner))
                } else {
                    RoundedRectangle(cornerRadius: Metrics.smallCorner)
                        .fill(.fill.quinary)
                        .frame(height: 180)
                }
            }
            if !caption.isEmpty { Caption(text: caption) }
        }
        .task(id: source.url) {
            do {
                // 網址換了（重新整理後）就用新的鍵，舊快取不會蓋住新圖
                let key = blockID + "-" + PlainText.hash(source.url?.path() ?? "")
                let loaded = try await ImageCache.shared.image(key: key, url: source.url, expired: source.isExpired)
                withAnimation(.easeOut(duration: 0.2)) { image = loaded }
                failure = nil
            } catch let error as ImageCache.Failure {
                failure = error
            } catch {
                failure = .failed
            }
        }
    }
}
