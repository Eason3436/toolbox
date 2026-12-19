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
- **足跡修復第二階段：多交通方式與路網**（2026-12-19，0.2.0，ADR 0008）：
  - 交通方式：步行、跑步、自行車、汽機車、公車走 OSM 道路；火車、高鐵、捷運、單軌、電車走 OSM 軌道（`railway=*`，各交通方式能用哪些軌道見 `TravelMode.railWeights`）；飛機、渡輪、纜車、停留、未知一律保留原軌跡，不吸附任何路網。依時間軸活動類型 → 沒有時依速度＋兩端附近有沒有軌道推測（標「依速度推測」）→ 使用者可在結果裡逐段或連續幾段改（`RepairEngine.setMode` 只重算那幾段）。轉乘按段處理，每段用自己的路網。
  - 沒有路網的地方（航廈、車站、廣場，範圍從 OSM 的 `aeroway=terminal`、`railway=station` 等封閉範圍讀，見 `Areas.swift`）：步行只能走範圍內的步行路網；附近沒有可用路網或「過去再回來」速度不合理以外的點，視為真的在路網外，整段保留原軌跡並在「需要確認」列出，不會吸到旁邊的公路。可以手繪（直線連接控制點，標 `manual`）或保留原樣。
  - 長距離只剩兩點：路網走廊依距離放寬（`CoverageTiles` 的 corridor，最多 8 km）；補點時間依各路段預估通行時間在兩個原始時間之間分配。有活動類型的段最長 6 小時，依速度推測的仍是 30 分鐘。
  - 手動：選一段可改交通方式、改手繪／沿路網、保留原軌跡、重設；拖中間的方塊加控制點，控制點可再拖或移除；全部可復原。
  - **Apple 地圖只做暫時參考**：選開車／步行／自行車的段，使用者同意後用 `MKDirections` 拿一條參考路線畫成虛線（`Toolbox/Footprint/AppleMapsReference.swift`），只送兩端座標與交通方式、不送時間；不寫進修復結果、不進復原紀錄、不匯出，換段或離開就清掉。路網修復仍全部用本機 OSM。
  - GPX：補上的點加 `<repair:source>`（`osm-road`／`osm-rail`／`manual`）和 `<repair:mode>`；原始點完全不加。人生點點等 App 匯入時會忽略不認得的擴充標記。
  - 來源支援矩陣：

    | 情境 | 路線來源 | 退路 |
    |---|---|---|
    | 汽機車、公車 | OSM 道路（本機） | 找不到路或繞太遠：保留原軌跡；可看 Apple 地圖開車參考線再手動拖 |
    | 步行、跑步 | OSM 道路（步行可走的路） | 同上；Apple 地圖步行參考 |
    | 自行車 | OSM 道路 | 同上；Apple 地圖自行車參考（iOS 14+） |
    | 火車、高鐵、捷運、單軌、電車 | OSM 軌道（本機） | 沒有軌道資料或找不到路：保留原軌跡；Apple 地圖不提供軌道路線幾何 |
    | 飛機、渡輪、纜車 | 無 | 一律保留原軌跡，可手繪 |
    | 航廈、車站、廣場內步行 | 範圍內的 OSM 步行路網 | 沒有就保留原軌跡，可手繪；不吸附公路 |
    | 沒有網路 | 本機 `.osm.pbf` 與下載過的方格 | 沒有路網的段保留原軌跡；Apple 參考線顯示「沒有網路」 |

  - 實機驗收（iPhone 17 Pro Max，尚未實測）：見 PR 的測試計畫。已知限制：用 relation（multipolygon）畫的航廈範圍還讀不到；OSM 沒畫室內步道的航廈只能保留原軌跡或手繪。
- 結構：`Engine/`（積木註冊、功能包）、`Operations/`（各類處理）、`Views/`、`Services/`
- iOS 26 起；Bundle ID `com.eason3436.toolbox`；Swift 5
