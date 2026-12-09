import SwiftUI
import UIKit

/// 編輯區塊文字的輸入框。用 UITextView 才接得到 Enter（切開區塊）和在開頭按刪除（合併、變回一般文字）。
struct BlockTextView: UIViewRepresentable {
    let row: EditorStore.Row
    let store: EditorStore
    /// 要把游標放到這一列時才有值
    let focusToken: UUID?
    var placeholder: String?

    func makeCoordinator() -> Coordinator { Coordinator(store: store, rowID: row.id) }

    func makeUIView(context: Context) -> EditorTextView {
        let view = EditorTextView()
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        view.autocorrectionType = .default
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        let coordinator = context.coordinator
        view.onBackspaceAtStart = { [weak coordinator, weak view] in
            guard let view else { return }
            coordinator?.backspaceAtStart(view)
        }
        return view
    }

    func updateUIView(_ view: EditorTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.store = store
        coordinator.rowID = row.id
        view.placeholder = placeholder
        let style = EditorStyle(type: row.type, checked: row.checked)
        // 打字中的列不要覆蓋（游標會跳）；程式改了文字（revision 變了）或還沒顯示過才換
        if coordinator.shownRevision != row.revision || coordinator.shownStyle != style || (!view.isFirstResponder && view.text != row.text.plain) {
            let selection = view.selectedRange
            view.attributedText = EditorStyle.attributed(row.text, style: style)
            view.typingAttributes = style.baseAttributes
            if view.isFirstResponder {
                view.selectedRange = NSRange(location: min(selection.location, view.text.utf16.count), length: 0)
            }
            coordinator.shownRevision = row.revision
            coordinator.shownStyle = style
            view.invalidateIntrinsicContentSize()
        }
        view.updatePlaceholder()
        if let focusToken, coordinator.handledFocus != focusToken, let request = store.focus, request.row == row.id {
            coordinator.handledFocus = focusToken
            let offset = request.offset
            DispatchQueue.main.async {
                view.becomeFirstResponder()
                let text = view.text ?? ""
                let utf16 = String(text.prefix(offset)).utf16.count
                view.selectedRange = NSRange(location: utf16, length: 0)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: EditorTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let minimum = (uiView.font ?? EditorStyle(type: row.type, checked: false).font).lineHeight
        return CGSize(width: width, height: max(ceil(size.height), ceil(minimum)))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var store: EditorStore
        var rowID: UUID
        var shownRevision = -1
        var shownStyle: EditorStyle?
        var handledFocus: UUID?

        init(store: EditorStore, rowID: UUID) {
            self.store = store
            self.rowID = rowID
        }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? EditorTextView)?.updatePlaceholder()
            textView.invalidateIntrinsicContentSize()
            let text = textView.text ?? ""
            let row = rowID
            MainActor.assumeIsolated { store.textChanged(row, to: text) }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text == "\n" else { return true }
            // Enter：先刪掉選取的字，再從游標處切開
            let current = textView.text ?? ""
            let remaining = (current as NSString).replacingCharacters(in: range, with: "")
            let offset = Self.characterOffset(in: remaining, utf16: range.location)
            let row = rowID
            MainActor.assumeIsolated { store.split(row, text: remaining, at: offset) }
            return false
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            let row = rowID
            MainActor.assumeIsolated { store.didFocus(row) }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            let row = rowID
            MainActor.assumeIsolated {
                if store.focusedRow == row { store.didFocus(nil) }
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let offset = Self.characterOffset(in: textView.text ?? "", utf16: textView.selectedRange.location)
            let row = rowID
            MainActor.assumeIsolated { store.cursorMoved(row, to: offset) }
        }

        func backspaceAtStart(_ textView: UITextView) {
            let text = textView.text ?? ""
            let row = rowID
            MainActor.assumeIsolated { store.backspaceAtStart(row, text: text) }
        }

        static func characterOffset(in text: String, utf16 offset: Int) -> Int {
            let clamped = min(max(offset, 0), text.utf16.count)
            let index = String.Index(utf16Offset: clamped, in: text)
            return text[..<index].count
        }
    }
}

/// 接得到「在開頭按刪除」的 UITextView，附 placeholder
final class EditorTextView: UITextView {
    var onBackspaceAtStart: (() -> Void)?
    var placeholder: String? {
        didSet { placeholderLabel.text = placeholder }
    }

    private lazy var placeholderLabel: UILabel = {
        let label = UILabel()
        label.textColor = .placeholderText
        label.numberOfLines = 1
        label.isUserInteractionEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor),
        ])
        return label
    }()

    override func deleteBackward() {
        if selectedRange.location == 0, selectedRange.length == 0 {
            onBackspaceAtStart?()
            return
        }
        super.deleteBackward()
    }

    func updatePlaceholder() {
        placeholderLabel.font = font
        placeholderLabel.isHidden = !(text ?? "").isEmpty || placeholder == nil || !isFirstResponder
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        updatePlaceholder()
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        updatePlaceholder()
        return result
    }
}

/// 編輯時的字型與樣式（跟閱讀畫面一致）
struct EditorStyle: Equatable {
    var type: String
    var checked: Bool

    var font: UIFont {
        switch type {
        case "heading_1": Self.font(.title2, weight: .bold)
        case "heading_2": Self.font(.title3, weight: .semibold)
        case "heading_3", "heading_4": Self.font(.headline, weight: .semibold)
        default: UIFont.preferredFont(forTextStyle: .body)
        }
    }

    var color: UIColor { checked ? .secondaryLabel : .label }

    var baseAttributes: [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: Self.paragraph,
        ]
        if checked { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }

    private static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        return style
    }()

    private static func font(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.preferredFont(forTextStyle: style)
        let font = UIFont.systemFont(ofSize: base.pointSize, weight: weight)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }

    /// 顯示用：粗體、斜體、程式碼、刪除線、底線、連結顏色。編輯時新打的字由 RichTextEditing 決定格式
    static func attributed(_ rich: RichText, style: EditorStyle) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for span in rich.spans {
            var attributes = style.baseAttributes
            var font = style.font
            var traits: UIFontDescriptor.SymbolicTraits = []
            if span.bold { traits.insert(.traitBold) }
            if span.italic { traits.insert(.traitItalic) }
            if span.code {
                font = UIFont.monospacedSystemFont(ofSize: font.pointSize * 0.92, weight: span.bold ? .semibold : .regular)
            } else if !traits.isEmpty, let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits)) {
                font = UIFont(descriptor: descriptor, size: font.pointSize)
            }
            attributes[.font] = font
            if span.strikethrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if span.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if span.kind == .mention || span.href != nil {
                attributes[.foregroundColor] = UIColor.tintColor
            } else if let colors = NotionColor.colors(span.color), let foreground = colors.0 {
                attributes[.foregroundColor] = UIColor(foreground)
            }
            if span.code { attributes[.backgroundColor] = UIColor.secondarySystemFill }
            result.append(NSAttributedString(string: span.text, attributes: attributes))
        }
        return result
    }
}
