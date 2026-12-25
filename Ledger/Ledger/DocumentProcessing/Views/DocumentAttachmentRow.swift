import SwiftUI

/// 記一筆表單裡的附件：這次辨識用的文件縮圖。只在這張表單裡看得到，不會存檔
struct DocumentAttachmentRow: View {
    static let cornerRadius = 7.0
    static let height = 52.0

    let image: UIImage
    let title: String
    var flight: DocumentFlight?
    var isThumbnailHidden = false
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
                .opacity(isThumbnailHidden ? 0 : 1)
                .frame(width: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text("只用來辨識，不會存起來").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("移除辨識結果", systemImage: "xmark", action: onRemove)
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .buttonStyle(.plain)
        }
        .padding(.leading, 12)
        .padding(.vertical, 8)
        .background(Palette.card, in: .rect(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private var thumbnail: some View {
        let size = ScanLayout.fit(image.size, in: CGSize(width: 52, height: Self.height))
        let view = DocumentThumbnailView(image: image, cornerRadius: Self.cornerRadius, showsShadow: false)
            .frame(width: size.width, height: size.height)
        if let flight {
            view.matchedGeometryEffect(id: DocumentFlight.Anchor.attachment, in: flight.namespace)
        } else {
            view
        }
    }
}
