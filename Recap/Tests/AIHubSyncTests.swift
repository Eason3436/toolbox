import Testing
import Foundation
@testable import Recap

/// 同步到 AI Hub（recap-sync）：只送白名單欄位、不送原文和音檔、版本、分批、筆記轉 Markdown
struct AIHubPayloadTests {
    private let start = Date(timeIntervalSince1970: 1_765_000_000)

    private func source(
        lines: [AIHubLectureSource.Line] = [.init(source: "今天講膜正三價", corrected: "今天講錳正三價。"), .init(source: "嗯嗯", corrected: ""), .init(source: "好", corrected: nil)],
        current: Bool = true,
        merged: String? = nil,
        notes: String? = nil,
        summary: AIHubLectureSource.Summary? = nil,
        recordings: [String] = ["2026-12-06/0810-lec-ab12.m4a"],
        end: Date? = nil,
        waiting: Bool = false,
        subject: String? = "化學"
    ) -> AIHubLectureSource {
        AIHubLectureSource(
            id: UUID(uuidString: "6F1C2D4E-0000-4000-8000-000000000001")!,
            day: "2026-12-06", title: "化學｜氧化還原", subject: subject,
            start: start, end: end ?? start.addingTimeInterval(3000), waitingForTranscription: waiting,
            recordingIDs: recordings, lines: lines,
            correctionIsCurrent: current, correctionRevision: "abc123", correctionRules: 2,
            correctedAt: start.addingTimeInterval(4000), mergedTranscript: merged,
            notesHTML: notes, summary: summary
        )
    }

    private func keys(_ payload: AIHubLecturePayload) throws -> Set<String> {
        let data = try AIHubPayload.encode(payload)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return Set(object.keys)
    }

    @Test func onlyWhitelistedKeysAndNeverRawTranscriptOrAudio() throws {
        let summary = AIHubLectureSource.Summary(title: "氧化還原", overview: "概要", keyPoints: ["重點一"], terms: ["redox"], todos: ["寫講義"], examPoints: ["會考"], generatedAt: start)
        let payload = try #require(AIHubPayload.make(source(notes: "<h1>筆記</h1><p>內容</p>", summary: summary)))
        let keys = try keys(payload)
        #expect(keys.isSubset(of: AIHubPayload.allowedKeys))
        #expect(!keys.contains("transcript"))
        #expect(!keys.contains("kind"))
        #expect(!keys.contains { $0.contains("audio") || $0 == "file" || $0 == "blob" })
        #expect(keys.isSuperset(of: ["id", "day", "title", "recording_ids", "starts_at"]))
    }

    @Test func correctedTranscriptAlwaysHasVersionAndSkipsClearedNoise() throws {
        let payload = try #require(AIHubPayload.make(source()))
        #expect(payload.correctedTranscript == "今天講錳正三價。\n好")
        #expect(payload.transcriptVersion == "claude-rules2-srcabc123")
        #expect(payload.transcriptCorrectedAt != nil)
        // 原文（膜正三價）不能出現
        #expect(payload.correctedTranscript?.contains("膜") == false)
    }

    @Test func staleCorrectionIsNotSentAndRawIsNeverUsed() throws {
        // 原文改過（校正作廢）、沒有合併稿：只送中繼資料＋筆記，不送原文
        let summary = AIHubLectureSource.Summary(title: "t", overview: "o", keyPoints: [], terms: [], todos: [], examPoints: [], generatedAt: start)
        let payload = try #require(AIHubPayload.make(source(current: false, summary: summary)))
        #expect(payload.correctedTranscript == nil)
        #expect(payload.transcriptVersion == nil)
        let keys = try keys(payload)
        #expect(!keys.contains("corrected_transcript"))
        #expect(!keys.contains("transcript_version"))
        // 只有原文、什麼都沒有：不同步
        #expect(AIHubPayload.make(source(current: false)) == nil)
    }

    @Test func mergedTranscriptIsLegacyFallback() throws {
        let payload = try #require(AIHubPayload.make(source(current: false, merged: "AI 合併稿")))
        #expect(payload.correctedTranscript == "AI 合併稿")
        #expect(payload.transcriptVersion == "recap-merged-v1")
    }

    @Test func unfinishedLecturesAreSkipped() {
        #expect(AIHubPayload.make(source(waiting: true)) == nil)
        var unfinished = source()
        unfinished.end = nil
        #expect(AIHubPayload.make(unfinished) == nil)
    }

    @Test func subjectNilIsSentAsExplicitNull() throws {
        let payload = try #require(AIHubPayload.make(source(subject: nil)))
        let text = String(decoding: try AIHubPayload.encode(payload), as: UTF8.self)
        #expect(text.contains(#""subject":null"#))
    }

    @Test func recordingIDsDeduplicateAndFallBack() {
        let id = UUID()
        #expect(AIHubPayload.recordingIDs(["a.m4a", "b.m4a", "a.m4a", " "], lectureID: id) == ["a.m4a", "b.m4a"])
        #expect(AIHubPayload.recordingIDs([], lectureID: id) == [AIHubPayload.fallbackRecordingID(id)])
        let many = (0..<80).map { "f\($0).m4a" }
        #expect(AIHubPayload.recordingIDs(many, lectureID: id).count == AIHubPayload.maxRecordingIDs)
        let long = String(repeating: "x", count: 200) + ".m4a"
        #expect(AIHubPayload.recordingIDs([long], lectureID: id).first?.count == AIHubPayload.maxRecordingIDLength)
    }

