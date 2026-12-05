import AVKit
import Core
import SwiftUI
import UIKit

/// 播放畫面要提供的功能（AVPlayer 與之後的 mpv 各自實作）
@MainActor
protocol PlayerScreen: UIViewController {
    /// 使用者關掉播放畫面
    var onDismiss: (() -> Void)? { get set }
    /// 長按（true 開始、false 放開）
    var onLongPress: ((Bool) -> Void)? { get set }
    /// 點兩下（true 右邊快轉、false 左邊倒轉）
    var onDoubleTap: ((Bool) -> Void)? { get set }
    /// 在音軌選單選了第幾條
    var onSelectAudio: ((Int) -> Void)? { get set }
    /// 音軌清單與正在播的那條（兩條以上才有音軌鍵）
    func setAudioTracks(_ tracks: [AudioTrackInfo], selected: Int?)
    func showError(_ message: String)
    /// 「下一集」倒數；completion(true) 表示要播
    func showNextUp(title: String, seconds: Int, completion: @escaping (Bool) -> Void)
    /// 外掛字幕（nil 是清掉）
    func showSubtitles(_ track: SubtitleTrack?, style: SubtitleStyle)
    /// 長按加速的提示（nil 是收起來）
    func showSpeedIndicator(_ rate: Float?)
    func showSkipIndicator(forward: Bool, seconds: Int)
    /// 載入畫面（nil 是馬上收起來）
    func showLoading(_ loading: PlayerLoading?)
    /// 載入進度；`.playing` 會填滿後淡出
    func setLoadingStage(_ stage: LoadingStage)
}

