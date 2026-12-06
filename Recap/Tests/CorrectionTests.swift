import Testing
import Foundation
@testable import Recap

/// Claude 逐句校正：回傳驗證、分批、版本、資料相容
struct CorrectionParseTests {
    private let originals = ["1": "今天講膜正三價的離子", "2": "碳心電池的電壓是一點五伏特", "3": "好"]

    @Test func acceptsCompleteReply() throws {
        let json = """
        {"segments":[{"id":"1","text":"今天講錳正三價的離子","review":false},
        {"id":"2","text":"碳鋅電池的電壓是 1.5 伏特","review":false},{"id":"3","text":"好。","review":true}]}
        """
        let result = try TranscriptCorrector.parse(json, originals: originals)
        #expect(result["1"]?.text == "今天講錳正三價的離子")
        #expect(result["2"]?.text == "碳鋅電池的電壓是 1.5 伏特")
        #expect(result["3"]?.review == true)
    }

    @Test func rejectsMissingSegment() {
        let json = #"{"segments":[{"id":"1","text":"今天講錳正三價的離子","review":false}]}"#
        #expect(throws: CorrectionError.self) { try TranscriptCorrector.parse(json, originals: originals) }
    }

    @Test func rejectsUnknownAndDuplicateIDs() {
        let unknown = #"{"segments":[{"id":"1","text":"a","review":false},{"id":"2","text":"b","review":false},{"id":"3","text":"c","review":false},{"id":"9","text":"d","review":false}]}"#
        #expect(throws: CorrectionError.self) { try TranscriptCorrector.parse(unknown, originals: originals) }
        let duplicate = #"{"segments":[{"id":"1","text":"a","review":false},{"id":"1","text":"a","review":false},{"id":"2","text":"b","review":false},{"id":"3","text":"c","review":false}]}"#
        #expect(throws: CorrectionError.self) { try TranscriptCorrector.parse(duplicate, originals: originals) }
    }

    @Test func noiseCanBeClearedButNotEverything() throws {
        // 一段雜訊清成空字串可以
        let one = #"{"segments":[{"id":"1","text":"","review":false},{"id":"2","text":"碳鋅電池","review":false},{"id":"3","text":"好。","review":false}]}"#
        let result = try TranscriptCorrector.parse(one, originals: originals)
        #expect(result["1"]?.text == "")
        #expect(result["1"]?.review == false)
        // 一批大部分都被清空：不採用
        let many = Dictionary(uniqueKeysWithValues: (1...6).map { ("\($0)", "第\($0)句有內容的話") })
        let cleared = #"{"segments":[{"id":"1","text":"","review":false},{"id":"2","text":"","review":false},{"id":"3","text":"","review":false},{"id":"4","text":"","review":false},{"id":"5","text":"","review":false},{"id":"6","text":"第6句有內容的話。","review":false}]}"#
        #expect(throws: CorrectionError.self) { try TranscriptCorrector.parse(cleared, originals: many) }
        #expect(throws: CorrectionError.self) { try TranscriptCorrector.parse("對不起，我無法…", originals: originals) }
    }

    @Test func shorterIsFineButAddingIsNot() {
        let original = "老師說下禮拜三要考第三章的氧化還原，記得帶計算機"
        // 刪贅字變短：接受
        let cleaned = TranscriptCorrector.accept(original: "那個那個，老師說，嗯，下禮拜三要考", corrected: "老師說下禮拜三要考。", review: false)
        #expect(cleaned.text == "老師說下禮拜三要考。")
        // 加了一大段沒說過的：保留原文、標待核對
        let padded = TranscriptCorrector.accept(original: original, corrected: original + "，氧化還原是指電子轉移的反應，常見於電池與金屬腐蝕，考試很常出。", review: false)
        #expect(padded.text == original)
        #expect(padded.review)
        let normal = TranscriptCorrector.accept(original: original, corrected: "老師說下禮拜三要考第三章的氧化還原，記得帶計算機。", review: false)
        #expect(normal.text.hasSuffix("。"))
        #expect(!normal.review)
        let newline = TranscriptCorrector.accept(original: original, corrected: "老師說下禮拜三\n要考第三章的氧化還原，記得帶計算機", review: false)
        #expect(!newline.text.contains("\n"))
    }
}

