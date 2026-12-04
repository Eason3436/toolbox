import SwiftUI
import PhotosUI

/// 助理輸入框的「＋」選單裡的常用問題
struct QuickPrompt: Identifiable {
    let title: String
    let prompt: String
    let systemImage: String
    /// false：先放進輸入框讓人接著貼文章，不直接送出
    var sendsNow = true
    var id: String { title }
}

/// 底部輸入列（控制層，用 Liquid Glass）：一整條膠囊，左邊＋（掃描／照片／常用問題）、中間文字框、
/// 右邊空白時是相機（拍照加單字），有字或圖片時換成送出。送出前顯示圖片縮圖，可以移除。
/// 在輸入列上往下滑就收鍵盤
struct InputBar: View {
    @Binding var text: String
    @Binding var images: [Data]
    var isBusy: Bool
    var focus: FocusState<Bool>.Binding
    @Binding var isScanning: Bool
    var prompts: [QuickPrompt] = []
    var usePrompt: (QuickPrompt) -> Void = { _ in }
    let send: () -> Void

    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isPickingPhotos = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty
    }

    private var canSend: Bool { !isBusy && hasContent }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !images.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                            attachment(data, index: index)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 6)
                }
                .scrollIndicators(.hidden)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(alignment: .bottom, spacing: 2) {
                plusMenu

                TextField("想問哪個字都可以", text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .font(.body)
                    .foregroundStyle(Color.er.text)
                    // 沒在打字時提示字置中，開始輸入就靠前
                    .multilineTextAlignment(text.isEmpty && !focus.wrappedValue ? .center : .leading)
                    .focused(focus)
                    .padding(.vertical, 15)
                    .padding(.horizontal, 4)

                trailingButton
            }
            .padding(.horizontal, 6)
            .modifier(AssistantGlass(shape: RoundedRectangle(cornerRadius: 27, style: .continuous), solid: reduceTransparency))
        }
        .contentShape(Rectangle())
        // 在輸入列上往下滑：收鍵盤（跟上面捲動區往下拖一樣）
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    let down = value.translation.height
                    if down > 24, down > abs(value.translation.width) {
                        focus.wrappedValue = false
                    }
                }
        )
        .animation(.snappy(duration: 0.25), value: images.count)
        .animation(.snappy(duration: 0.2), value: hasContent)
        .fullScreenCover(isPresented: $isScanning) {
            DocumentScanner { pages in
                isScanning = false
                add(pages.compactMap { ImageCompressor.compress($0) })
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $isPickingPhotos, selection: $photoItems,
                      maxSelectionCount: max(AssistantConfig.maxImages - images.count, 1),
                      matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var loaded: [Data] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let compressed = ImageCompressor.compress(data) {
                        loaded.append(compressed)
                    }
                }
                add(loaded)
                photoItems = []
            }
        }
    }

    private var plusMenu: some View {
        Menu {
            Section {
                if DocumentScanner.isAvailable {
                    Button("掃描文件", systemImage: "doc.viewfinder") { isScanning = true }
                        .disabled(images.count >= AssistantConfig.maxImages)
                }
                // PhotosPicker 放在 Menu 裡，選單收起來時選擇器會跟著被關掉（點了沒反應），所以用按鈕＋.photosPicker
                Button("從照片選", systemImage: "photo.on.rectangle") { isPickingPhotos = true }
                    .disabled(images.count >= AssistantConfig.maxImages)
            }
            if !prompts.isEmpty {
                Section("常用") {
                    ForEach(prompts) { prompt in
                        Button(prompt.title, systemImage: prompt.systemImage) { usePrompt(prompt) }
                            .disabled(isBusy && prompt.sendsNow)
                    }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.title3.weight(.medium))
                .foregroundStyle(Color.er.text)
                .frame(width: 42, height: 42)
                .contentShape(Circle())
        }
        .padding(.vertical, 6)
        .accessibilityLabel("加入圖片和常用問題")
    }

    /// 空白：相機（拍照加單字，助理最常用的入口）；有字或圖片：送出
    @ViewBuilder
    private var trailingButton: some View {
        if hasContent || isBusy {
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.bold))
                    .foregroundStyle(canSend ? Color.er.onPrimary : Color.er.textTertiary)
                    .frame(width: 38, height: 38)
                    .background(canSend ? Color.er.primary : Color.er.fill, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .disabled(!canSend)
            .accessibilityLabel("送出")
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else {
            Button {
                if DocumentScanner.isAvailable {
                    isScanning = true
                } else {
                    isPickingPhotos = true
                }
            } label: {
                Image(systemName: "camera")
                    .font(.title3.weight(.regular))
                    .foregroundStyle(Color.er.text)
                    .frame(width: 42, height: 42)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 6)
            .accessibilityLabel("拍照加單字")
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    private func add(_ new: [Data]) {
        guard !new.isEmpty else { return }
        images = Array((images + new).prefix(AssistantConfig.maxImages))
    }

    private func attachment(_ data: Data, index: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            if let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            }
            Button {
                images.remove(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.er.onPrimary, Color.er.primary)
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .accessibilityLabel("移除圖片")
        }
    }
}

/// 助理頁的控制層：Liquid Glass；「降低透明度」打開時改成實心底
struct AssistantGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let solid: Bool

    func body(content: Content) -> some View {
        if solid {
            content
                .background(Color.er.surfaceHigh, in: shape)
                .overlay(shape.strokeBorder(Color.er.outline))
        } else {
            content.glassEffect(.regular.interactive(), in: shape)
        }
    }
}
