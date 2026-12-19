import SwiftUI
import UniformTypeIdentifiers
import FootprintCore

/// 足跡修復：匯入 Google 時間軸 JSON／GPX → 選路網 → 依交通方式用道路或軌道修正偏移、補回缺少的路線 → 比較、手動修正 → 匯出 GPX。
struct FootprintRepairView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model = FootprintModel()
    @State private var showFootprintPicker = false
    @State private var showMapPicker = false
    @State private var confirmDownload = false
    @State private var showResult = false
    /// 從首頁帶進來的檔案（GPX、時間軸 JSON）。
    var initialFiles: [URL] = []

    var body: some View {
        NavigationStack {
            Form {
                if model.document == nil { introSection }
                footprintSection
                if model.document != nil {
                    roadSection
                    settingsSection
                }
                if model.phase == .working { progressSection }
            }
            .tbGroundBackground()
            .listSectionSpacing(24)
            .navigationTitle("足跡修復")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { model.cancel(); dismiss() }
                }
                if model.result != nil && model.phase != .working {
                    ToolbarItem(placement: .primaryAction) {
                        Button("結果") { showResult = true }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .navigationDestination(isPresented: $showResult) {
                FootprintResultView(model: model)
            }
            .sheet(isPresented: $showFootprintPicker) {
                DocumentPicker(types: FootprintTypes.footprints) { urls in
                    showFootprintPicker = false
                    model.importFiles(urls)
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showMapPicker) {
                DocumentPicker(types: [.item]) { urls in
                    showMapPicker = false
                    model.importMap(urls)
                }
                .ignoresSafeArea()
            }
            .alert("下載這段足跡經過的道路？", isPresented: $confirmDownload) {
                Button("下載並修復") { model.run() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("會連線到 OpenStreetMap 的 Overpass 伺服器，送出 \(model.downloadTileCount) 個約 5 公里見方的方格範圍。足跡點、時間和檔案都不會送出，但伺服器能從方格看出大略的地區。下載過的方格會存在這台裝置上。")
            }
            .alert("足跡修復", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("好") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
            .onChange(of: model.phase) { _, phase in
                if phase == .done { showResult = true }
            }
            .task {
                if !initialFiles.isEmpty && model.document == nil { model.importFiles(initialFiles) }
            }
        }
        .tint(.tbAccent)
        .interactiveDismissDisabled(model.phase == .working || model.result != nil)
        .sensoryFeedback(.success, trigger: model.phase == .done)
        .sensoryFeedback(.error, trigger: model.errorMessage != nil)
    }

    // MARK: 說明

    private var introSection: some View {
        Section {
            Label {
                Text("把偏離的定位點吸回實際道路或軌道，缺少的路段依路網補回來。步行、自行車、汽機車用道路，火車、高鐵、捷運、單軌用軌道。")
            } icon: { Image(systemName: "point.topleft.down.to.point.bottomright.curvepath") }
            Label {
                Text("原始定位點的時間一律不改；補上的點依預估通行時間，在前後兩個原始時間之間分配，是推估，不是實際速度。")
            } icon: { Image(systemName: "clock.badge.checkmark") }
            Label {
                Text("飛機、渡輪，以及航廈、車站裡沒有路網的地方保留原軌跡，不硬吸到旁邊的馬路；可以在結果裡手繪修正。")
            } icon: { Image(systemName: "airplane.departure") }
            Label {
                Text("全部在這台裝置上處理，不會上傳足跡。原檔不動，另存新的 GPX。")
            } icon: { Image(systemName: "lock") }
        }
        .foregroundStyle(Color.tbInk)
        .listRowBackground(Color.tbSurface)
    }

    // MARK: 足跡

    private var footprintSection: some View {
        Section {
            if let doc = model.document {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.sources.map(\.lastPathComponent).joined(separator: "、"))
                        .foregroundStyle(Color.tbInk)
                        .lineLimit(2)
                    Text(model.documentSummary)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color.tbInkSecondary)
                    if let range = doc.timeRange {
                        Text(range.lowerBound.formatted(date: .abbreviated, time: .omitted) + " – "
                             + range.upperBound.formatted(date: .abbreviated, time: .omitted))
                            .font(.subheadline)
                            .foregroundStyle(Color.tbInkSecondary)
                    }
                }
                .padding(.vertical, 2)
                .listRowBackground(Color.tbSurface)
            }
            Button {
                showFootprintPicker = true
            } label: {
                Label(model.document == nil ? "選擇 GPX 或時間軸 JSON" : "換其他檔案", systemImage: "doc.badge.plus")
            }
            .disabled(model.phase == .working)
            .listRowBackground(Color.tbSurface)
        } header: {
            Text("足跡").foregroundStyle(Color.tbInkSecondary)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(model.importNotes, id: \.self) { Text($0) }
                if model.document == nil {
                    Text("Google 地圖「時間軸」匯出的 JSON、其他 App 的 GPX 都可以；兩種一起選時，GPX 是足跡，時間軸用來判斷交通方式。")
                }
            }
            .foregroundStyle(Color.tbInkSecondary)
        }
    }

    // MARK: 路網

    private var roadSection: some View {
        Section {
            CapsuleSegments(options: [ParamOption(value: "file", label: "本機路網檔"),
                                      ParamOption(value: "download", label: "下載道路")],
                            selection: Binding(get: { model.roadSource.rawValue },
                                               set: { model.roadSource = FootprintModel.RoadSourceChoice(rawValue: $0) ?? .file }))
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

            if model.roadSource == .file {
                ForEach(model.mapFiles) { file in
                    Button {
                        model.selectedMap = file.url
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "map")
                                .foregroundStyle(Color.tbInkSecondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name).foregroundStyle(Color.tbInk).lineLimit(1)
                                Text(Workspace.formattedSize(file.size) + " · " + file.date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.subheadline)
                                    .foregroundStyle(Color.tbInkSecondary)
                            }
                            Spacer()
                            if model.selectedMap == file.url {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Color.tbAccent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.selectedMap == file.url ? .isSelected : [])
                    .swipeActions {
                        Button("刪除", role: .destructive) { model.deleteMap(file) }
                    }
                    .listRowBackground(Color.tbSurface)
                }
                Button {
                    showMapPicker = true
                } label: {
                    Label("加入路網檔…", systemImage: "plus")
                }
                .listRowBackground(Color.tbSurface)
            } else {
                Label {
                    Text("只送出足跡經過的 \(model.downloadTileCount) 個方格範圍，不送出足跡。下載過的地區之後可以離線使用。")
                } icon: { Image(systemName: "square.grid.3x3") }
                .foregroundStyle(Color.tbInk)
                .listRowBackground(Color.tbSurface)
            }
        } header: {
            Text("路網").foregroundStyle(Color.tbInkSecondary)
        } footer: {
            Text(model.roadSource == .file
                 ? "到 download.openstreetmap.fr、Geofabrik 或 BBBike 下載地區的 .osm.pbf，存到「檔案」後加入。道路、軌道、航廈與車站範圍都從這個檔案讀，比對完全在這台裝置上，不連網。"
                 : "道路、軌道與航廈範圍 © OpenStreetMap 貢獻者（ODbL）。")
                .foregroundStyle(Color.tbInkSecondary)
        }
    }

    // MARK: 設定

    private var settingsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("補上的點").foregroundStyle(Color.tbInk)
                CapsuleSegments(options: FootprintModel.SpacingChoice.allCases.map { ParamOption(value: $0.rawValue, label: $0.label) },
                                selection: Binding(get: { model.spacing.rawValue },
                                                   set: { model.spacing = .init(rawValue: $0) ?? .corners; model.applySpacing() }))
            }
            .padding(.vertical, 4)
            .listRowBackground(Color.tbSurface)
            if model.document?.activities.isEmpty == true {
                Picker("交通方式", selection: $model.fallback) {
                    ForEach(FootprintModel.FallbackChoice.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .listRowBackground(Color.tbSurface)
            }
            Toggle("離群點放回路線上", isOn: $model.relocateOutliers)
                .listRowBackground(Color.tbSurface)
        } header: {
            Text("設定").foregroundStyle(Color.tbInkSecondary)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.spacing == .corners
                     ? "只放道路轉折點，讓匯入的 App 自己畫平滑的線，檔案最小。"
                     : "轉折點之外再補點，給不會自己沿路畫線的 App 用。")
                if model.document?.activities.isEmpty == false {
                    Text("交通方式依時間軸的活動類型；修好後可以在結果裡逐段改。")
                } else if model.fallback == .automatic {
                    Text("沒有活動類型時依速度和附近的路網推測，可能猜錯；修好後可以在結果裡逐段改。")
                }
            }
            .foregroundStyle(Color.tbInkSecondary)
        }
    }

    private var progressSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: model.progress)
                Text(model.status)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Color.tbInkSecondary)
            }
            .padding(.vertical, 4)
            .listRowBackground(Color.tbSurface)
        }
    }

    // MARK: 底部

    @ViewBuilder
    private var bottomBar: some View {
        Group {
            if model.phase == .working {
                Button("取消", role: .cancel) { model.cancel() }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .buttonStyle(.glass)
            } else if model.document == nil {
                PrimaryButton(title: "選擇足跡檔案", systemImage: "doc.badge.plus") { showFootprintPicker = true }
            } else {
                PrimaryButton(title: model.result == nil ? "開始修復" : "重新修復", systemImage: "wand.and.stars") {
                    if model.roadSource == .download { confirmDownload = true } else { model.run() }
                }
                .disabled(!model.canRun)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

enum FootprintTypes {
    static var gpx: UTType { UTType(filenameExtension: "gpx") ?? .xml }
    static var footprints: [UTType] { [gpx, .json, .xml] }
}