struct CorrectionBatchTests {
    @Test func batchesCoverEverySegmentOnce() {
        let units = (0..<300).map { CorrectionUnit(id: "\($0)", text: "第\($0)句：老師正在講化學反應的平衡常數與溫度的關係。") }
        let batches = TranscriptCorrector.batches(units, budget: 400)
        #expect(batches.count > 1)
        #expect(batches.first?.lowerBound == 0)
        #expect(batches.last?.upperBound == units.count)
        for (a, b) in zip(batches, batches.dropFirst()) { #expect(a.upperBound == b.lowerBound) }
    }

    @Test func promptUsesShortLocalIDs() {
        let units = (0..<10).map { CorrectionUnit(id: UUID().uuidString, text: "句子\($0)") }
        let made = TranscriptCorrector.prompt(units: units, range: 3..<6, context: "", vocabulary: [], reference: nil)
        #expect(made.ids.count == 3)
        #expect(Set(made.ids.values) == Set(units[3..<6].map(\.id)))
        #expect(made.ids["1"] == units[3].id)
    }

    @Test func revisionChangesWithText() {
        let a = TranscriptCorrector.revision([("0", "你好"), ("1", "世界")])
        #expect(a == TranscriptCorrector.revision([("0", "你好"), ("1", "世界")]))
        #expect(a != TranscriptCorrector.revision([("0", "你好"), ("1", "世界！")]))
        #expect(a != TranscriptCorrector.revision([("1", "你好"), ("0", "世界")]))
    }
}

struct CorrectionModelTests {
    @Test func segmentCorrectedLinesNeedMatchingRevision() {
        var segment = Segment(start: .now, end: .now.addingTimeInterval(300), voicedSeconds: 200, status: .transcribed, transcript: "膜正三價\n碳心電池")
        segment.correctedTranscript = "錳正三價\n碳鋅電池"
        segment.correction = CorrectionInfo(state: .done, revision: segment.transcriptRevision)
        #expect(segment.correctedLines == ["錳正三價", "碳鋅電池"])
        // 雜訊那行清成空行：行數不變，摘要用的文字拿掉空行
        segment.correctedTranscript = "錳正三價\n"
        #expect(segment.correctedLines == ["錳正三價", ""])
        #expect(segment.bestTranscript == "錳正三價")
        #expect(segment.correction?.usesOldRules == true)
        // 原文改了（重新辨識）：舊的校正不算數
        segment.transcript = "膜正三價\n碳心電池\n下課"
        #expect(segment.correctedLines == nil)
    }

    @Test func failedRetryKeepsPreviousResult() {
        let done = CorrectionInfo(state: .done, revision: "r1", reviewIDs: ["2"])
        var retry = CorrectionInfo.queued(after: done)
        #expect(retry.state == .queued)
        #expect(retry.previousDone == true)
        #expect(retry.revision == "r1")
        retry.state = .failed
        #expect(CorrectionInfo.queued(after: retry).previousDone == true)
        #expect(CorrectionInfo.queued(after: nil).previousDone == false)
    }

    @Test func lectureUsesCorrectedTextWhenAvailable() {
        var lecture = Lecture(start: .now, sourceLocale: "zh-TW", targetLanguage: "zh-Hant")
        lecture.lines = [LiveLine(offset: 0, source: "碳心電池"), LiveLine(offset: 5, source: "下課")]
        lecture.refinedTranscript = "舊的合併稿"
        #expect(lecture.bestTranscript == "舊的合併稿")
        lecture.lines[0].corrected = "碳鋅電池"
        #expect(lecture.bestTranscript == "碳鋅電池\n下課")
        #expect(lecture.sourceText == "碳心電池\n下課")
        // 整句雜訊被清掉：校正版拿掉，原文還在
        lecture.lines[1].corrected = ""
        #expect(lecture.lines[1].isCleared)
        #expect(lecture.bestTranscript == "碳鋅電池")
        #expect(lecture.sourceText == "碳心電池\n下課")
    }