/// 全螢幕呈現的 AVPlayerViewController：原生關閉鍵、子母畫面、AirPlay、字幕與音軌選單、HDR／杜比視界輸出。
final class DrivePlayerViewController: AVPlayerViewController, PlayerScreen, UIGestureRecognizerDelegate {
    var onDismiss: (() -> Void)?
    var onLongPress: ((Bool) -> Void)?
    var onDoubleTap: ((Bool) -> Void)?
    var onSelectAudio: ((Int) -> Void)?
    private let audioButton = AudioMenuButton()
    private var audioTracks: [AudioTrackInfo] = []
    private var audioMenuOpen = false
    private var audioButtonShown = false
    private var chromeWatcher: Task<Void, Never>?
    /// 在畫面裡找到過系統的控制鍵（找不到的系統版本改成只在暫停時顯示音軌鍵）
    private var chromeDetected = false
    private var nextUpCard: NextUpCard?
    private let subtitleView = SubtitleOverlayView()
    private let speedPill = PillLabel()
    private let skipPill = PillLabel()
    private var subtitleObserver: Any?
    private var hidePillTask: Task<Void, Never>?
    private let loadingModel = PlayerLoadingModel()
    private var loadingHost: UIHostingController<PlayerLoadingView>?
    private lazy var doubleTap: UITapGestureRecognizer = {
        let g = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        g.numberOfTapsRequired = 2
        g.delegate = self
        return g
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        modalPresentationStyle = .fullScreen

        if let overlay = contentOverlayView {
            subtitleView.translatesAutoresizingMaskIntoConstraints = false
            overlay.addSubview(subtitleView)
            NSLayoutConstraint.activate([
                subtitleView.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
                subtitleView.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
                subtitleView.topAnchor.constraint(equalTo: overlay.topAnchor),
                subtitleView.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
            ])
        }

        for pill in [speedPill, skipPill] {
            pill.translatesAutoresizingMaskIntoConstraints = false
            pill.alpha = 0
            view.addSubview(pill)
        }
        NSLayoutConstraint.activate([
            speedPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            speedPill.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 56),
            skipPill.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            skipPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            skipPill.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32),
        ])

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.4
        longPress.delegate = self
        longPress.cancelsTouchesInView = false
        view.addGestureRecognizer(longPress)
        doubleTap.cancelsTouchesInView = false
        view.addGestureRecognizer(doubleTap)

        audioButton.translatesAutoresizingMaskIntoConstraints = false
        audioButton.alpha = 0
        audioButton.isHidden = true
        audioButton.onMenuVisible = { [weak self] open in
            guard let self else { return }
            self.audioMenuOpen = open
            self.syncAudioButton()
        }
        view.addSubview(audioButton)
        NSLayoutConstraint.activate([
            audioButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            audioButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 64),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 系統播放器自己的「點兩下縮放」要等我們的快轉手勢失敗才觸發（只在左右兩側搶）
        for g in Self.allGestures(in: view) where g !== doubleTap {
            if let tap = g as? UITapGestureRecognizer, tap.numberOfTapsRequired >= 2 {
                tap.require(toFail: doubleTap)
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            nextUpCard?.cancel()
            chromeWatcher?.cancel()
            chromeWatcher = nil
            removeSubtitleObserver()
            onDismiss?()
        }
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }

    // MARK: - 手勢

    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began: onLongPress?(true)
        case .ended, .cancelled, .failed: onLongPress?(false)
        default: break
        }
    }

    @objc private func handleDoubleTap(_ g: UITapGestureRecognizer) {
        let x = g.location(in: view).x
        onDoubleTap?(x > view.bounds.midX)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === doubleTap else { return true }
        // 中間三分之一留給系統（縮放）
        let x = g.location(in: view).x
        let third = view.bounds.width / 3
        return x < third || x > third * 2
    }

    private static func allGestures(in view: UIView) -> [UIGestureRecognizer] {
        (view.gestureRecognizers ?? []) + view.subviews.flatMap { allGestures(in: $0) }
    }

    // MARK: - 音軌

    func setAudioTracks(_ tracks: [AudioTrackInfo], selected: Int?) {
        audioTracks = tracks
        guard tracks.count > 1 else {
            audioButton.menu = nil
            chromeWatcher?.cancel()
            chromeWatcher = nil
            setAudioButtonVisible(false)
            return
        }
        startChromeWatcher()
        let actions = tracks.indices.map { i in
            UIAction(title: AudioTrackLabel.full(tracks[i]),
                     attributes: tracks[i].playable ? [] : .disabled,
                     state: i == selected ? .on : .off) { [weak self] _ in
                self?.chooseAudio(i)
            }
        }
        audioButton.menu = UIMenu(title: "音軌", options: .singleSelection, children: actions)
    }

    private func chooseAudio(_ index: Int) {
        guard audioTracks.indices.contains(index) else { return }
        if Prefs.bool(Prefs.haptics) { UISelectionFeedbackGenerator().selectionChanged() }
        onSelectAudio?(index)
        showToast(symbol: "waveform", text: AudioTrackLabel.full(audioTracks[index]), for: .milliseconds(1400))
    }

    /// 音軌鍵跟著系統的控制列：控制列出現才出現，收起來就跟著收（系統沒有公開控制列的狀態，
    /// 所以定時看畫面上有沒有看得到的系統控制鍵）
    private func startChromeWatcher() {
        guard chromeWatcher == nil else { return }
        chromeWatcher = Task { [weak self] in
            while !Task.isCancelled {
                self?.syncAudioButton()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func syncAudioButton() {
        guard audioTracks.count > 1, !loadingModel.visible, showsPlaybackControls else {
            setAudioButtonVisible(false)
            return
        }
        if audioMenuOpen {
            setAudioButtonVisible(true)
            return
        }
        let chrome = systemControlsVisible()
        if chrome { chromeDetected = true }
        // 找不到控制鍵的系統版本：暫停時（控制列一定在）才顯示
        setAudioButtonVisible(chromeDetected ? chrome : player?.timeControlStatus == .paused)
    }

    /// 系統播放器的按鍵（關閉、播放、子母畫面…）有沒有哪一顆現在看得到
    private func systemControlsVisible() -> Bool {
        let own: [UIView?] = [audioButton, speedPill, skipPill, loadingHost?.view, contentOverlayView, nextUpCard?.view]
        func search(_ parent: UIView, alpha: CGFloat) -> Bool {
            for sub in parent.subviews where !own.contains(where: { $0 === sub }) {
                guard !sub.isHidden else { continue }
                let a = alpha * sub.alpha
                guard a > 0.05 else { continue }
                if sub is UIControl, sub.window != nil,
                   (20...140).contains(sub.bounds.width), (20...140).contains(sub.bounds.height) {
                    return true
                }
                if search(sub, alpha: a) { return true }
            }
            return false
        }
        return search(view, alpha: 1)
    }

    private func setAudioButtonVisible(_ visible: Bool) {
        guard visible != audioButtonShown else { return }
        audioButtonShown = visible
        if visible { audioButton.isHidden = false }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.audioButton.alpha = visible ? 1 : 0
        } completion: { _ in
            if !self.audioButtonShown { self.audioButton.isHidden = true }
        }
    }

    // MARK: - 提示

    func showSpeedIndicator(_ rate: Float?) {
        if let rate {
            speedPill.text = "\(rate.formatted(.number.precision(.fractionLength(0...1))))× 快轉中"
            speedPill.symbol = "forward.fill"
        }
        UIView.animate(withDuration: 0.2) { self.speedPill.alpha = rate == nil ? 0 : 1 }
    }

    func showSkipIndicator(forward: Bool, seconds: Int) {
        showToast(symbol: forward ? "goforward" : "gobackward", text: "\(seconds) 秒", for: .milliseconds(700))
    }

    /// 畫面中間的膠囊提示，過一下自己消失
    private func showToast(symbol: String, text: String, for duration: Duration) {
        skipPill.symbol = symbol
        skipPill.text = text
        hidePillTask?.cancel()
        UIView.animate(withDuration: 0.15) { self.skipPill.alpha = 1 }
        hidePillTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            UIView.animate(withDuration: 0.25) { self.skipPill.alpha = 0 }
        }
    }

    // MARK: - 外掛字幕

    func showSubtitles(_ track: SubtitleTrack?, style: SubtitleStyle) {
        removeSubtitleObserver()
        subtitleView.style = style
        subtitleView.text = nil
        guard let track, let player else { return }
        subtitleObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.subtitleView.text = track.text(at: time.seconds)
            }
        }
    }

    private func removeSubtitleObserver() {
        if let observer = subtitleObserver { player?.removeTimeObserver(observer) }
        subtitleObserver = nil
    }

    func showError(_ message: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: "無法播放", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "關閉", style: .cancel) { [weak self] _ in
            self?.dismiss(animated: true)
        })
        present(alert, animated: true)
    }

    // MARK: - 載入畫面

    func showLoading(_ loading: PlayerLoading?) {
        guard let loading else {
            hideLoading(animated: false)
            return
        }
        installLoadingIfNeeded()
        loadingModel.info = loading
        loadingModel.reset()
        loadingModel.visible = true
        loadingHost?.view.isHidden = false
        // 載入時藏起系統的控制列（它的轉圈會疊在 logo 上），載入畫面自己有關閉鍵
        showsPlaybackControls = false
    }

    func setLoadingStage(_ stage: LoadingStage) {
        guard loadingModel.visible else { return }
        loadingModel.set(stage)
        if stage == .playing { hideLoading(animated: true) }
    }

    private func hideLoading(animated: Bool) {
        guard loadingModel.visible else { return }
        let finish = { [weak self] in
            guard let self, !self.loadingModel.visible else { return }
            self.loadingHost?.view.isHidden = true
            self.showsPlaybackControls = true
        }
        if animated {
            // logo 先填滿，接著淡出
            withAnimation(.easeOut(duration: 0.35).delay(0.25)) {
                loadingModel.visible = false
            } completion: {
                finish()
            }
        } else {
            loadingModel.visible = false
            finish()
        }
    }

    private func installLoadingIfNeeded() {
        guard loadingHost == nil else { return }
        loadViewIfNeeded()
        let host = UIHostingController(rootView: PlayerLoadingView(model: loadingModel) { [weak self] in
            self?.dismiss(animated: true)
        })
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        loadingHost = host
    }

    func showNextUp(title: String, seconds: Int, completion: @escaping (Bool) -> Void) {
        nextUpCard?.cancel()
        let card = NextUpCard(title: title, seconds: seconds) { [weak self] accepted in
            self?.nextUpCard = nil
            completion(accepted)
        }
        nextUpCard = card
        card.install(in: view)
    }
}

