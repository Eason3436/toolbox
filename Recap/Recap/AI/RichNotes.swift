import Foundation
import SwiftUI
import WebKit

/// 用 Gemini 把整堂課整理成排版完整的課程筆記（HTML）：課堂流程、各主題重點、數字卡、
/// 課堂流程、各主題重點、會考、補充、事實查核、單字表。App 用自己的樣式顯示，不執行任何程式碼。
enum RichNotes {
    static func generate(lecture: Lecture, transcript: String, memory: String) async throws -> String {
        let (system, prompt) = prompts(lecture: lecture, transcript: transcript, memory: memory)
        if AIConfig.usesClaude {
            // Claude：只送逐字稿文字；筆記很長，給足輸出空間、思考深度中等
            let html = try await ClaudeClient.generate(system: system, prompt: prompt, maxTokens: 32_000, effort: .medium)
            return sanitize(html)
        }
        let html: String
        do {
            // 可以上網查證，事實查核比較準
            html = try await GeminiClient.generate(system: system, prompt: prompt, temperature: 0.4, googleSearch: true)
        } catch GeminiError.server(let code, _) where code == 400 {
            // 這個模型或方案不支援搜尋：不查證也照樣整理
            html = try await GeminiClient.generate(system: system, prompt: prompt, temperature: 0.4)
        }
        return sanitize(html)
    }

    /// 給 Gemini 或其他 AI 用的（系統提示, 使用者提示）
    static func prompts(lecture: Lecture, transcript: String, memory: String) -> (String, String) {
        let subject = lecture.subject ?? .general
        let kind = subject.isSeminar ? "講座" : (subject == .general ? "課" : "\(subject.title)課")
        let date = lecture.start.formatted(.dateTime.year().month().day().weekday(.wide).hour().minute())
        let system = """
        你是台灣頂尖的高中助教兼筆記達人，要把一堂\(kind)的逐字稿整理成學生複習用的「上課紀錄整理」。
        逐字稿是語音辨識結果，老師常中英夾雜，會有錯字、把英文聽成中文諧音、斷句錯誤，請依上下文與科目知識修正。
        這是學生自己的私人筆記，照實整理即可。一律使用台灣繁體中文；英文術語保留原文。
        \(subject == .general ? "" : subject.noteFocus)
        \(memory)
        """
        let prompt = """
        上課時間：\(date)
        以下是完整逐字稿：
        \(transcript)

        請輸出一份 HTML 片段（不要 <html>、<head>、<style>、<script>，不要 Markdown code block），只能使用下列結構與 class：

        <header>
          <p class="eyebrow">科目或課名・上課紀錄整理</p>
          <h1>這堂課的標題（點出主題）</h1>
          <p class="lead">高層次摘要：4～6 句，先點出核心主題，再講各主題之間的脈絡、因果與結論，不逐條列細節</p>
        </header>
        <nav class="chips"><a href="#s0">課堂流程</a><a href="#s1">主題一</a>…<a href="#todo">\(subject.isSeminar ? "講者強調" : "老師提醒")</a><a href="#vocab">單字表</a></nav>

        <section class="card" id="s0"><h2><span class="num">00</span>課堂流程</h2>
          <ol class="steps"><li>依時間順序的每個環節（暖身、講解、看影片、討論、活動、交代作業…）</li></ol>
        </section>

        每個主題一個 section（依上課順序，id 用 s1、s2…，num 用 01、02…）：
        <section class="card" id="s1"><h2><span class="num">01</span>主題名稱</h2>
          <p class="sub">英文全名或一句定義（有才寫）</p>
          <div class="stats"><div class="stat"><b>關鍵數字或名詞</b><span>說明</span></div>…</div>（有重要數字、年份、比例時才用，2～6 個）
          <ul><li><strong>概念</strong>（<code>English term</code>）：具體解釋、老師舉的例子、因果關係</li></ul>
          <table>…</table>（有對照、分類時才用）
          <aside class="example"><h3>課堂範例</h3>老師舉的例子，推導過程寫清楚</aside>
          <aside class="tip"><h3>老師的提示</h3>老師提醒要注意的地方</aside>
          <aside class="exam"><h3>★ 會考</h3>老師說會考、要背、常考的內容</aside>
          <aside class="note"><h3>補充</h3>幫助理解的背景知識（標明是補充）</aside>
          <aside class="check"><h3>事實查核</h3><ul><li>逐字稿或老師說法和目前事實不一致的地方，寫出正確說法與理由</li></ul></aside>
        </section>

        \(subject.isSeminar ? seminarExtra : classExtra)

        最後一個 section：
        <section class="card" id="vocab"><h2><span class="num">字</span>單字表</h2><table><tr><th>英文</th><th>詞性</th><th>中文</th><th>課堂用法</th></tr>…</table></section>

        規則：
        - aside 只在真的有內容時才放。
        - 不要出練習題、自我測驗或參考答案。
        - 重點要詳細具體，保留老師的例子、數字、公式、原話重點；不要空泛。
        - 講座不用會考，改成 <aside class="exam"><h3>★ 講者強調</h3>…</aside>。
        - 英文術語一律用 <code> 包起來；重點詞用 <strong>。
        - 只根據逐字稿與可靠常識，不要編造課堂上沒發生的事；補充與事實查核要標清楚。
        """
        return (system, prompt)
    }