    @Test func legacyJSONStillDecodes() throws {
        // 1.6.0 存的課堂與段落：沒有 correction、part、name 等新欄位
        let lecture = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","start":800000000,"end":800003600,"sourceLocale":"zh-TW","targetLanguage":"zh-Hant",
        "audioParts":[{"file":"2026-12-01/a.m4a","start":800000000,"end":800003600}],
        "lines":[{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","offset":3,"source":"大家好","translation":""}],
        "summary":{"title":"t","overview":"o","keyPoints":[],"terms":[],"todos":["交作業"],"generatedAt":800003700}}
        """
        let decoded = try JSONDecoder().decode(Lecture.self, from: Data(lecture.utf8))
        #expect(decoded.correction == nil)
        #expect(decoded.lines[0].text == "大家好")
        #expect(decoded.audioParts[0].name == nil)
        #expect(decoded.summary?.todos == ["交作業"])
        #expect(decoded.summary?.incomplete == nil)

        let segment = """
        {"id":"8F9619FF-8B86-D011-B42D-00C04FC964FF","start":800000000,"end":800000300,"voicedSeconds":120,"status":"summarized",
        "transcript":"原文","correctedTranscript":"舊的校正","points":[],"todos":[]}
        """
        let old = try JSONDecoder().decode(Segment.self, from: Data(segment.utf8))
        #expect(old.correction == nil)
        #expect(old.bestTranscript == "舊的校正")
        #expect(old.correctedLines == nil)
    }
}

/// 一堂課多個音檔
struct MultiFileLectureTests {
    private func lecture(durations: [TimeInterval]) -> Lecture {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var lecture = Lecture(start: start, end: nil, sourceLocale: "zh-TW", targetLanguage: "zh-Hant")
        let slots = AudioImporter.layout(start: start, durations: durations)
        lecture.audioParts = slots.enumerated().map { AudioPart(file: "f\($0.offset).m4a", start: $0.element.start, end: $0.element.end) }
        lecture.end = slots.last?.end
        return lecture
    }

    @Test func partsAreBackToBack() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let slots = AudioImporter.layout(start: start, durations: [1800, 600, 90])
        #expect(slots.map { $0.start.timeIntervalSince(start) } == [0, 1800, 2400])
        #expect(slots.last?.end.timeIntervalSince(start) == 2490)
    }

    @Test func cumulativeTimelineMapsToFile() {
        // A 30 分鐘、B 的 00:10 ＝ 整堂課的 30:10
        let lecture = lecture(durations: [1800, 600])
        let hit = lecture.locate(1810)
        #expect(hit?.index == 1)
        #expect(hit?.local == 10)
        #expect(lecture.locate(5)?.index == 0)
        #expect(lecture.locate(99_999)?.index == 1)
        #expect(lecture.base(of: lecture.orderedParts[1]) == 1800)
    }

    @Test func playerLocateMatchesLecture() {
        let items = [LecturePlayerModel.Item(url: URL(filePath: "/a"), base: 0, duration: 1800, title: "A"),
                     LecturePlayerModel.Item(url: URL(filePath: "/b"), base: 1800, duration: 600, title: "B")]
        let hit = LecturePlayerModel.locate(1810, in: items)
        #expect(hit?.index == 1)
        #expect(hit?.local == 10)
    }

    @Test func transcriptionStateIsPerFile() {
        var lecture = lecture(durations: [600, 600])
        lecture.recordOnly = true
        #expect(lecture.needsTranscription)
        #expect(!lecture.needsSummary)
        lecture.audioParts[0].transcribed = true
        lecture.audioParts[1].error = "找不到音檔"
        // 失敗的檔案等使用者重試，不擋住整理；但會標成不完整
        #expect(!lecture.needsTranscription)
        #expect(lecture.failedParts.count == 1)
        lecture.lines = [LiveLine(offset: 3, source: "第一個檔案", part: "f0.m4a")]
        #expect(lecture.needsSummary)
    }
}
