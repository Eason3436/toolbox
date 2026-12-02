import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 「檔案」App 挑選器，用複製模式（asCopy）：系統先把檔案下載、複製到 App 的暫存資料夾再交給我們，
/// 不需要安全範圍存取。SwiftUI 的 `.fileImporter` 是「就地開啟」，在 LiveContainer／側載安裝裡
/// 常常點了檔案沒反應（選不到），所以匯入一律用這個。
struct DocumentPicker: UIViewControllerRepresentable {
    var types: [UTType]
    var onPick: (URL) -> Void
    var onCancel: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        let onCancel: () -> Void
        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) } else { onCancel() }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}

extension View {
    /// 取代 `.fileImporter`：複製模式的檔案選擇器（見 `DocumentPicker`）
    func documentPicker(isPresented: Binding<Bool>, types: [UTType], onPick: @escaping (URL) -> Void) -> some View {
        sheet(isPresented: isPresented) {
            DocumentPicker(types: types) { url in
                isPresented.wrappedValue = false
                onPick(url)
            } onCancel: {
                isPresented.wrappedValue = false
            }
            .ignoresSafeArea()
        }
    }
}