    @Test func fingerprintChangesOnlyWithContent() throws {
        let a = try AIHubPayload.encode(try #require(AIHubPayload.make(source())))
        let b = try AIHubPayload.encode(try #require(AIHubPayload.make(source())))
        #expect(AIHubPayload.fingerprint(a) == AIHubPayload.fingerprint(b))
        let changed = try AIHubPayload.encode(try #require(AIHubPayload.make(source(recordings: ["other.m4a"]))))
        #expect(AIHubPayload.fingerprint(a) != AIHubPayload.fingerprint(changed))
    }

    @Test func limitsAreCheckedBeforeSending() throws {
        var payload = try #require(AIHubPayload.make(source()))
        #expect(AIHubPayload.problem(payload, encodedBytes: 1_000) == nil)
        #expect(AIHubPayload.problem(payload, encodedBytes: AIHubPayload.maxSingleBytes + 1) != nil)
        payload.correctedTranscript = String(repeating: "字", count: AIHubPayload.maxCorrectedChars + 1)
        #expect(AIHubPayload.problem(payload, encodedBytes: 1_000) != nil)
    }

    @Test func batchesRespectCountAndSize() {
        let small = Array(repeating: 100, count: 45)
        #expect(AIHubPayload.batches(sizes: small) == [0..<20, 20..<40, 40..<45])
        let big = Array(repeating: 500_000, count: 5)
        let ranges = AIHubPayload.batches(sizes: big)
        #expect(ranges == [0..<4, 4..<5])
        #expect(AIHubPayload.batches(sizes: []) == [])
        let body = AIHubPayload.batchBody([Data(#"{"id":"a"}"#.utf8), Data(#"{"id":"b"}"#.utf8)])
        #expect(String(decoding: body, as: UTF8.self) == #"{"lectures":[{"id":"a"},{"id":"b"}]}"#)
    }

    @Test func endpointUsesProjectURLAndRequiresHTTPS() {
        #expect(AIHubPayload.endpoint(projectURL: "https://example.supabase.co/")?.absoluteString == "https://example.supabase.co/functions/v1/recap-sync")
        #expect(AIHubPayload.endpoint(projectURL: "https://example.supabase.co/rest/v1/", path: "/status")?.absoluteString == "https://example.supabase.co/functions/v1/recap-sync/status")
        #expect(AIHubPayload.endpoint(projectURL: "http://example.supabase.co") == nil)
        #expect(AIHubPayload.endpoint(projectURL: "") == nil)
    }

    @Test func responsesAreReadLeniently() {
        #expect(AIHubPayload.errorMessage(Data(#"{"ok":false,"error":"unauthorized"}"#.utf8)) == "unauthorized")
        #expect(AIHubPayload.acceptedIDs(Data(#"{"ok":true,"mode":"single","item":{"id":"x","status":"created"}}"#.utf8)) == ["x"])
        #expect(AIHubPayload.acceptedIDs(Data(#"{"ok":true,"mode":"batch","count":2,"items":[{"id":"a"},{"id":"b"}]}"#.utf8)) == ["a", "b"])
        #expect(AIHubPayload.statusSummary(Data(#"{"ok":true,"synced_lectures":3,"indexed_documents":5}"#.utf8)).contains("3"))
        #expect(AIHubPayload.statusSummary(Data("not json".utf8)) == "連線成功")
    }
}

struct NotesMarkdownTests {
    @Test func convertsRichNotesStructure() {
        let html = """
        <header><p class="eyebrow">化學・上課紀錄整理</p><h1>氧化還原</h1><p class="lead">摘要 &amp; 脈絡</p></header>
        <nav class="chips"><a href="#s0">課堂流程</a><a href="#s1">主題一</a></nav>
        <section class="card" id="s1"><h2><span class="num">01</span>氧化數</h2>
        <div class="stats"><div class="stat"><b>+3</b><span>錳的氧化數</span></div></div>
        <ul><li><strong>概念</strong>（<code>oxidation</code>）：說明</li><li>第二點</li></ul>
        <table><tr><th>英文</th><th>中文</th></tr><tr><td>redox</td><td>氧化還原</td></tr></table>
        <aside class="exam"><h3>★ 會考</h3>平衡方程式</aside>
        </section>
        """
        let markdown = NotesMarkdown.fromHTML(html)
        #expect(markdown.contains("# 氧化還原"))
        #expect(markdown.contains("摘要 & 脈絡"))
        #expect(markdown.contains("## 氧化數"))
        #expect(!markdown.contains("01"))
        #expect(!markdown.contains("課堂流程"))
        #expect(markdown.contains("- **+3**：錳的氧化數"))
        #expect(markdown.contains("- **概念**（`oxidation`）：說明\n- 第二點"))
        #expect(markdown.contains("| 英文 | 中文 |\n| --- | --- |\n| redox | 氧化還原 |"))
        #expect(markdown.contains("### ★ 會考"))
        #expect(markdown.contains("平衡方程式"))
        #expect(!markdown.contains("<"))
    }

    @Test func orderedListsAndEntities() {
        let markdown = NotesMarkdown.fromHTML("<ol class=\"steps\"><li>暖身</li><li>講解 &lt;重點&gt;</li></ol><p>a&#39;b&#x4E2D;</p>")
        #expect(markdown == "1. 暖身\n2. 講解 <重點>\n\na'b中")
    }
}
