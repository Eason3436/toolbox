# Toolbox 工具箱

> 改這個 App 前先讀這份；共用規則（工作流程、品質檢查、限制）在根目錄 `AGENTS.md`。
> 內容是 2026-12-17 從 `CLAUDE.md` 原文搬來的，之後這個 App 的現況只更新這裡。

- 原始碼：`Toolbox/、Packages/FootprintCore/、根目錄 project.yml`
- Workflow：`.github/workflows/build.yml`

## 現況與決定

檔案工具：把檔案丟進來，自動判斷類型、列出能做的事，全部離線。
- 圖片：比例裁切（含 XPan 65:24）、轉檔、壓縮、縮放、移除 EXIF/位置、OCR、去背、QR、拼長圖、轉 PDF 等
- 原況照片：移除影片部分但保留編輯、景深、時間地點
- 影片／音訊：壓縮、轉檔、剪輯、擷取音訊、轉 GIF、語音轉文字（SRT）
- **4K 轉 1080p（保留空間音訊）**：獨立畫面 `Views/DownscaleView.swift`（首頁 ＋ 選單／空白首頁）。PHPicker `.current` 拿原檔 → AVAssetReader/Writer 自己組（不用 ExportSession），影像 HEVC 1080p、音訊與 timed metadata passthrough；碼率規則在 `Operations/Downscale/BitrateCalculator.swift`，單元測試在 `ToolboxTests/`
- PDF：轉 Markdown、合併、拆分、轉圖、加解密碼
- 文件（MD/HTML/TXT/CSV/JSON/Office）：轉 PDF、DOCX、Markdown、繁簡轉換、修亂碼
- **功能包**：JSON 檔把內建積木串成新功能，不用重新打包（格式見 `README.md`）
- 捷徑／Siri（`Toolbox/Intents`）、長時間工作用 `BGContinuedProcessingTask`（系統 Live Activity）；在 LiveContainer 裡另外用 LC 通用即時動態顯示進度（`Toolbox/LiveContainer/`，`LCLiveActivityAttributes.swift` 從 `LiveContainer/overlay` 原封不動複製，Recap 的 `Services/`、Atmos 的 `Services/LiveContainer/` 也各有一份，改了全部一起改，`livecontainer.yml` 會比對）
- **足跡修復**（2026-12-16，使用者的 Footprint Repair 原型＋規格）：匯入 Google 時間軸 JSON（iOS 匯出、semanticSegments、Records、timelineObjects）／GPX → 依 OSM 路網做 HMM 地圖匹配（可跳過離群點）→ 修正偏移、沿路補回缺少的路線 → 修復前／後／疊加比較、拖曳原始點或路線修正（可復原）→ 匯出 GPX（命名空間 `urn:toolbox:footprint-repair:v1`，可關掉標記）。**原始點的時間字串原樣寫回、絕不修改**；補上的點時間依道路預估車速在前後兩個原始時間之間按比例分配（整數秒、嚴格遞增），不是平均分配，也不代表當時路況。核心是純 Swift 套件 `Packages/FootprintCore`（OSM PBF／XML 解析含自己的 inflate、路網、Dijkstra、匹配、修復、GPX、時間軸；Linux 可跑 `swift test`，`build.yml` 的 `footprint-core-tests` 在 ubuntu 跑；`footprint-cli` 是驗證用的命令列）。App 端在 `Toolbox/Footprint/`（`FootprintModel`、`RoadSources`）和 `Views/Footprint/`。路網優先用使用者匯入的本機 `.osm.pbf`（存 Application Support/Footprints/Maps，完全離線）；「下載道路」要使用者確認後才連 Overpass，只送方格範圍、不送足跡。**私人足跡檔不能進 repo、不能上傳第三方**；測試只用程式產生的假軌跡＋`Fixtures/naha-kokusai.osm.pbf`（ODbL）
- 結構：`Engine/`（積木註冊、功能包）、`Operations/`（各類處理）、`Views/`、`Services/`
- iOS 26 起；Bundle ID `com.eason3436.toolbox`；Swift 5
