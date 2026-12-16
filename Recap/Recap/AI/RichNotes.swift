import Foundation
import SwiftUI
import WebKit

/// 以前存下來的課程筆記（詳細筆記、Muse 筆記）的顯示：1.9.0 起不再產生，只留著看舊課。
/// App 用自己的樣式顯示，不執行任何程式碼。
enum RichNotes {
    /// 把存下來的筆記轉成可顯示的 HTML：HTML 片段、整份 HTML、Markdown 都可以。
    static func importNotes(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 取出 ```html … ``` 或 ``` … ``` 裡的內容
        if let start = text.range(of: "```"), let close = text.range(of: "```", options: .backwards), close.lowerBound > start.upperBound {
            var inner = String(text[start.upperBound..<close.lowerBound])
            if let newline = inner.firstIndex(of: "\n") { inner = String(inner[inner.index(after: newline)...]) }
            text = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return nil }
        let looksHTML = text.range(of: #"<(section|h1|h2|header|div|ul|p|table)[\s>]"#, options: [.regularExpression, .caseInsensitive]) != nil
        if looksHTML {
            // 整份 HTML：只留 body 內容
            if let body = text.range(of: #"(?is)<body[^>]*>(.*)</body>"#, options: .regularExpression) {
                text = String(text[body]).replacingOccurrences(of: #"(?is)</?body[^>]*>"#, with: "", options: .regularExpression)
            }
            text = text.replacingOccurrences(of: #"(?is)</?main[^>]*>"#, with: "", options: .regularExpression)
            return sanitize(text)
        }
        return MarkdownHTML.convert(text)
    }

    /// 去掉 code block 標記與任何可能執行的東西（WebView 也已關閉 JavaScript）。
    static func sanitize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            s = s.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            if let end = s.range(of: "```", options: .backwards) { s = String(s[..<end.lowerBound]) }
        }
        let patterns = [
            #"(?is)<script.*?</script>"#, #"(?is)<style.*?</style>"#, #"(?is)<iframe.*?</iframe>"#,
            #"(?is)<(object|embed|link|meta|base|form|input)[^>]*>"#,
            #"(?i)\son\w+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)"#,
            #"(?i)(href|src)\s*=\s*("|')\s*javascript:[^"']*("|')"#,
            #"(?i)\ssrc\s*=\s*("|')https?:[^"']*("|')"#,
        ]
        for p in patterns { s = s.replacingOccurrences(of: p, with: "", options: .regularExpression) }
        return s
    }

    static func page(_ body: String, title: String) -> String {
        """
        <!doctype html><html lang="zh-Hant"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(title.replacingOccurrences(of: "<", with: "&lt;"))</title>
        <style>\(css)</style></head><body><main>\(body)</main></body></html>
        """
    }

    static let css = """
    :root{color-scheme:light dark;--bg:#F5F4F0;--card:#FFFFFF;--line:#E4E1DA;--ink:#1F2328;--muted:#6B6F76;--accent:#C9783F;--en:#2F5FA7;
      --note:#EEF3FA;--check:#FBEFE6;--tip:#EEF3FA;--exam:#FFF4DC;--example:#F1F5EE;}
    @media (prefers-color-scheme:dark){:root{--bg:#15181B;--card:#1D2125;--line:#30353B;--ink:#E8E6E1;--muted:#9AA0A6;--accent:#E0965C;--en:#8DB4F5;
      --note:#1E2A38;--check:#3A2A20;--tip:#1E2A38;--exam:#3A3120;--example:#20301F;}}
    *{box-sizing:border-box}
    body{margin:0;background:var(--bg);color:var(--ink);font:17px/1.75 -apple-system,"PingFang TC",sans-serif;-webkit-text-size-adjust:100%}
    main{padding:20px 16px 48px;max-width:760px;margin:0 auto}
    .eyebrow{color:var(--muted);letter-spacing:.12em;font-size:14px;margin:0 0 6px}
    h1{font-family:ui-serif,"Songti TC",serif;font-size:30px;line-height:1.3;margin:0 0 12px}
    .lead{color:var(--muted);margin:0 0 18px}
    .chips{display:flex;flex-wrap:wrap;gap:8px;margin:0 0 22px}
    .chips a{color:var(--ink);text-decoration:none;border:1px solid var(--line);border-radius:999px;padding:6px 14px;font-size:15px;background:var(--card)}
    .card{background:var(--card);border:1px solid var(--line);border-radius:18px;padding:18px 16px;margin:0 0 18px}
    h2{font-family:ui-serif,"Songti TC",serif;font-size:24px;line-height:1.35;margin:0 0 10px;display:flex;gap:12px;align-items:baseline}
    .num{font:600 15px ui-monospace,Menlo,monospace;color:var(--accent);flex:none}
    h3{font-size:16px;margin:0 0 6px;color:var(--accent)}
    .sub{margin:-4px 0 12px;color:var(--muted)}
    code{font-family:ui-monospace,Menlo,monospace;font-size:.92em;color:var(--en);background:none;word-break:break-word}
    strong{font-weight:700}
    ul,ol{padding-left:1.3em;margin:8px 0}
    li{margin:6px 0}
    .steps li::marker{color:var(--accent);font-weight:600}
    .stats{display:grid;grid-template-columns:repeat(auto-fill,minmax(140px,1fr));gap:14px;margin:12px 0 16px}
    .stat{border-top:3px solid var(--accent);padding-top:8px}
    .stat b{display:block;font:700 24px/1.3 ui-monospace,Menlo,monospace;word-break:break-word}
    .stat span{color:var(--muted);font-size:15px}
    aside{border-radius:12px;padding:12px 14px;margin:14px 0}
    aside.note,aside.tip{background:var(--note)} aside.note h3,aside.tip h3{color:var(--en)}
    aside.check{background:var(--check)} aside.exam{background:var(--exam)} aside.example{background:var(--example)}
    aside.example h3{color:#4E9A5B}
    table{width:100%;border-collapse:collapse;margin:12px 0;font-size:15px;display:block;overflow-x:auto}
    th,td{border:1px solid var(--line);padding:8px;text-align:left;vertical-align:top}
    th{background:var(--bg)}
    .task{border-left:3px solid var(--accent);padding:4px 12px;margin:8px 0}
    details{border:1px solid var(--line);border-radius:12px;padding:10px 12px;margin:10px 0}
    summary{font-weight:600;cursor:pointer}
    details p{margin:8px 0 0;color:var(--muted)}
    """
}

/// 顯示詳細筆記（關閉 JavaScript）。
struct RichNotesWebView: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.dataDetectorTypes = []
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.navigationDelegate = context.coordinator
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        if context.coordinator.loaded != html {
            context.coordinator.loaded = html
            view.loadHTMLString(html, baseURL: nil)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(html: html) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded: String
        init(html: String) { loaded = html }

        // 只允許載入筆記本身和頁內跳轉，外部連結交給 Safari
        @MainActor
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .allow }
            if action.navigationType == .linkActivated, let scheme = url.scheme, scheme.hasPrefix("http") {
                await UIApplication.shared.open(url)
                return .cancel
            }
            return .allow
        }
    }
}

struct RichNotesSheet: View {
    let lecture: Lecture
    let html: String
    @Environment(\.dismiss) private var dismiss

    private var page: String { RichNotes.page(html, title: lecture.displayTitle) }

    var body: some View {
        NavigationStack {
            RichNotesWebView(html: page)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("課程筆記")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("關閉", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        if let url = exportURL() {
                            ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        }
                    }
                }
        }
    }

    private func exportURL() -> URL? {
        let safe = lecture.displayTitle.replacingOccurrences(of: "/", with: "-").prefix(40)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(safe).html")
        do {
            try page.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
