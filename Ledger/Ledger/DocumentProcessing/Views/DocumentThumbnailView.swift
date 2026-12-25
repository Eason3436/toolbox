import SwiftUI

/// 靜止的文件縮圖：圓角、細邊框、淡陰影跟掃描動畫裡的一樣，換過去看不出來
struct DocumentThumbnailView: View {
    let image: UIImage
    var cornerRadius: Double
    var showsShadow = true

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .clipShape(.rect(cornerRadius: cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.primary.opacity(0.10), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(showsShadow ? (colorScheme == .dark ? 0.45 : 0.14) : 0), radius: 9, y: 6)
            .accessibilityHidden(true)
    }
}