/// 播放畫面右上角的音軌鍵：點了直接開選單
private final class AudioMenuButton: UIButton {
    /// 選單打開／關掉
    var onMenuVisible: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        var config: UIButton.Configuration
        if #available(iOS 26.0, *) {
            config = .glass()
        } else {
            config = .gray()
            config.baseForegroundColor = .white
            config.background.visualEffect = UIBlurEffect(style: .systemThinMaterialDark)
        }
        config.image = UIImage(systemName: "waveform")
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 11, bottom: 11, trailing: 11)
        configuration = config
        showsMenuAsPrimaryAction = true
        accessibilityLabel = "音軌"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                         animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        onMenuVisible?(true)
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         willEndFor configuration: UIContextMenuConfiguration,
                                         animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        onMenuVisible?(false)
    }
}

/// 畫在影片上的外掛字幕：底部置中，字體大小跟著畫面高度
private final class SubtitleOverlayView: UIView {
    private let label = UILabel()
    var style = SubtitleStyle.current() { didSet { render() } }
    var text: String? { didSet { if text != oldValue { render() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.9),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        render()
    }

    private func render() {
        guard let text, !text.isEmpty else {
            label.attributedText = nil
            return
        }
        let size = max(16, min(bounds.width, bounds.height) * 0.055) * style.scale
        var font = UIFont.systemFont(ofSize: size, weight: style.bold ? .bold : .semibold)
        if style.italic, let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: descriptor, size: size)
        }
        let shadow = NSShadow()
        shadow.shadowColor = style.edgeColor.withAlphaComponent(0.8)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = .zero
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: style.color,
            .strokeColor: style.edgeColor,
            .strokeWidth: -3.0,
            .shadow: shadow,
            .paragraphStyle: paragraph,
        ])
    }
}

