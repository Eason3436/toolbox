import SwiftUI
import UIKit

/// 一份文件從選取到確認的流程：跑真正的解析工作，並讓動畫跟著它開始和結束。
///
/// 取消或重來都會換一個 `runID`；舊的工作就算晚一點才回來，也改不了任何狀態。
@MainActor
@Observable
final class DocumentProcessingViewModel {
    typealias Parse = @MainActor (DocumentSource, _ report: DocumentParser.StageReporter) async throws -> DocumentOutcome

    private(set) var state: DocumentProcessingState = .idle
    private(set) var source: DocumentSource?
    private(set) var thumbnail: UIImage?
    private(set) var outcome: DocumentOutcome?
    private(set) var errorText: String?
    private(set) var motion = ScanMotion()
    private(set) var clock = ScanClock()
    /// 收尾動畫播完，可以把結果拿出來了
    private(set) var isSettled = false
    private(set) var runCount = 0

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var thumbnailTask: Task<Void, Never>?
    @ObservationIgnored private var runID = UUID()
    @ObservationIgnored private let parse: Parse

    init(parse: @escaping Parse = DocumentParser.parse) { self.parse = parse }

    var statusText: String { source?.statusText(for: state) ?? "" }

    // MARK: 開始、取消、重試

    func start(_ source: DocumentSource) {
        guard !state.isProcessing, state != .saving else { return }
        if let old = self.source, old.id != source.id {
            old.removeTemporaryCopy()
            thumbnail = nil
        }
        // 換一份文件：從頭來過
        if !state.canMove(to: .preparing) { state = .idle }
        state = .preparing
        self.source = source
        outcome = nil
        errorText = nil
        isSettled = false
        motion = ScanMotion()
        clock = ScanClock()
        runCount += 1
        let id = UUID()
        runID = id
        // 縮圖和解析同時跑：縮圖只影響畫面，不能擋住真正的工作
        if thumbnail == nil {
            thumbnailTask = Task {
                let image = await DocumentThumbnail.load(source)
                guard isCurrent(id) else { return }
                thumbnail = image
            }
        }
        task = Task {
            do {
                let result = try await parse(source) { [weak self] stage in self?.advance(to: stage, run: id) }
                guard isCurrent(id) else { return }
                outcome = result
                move(to: .reviewing)
                motion.finish(at: clock.elapsed(at: .now), ending: result.ending)
            } catch {
                guard isCurrent(id) else { return }
                errorText = error.localizedDescription
                move(to: .failed)
                motion.finish(at: clock.elapsed(at: .now), ending: .document, immediately: true)
            }
        }
    }

    func retry() {
        guard let source, state == .failed || state == .cancelled else { return }
        start(source)
    }

    /// 停止處理並丟掉結果。之後才回來的辨識結果不會被採用
    func cancel() {
        guard state.canMove(to: .cancelled) else { return }
        endRun()
        outcome = nil
        move(to: .cancelled)
        motion.finish(at: clock.elapsed(at: .now), ending: .document, immediately: true)
    }

    /// 離開畫面：停下所有工作，放掉圖片和暫存檔
    func close() {
        endRun()
        if state.canMove(to: .cancelled) { state = .cancelled }
        source?.removeTemporaryCopy()
        source = nil
        thumbnail = nil
        outcome = nil
        clock = ScanClock()
    }

    // MARK: 動畫

    /// 掃描圖準備好、要開始播時呼叫。碼錶從這裡開始算，等圖的時間不會被當成播過了
    func startAnimation() {
        guard clock.elapsed(at: .now) == 0, !clock.isRunning else { return }
        clock.start(at: .now)
    }

    func animationSettled() {
        guard !isSettled else { return }
        isSettled = true
        clock.pause(at: .now)
    }

    /// 進背景時動畫停在原地；辨識工作照常，回來接著播
    func setAnimationPaused(_ paused: Bool) {
        guard !isSettled, clock.elapsed(at: .now) > 0 else { return }
        if paused { clock.pause(at: .now) } else { clock.resume(at: .now) }
    }

    // MARK: 確認

    /// 使用者改了匯入預覽
    func updateBatch(_ change: (inout ImportBatch) -> Void) {
        guard state == .reviewing, case .batch(var batch) = outcome else { return }
        change(&batch)
        outcome = .batch(batch)
    }

    /// 寫入帳本。只有在確認階段的第一次呼叫會執行；連點兩下、取消之後都不會寫
    func save<T>(_ write: () throws -> T) -> T? {
        guard state.canMove(to: .saving) else { return nil }
        move(to: .saving)
        errorText = nil
        do {
            let result = try write()
            move(to: .completed)
            return result
        } catch {
            errorText = "沒有寫入任何資料：\(error.localizedDescription)"
            move(to: .reviewing)
            return nil
        }
    }

    // MARK: 內部

    private func isCurrent(_ id: UUID) -> Bool { id == runID && !Task.isCancelled }

    private func endRun() {
        runID = UUID()
        task?.cancel()
        task = nil
        thumbnailTask?.cancel()
        thumbnailTask = nil
    }

    private func advance(to stage: DocumentProcessingState, run id: UUID) {
        guard isCurrent(id) else { return }
        move(to: stage)
    }

    private func move(to next: DocumentProcessingState) {
        guard state.canMove(to: next) else { return }
        state = next
    }
}
