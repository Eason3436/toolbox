import AtmosCore
import SwiftUI

/// 警特報：永遠放在最上面、不收合。顏色是 App 的嚴重度（不是官方色）。
struct WarningCard: View {
    var warning: WeatherReport.ActiveWarning

    var body: some View {
        let w = warning.warning
        let color = warning.isSevere ? AtmosColor.warning : AtmosColor.advisory
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color)
                Text(w.phenomenon + w.significance).font(.headline)
                Spacer()
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(AtmosColor.tertiaryText)
            }
            if let until = w.validUntil {
                Text("有效至 \(until.formatted(.dateTime.month().day().hour().minute()))")
                    .font(AtmosFont.secondary)
                    .foregroundStyle(AtmosColor.secondaryText)
            }
            if let text = warning.bulletin?.text, !text.isEmpty {
                Text(text).font(AtmosFont.secondary).lineLimit(3)
            }
            Text("\(w.county)\(w.areas.isEmpty ? "" : "（\(w.areas.joined(separator: "、"))）") · 中央氣象署")
                .font(.caption)
                .foregroundStyle(AtmosColor.tertiaryText)
        }
        .atmosCard(emphasis: color)
        .accessibilityElement(children: .combine)
        .accessibilityHint("打開官方全文")
    }
}

/// 警特報全文（官方文字原樣顯示，不改寫）。
struct WarningDetail: View {
    var warning: WeatherReport.ActiveWarning
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let w = warning.warning
        let b = warning.bulletin
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(b?.title ?? (w.phenomenon + w.significance)).font(.title2.weight(.bold))
                        Text(b?.issuer ?? "中央氣象署").font(AtmosFont.secondary).foregroundStyle(.secondary)
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        if let t = b?.issuedAt { row("發布", t) }
                        if let t = b?.updatedAt { row("更新", t) }
                        if let t = w.validFrom ?? b?.validFrom { row("生效", t) }
                        if let t = w.validUntil ?? b?.validUntil { row("有效至", t) }
                    }
                    .font(AtmosFont.secondary)

                    if let text = b?.text, !text.isEmpty {
                        Text(text).font(.body).textSelection(.enabled)
                    } else {
                        Text("沒有拿到官方全文（W-C0033-002）。以中央氣象署網站公布的為準。")
                            .font(.body).foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("影響範圍").font(.headline)
                        Text((b?.areas.isEmpty == false ? b!.areas : [w.county] + w.areas).joined(separator: "、"))
                            .font(AtmosFont.secondary)
                    }
                    Text("資料來源：中央氣象署 W-C0033-001、W-C0033-002。Atmos 只轉載，內容以官方發布為準。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(Spacing.page)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("關閉")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: String, _ d: Date) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(d.formatted(.dateTime.month().day().hour().minute()))
        }
    }
}