/// 播放畫面上的小膠囊提示（「2× 快轉中」「10 秒」）
private final class PillLabel: UIVisualEffectView {
    private let icon = UIImageView()
    private let label = UILabel()

    var text: String? {
        get { label.text }
        set { label.text = newValue }
    }

    var symbol: String? {
        didSet { icon.image = symbol.flatMap { UIImage(systemName: $0) } }
    }

    init() {
        super.init(effect: UIBlurEffect(style: .systemThinMaterialDark))
        isUserInteractionEnabled = false
        layer.cornerRadius = 20
        clipsToBounds = true
        icon.tintColor = .white
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .medium)
        label.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        label.textColor = .white
        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.spacing = 6
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}

/// 右下角的「下一集」卡片，倒數結束自動播放
@MainActor
private final class NextUpCard {
    private let container = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterialDark))
    var view: UIView { container }
    private let playButton = UIButton(configuration: .filled())
    private var countdown: Task<Void, Never>?
    private var remaining: Int
    private let completion: (Bool) -> Void
    private var done = false

    init(title: String, seconds: Int, completion: @escaping (Bool) -> Void) {
        remaining = seconds
        self.completion = completion

        let caption = UILabel()
        caption.text = "下一集"
        caption.font = .preferredFont(forTextStyle: .caption1)
        caption.textColor = .secondaryLabel
        let name = UILabel()
        name.text = title
        name.font = .preferredFont(forTextStyle: .headline)
        name.textColor = .label
        name.numberOfLines = 2

        var cancelConfig = UIButton.Configuration.gray()
        cancelConfig.title = "取消"
        let cancelButton = UIButton(configuration: cancelConfig)
        cancelButton.addAction(UIAction { [weak self] _ in self?.finish(false) }, for: .primaryActionTriggered)
        playButton.addAction(UIAction { [weak self] _ in self?.finish(true) }, for: .primaryActionTriggered)

        let buttons = UIStackView(arrangedSubviews: [cancelButton, playButton])
        buttons.spacing = 8
        buttons.distribution = .fillEqually
        let stack = UIStackView(arrangedSubviews: [caption, name, buttons])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.contentView.addSubview(stack)
        container.layer.cornerRadius = 16
        container.clipsToBounds = true
        container.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: container.contentView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: container.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.contentView.bottomAnchor, constant: -12),
        ])
        updateTitle()
    }

    func install(in view: UIView) {
        view.addSubview(container)
        NSLayoutConstraint.activate([
            container.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            container.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -80),
            container.widthAnchor.constraint(equalToConstant: 280),
        ])
        container.alpha = 0
        UIView.animate(withDuration: 0.25) { self.container.alpha = 1 }
        countdown = Task { [weak self] in
            while let self, self.remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self.remaining -= 1
                self.updateTitle()
            }
            self?.finish(true)
        }
    }

    func cancel() {
        guard !done else { return }
        done = true
        countdown?.cancel()
        container.removeFromSuperview()
    }

    private func updateTitle() {
        playButton.configuration?.title = "立即播放（\(remaining)）"
    }

    private func finish(_ accepted: Bool) {
        guard !done else { return }
        done = true
        countdown?.cancel()
        UIView.animate(withDuration: 0.2, animations: { self.container.alpha = 0 }) { _ in
            self.container.removeFromSuperview()
        }
        completion(accepted)
    }
}