    /// 一鍵匯出：提示詞＋逐字稿，貼給任何 AI（ChatGPT、Claude、Gemini 網頁版…）。
    static func exportText(lecture: Lecture, transcript: String, memory: String) -> String {
        let (system, prompt) = prompts(lecture: lecture, transcript: transcript, memory: memory)
        return """
        【給 AI 的指示】
        \(system)

        請整理成「課程筆記」：高層次摘要、課堂流程、各主題重點、老師提醒事項、單字表，排版清楚明瞭。
        摘要要寫成高層次摘要：先用一兩句點出這堂課的核心主題，再說明各主題之間的脈絡與因果、老師想讓學生理解的大方向和結論；不要逐條列細節（細節放在各主題的重點裡）。
        輸出方式（二選一，優先第一種）：
        1. 如果你能產生檔案，請產生一個 notes.html 檔案讓我下載，內容就是下面規定的 HTML 片段。
        2. 不能產生檔案的話，直接在回覆裡輸出下面規定的 HTML 片段，整段放在一個 ```html 程式碼區塊裡。
        如果你沒辦法輸出 HTML，改用 Markdown 也可以：# 課名、> 摘要、## 每個主題、- 重點、表格、**粗體**。
        不要在筆記前後加任何說明文字。

        \(prompt)
        """
    }

    /// 匯入其他 AI 產生的筆記：HTML 片段、整份 HTML、Markdown 都可以。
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

    /// 一般課：專門一張卡收老師交代的事
    private static let classExtra = """
    主題之後，加一個 section 整理老師提醒事項（沒有就寫「這堂課沒有特別交代」）：
    <section class="card" id="todo"><h2><span class="num">★</span>老師提醒事項</h2>
      <div class="task"><strong>作業／小考／段考／報告／要帶的東西</strong>：內容、範圍（課本頁碼、題號）、日期或期限</div>…
      <ul><li>老師說「會考」「要背」「很重要」的重點，一句話寫清楚要考什麼</li></ul>
    </section>
    重點放在：上課重點、摘要、老師提醒的事項；國文注意作者、文意、修辭與注釋，自然科注意公式、單位、實驗步驟與推導，社會科注意年代、因果與比較。
    """

    /// 講座：著重內容與論點
    private static let seminarExtra = """
    這是講座，第一個主題 section 前的 header 的 lead 要寫出講者（有提到才寫）、主題和核心論點；課堂流程改成「講座流程」。
    主題之後，加一個 section：
    <section class="card" id="todo"><h2><span class="num">★</span>講者強調</h2>
      <ul><li>講者的核心論點、結論、特別要聽眾記住的話或行動建議</li></ul>
      <div class="task"><strong>問答</strong>：聽眾問了什麼、講者怎麼回答（有才寫）</div>
    </section>
    重點放在：講座內容、核心論點與證據、講者舉的案例；不要寫成考試筆記。
    """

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
