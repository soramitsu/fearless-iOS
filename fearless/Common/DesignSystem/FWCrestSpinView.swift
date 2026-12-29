import AVFoundation
import SnapKit
import UIKit

/// The Yatagarasu crest as a slab of glass, turning once every 1.9 seconds: the first screen's mark. It carries the
/// look and the timing of the spinning glass eagle that opened the app before the 2026-11-10 brand.
///
/// - The footage has an alpha channel, so it sits on any page. `scripts/brand/render-crest-spin.py` renders it from the
///   master crest.
/// - The loop is muted and has no audio track, so it never touches the audio session. It plays only while the view is
///   in a window and visible, the app is not in the background and motion is allowed; otherwise it pauses.
/// - Reduce Motion (and the app's Reduced effects) show the still alone: the loop's first frame.
final class FWCrestSpinView: UIView {
    struct Media {
        let loop: URL?
        let still: URL?

        static var bundled: Media {
            let bundle = Bundle(for: FWCrestSpinView.self)
            return Media(
                loop: bundle.url(forResource: "crest-spin", withExtension: "mov"),
                still: bundle.url(forResource: "crest-spin-still", withExtension: "png")
            )
        }
    }

    /// The share of the page's width the square footage takes. The crest fills 94 % of it.
    static let widthFraction: CGFloat = 0.66
    /// The footage never grows past this, so it stays a mark on a tablet.
    static let maximumWidth: CGFloat = 300

    let stillView = UIImageView()
    let loopLayer = AVPlayerLayer()

    private let media: Media
    private let effects: FWEffects
    private let lifecycle: NotificationCenter
    private var observations: [NSObjectProtocol] = []
    private var readiness: NSKeyValueObservation?
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var inBackground: Bool

    /// Whether the loop is set up and asked to play (it may still be loading its first frame).
    var isSpinning: Bool {
        guard let player else { return false }
        return player.rate != 0 || player.timeControlStatus != .paused
    }

    /// Whether motion settings keep the crest still.
    var showsStillOnly: Bool {
        FWMotionPolicy.current(effects: effects).isRestricted || media.loop == nil
    }

    init(media: Media = .bundled, effects: FWEffects = .shared, lifecycle: NotificationCenter = .default) {
        self.media = media
        self.effects = effects
        self.lifecycle = lifecycle
        inBackground = UIApplication.shared.applicationState == .background
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "Fearless"
        accessibilityTraits = .image
        stillView.image = media.still.flatMap { UIImage(contentsOfFile: $0.path) }
        stillView.contentMode = .scaleAspectFit
        // The still's own pixel size must never size the mark; the page constraints do.
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            stillView.setContentHuggingPriority(.fittingSizeLevel, for: axis)
            stillView.setContentCompressionResistancePriority(.fittingSizeLevel, for: axis)
        }
        addSubview(stillView)
        stillView.snp.makeConstraints { $0.edges.equalToSuperview() }
        loopLayer.videoGravity = .resizeAspect
        // Without an alpha pixel format the layer paints the transparent footage on black.
        loopLayer.pixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        layer.addSublayer(loopLayer)
        snp.makeConstraints { $0.height.equalTo(snp.width) }
        // The footage is transparent, so the still leaves once the loop has a frame to show in its place.
        readiness = loopLayer.observe(\.isReadyForDisplay) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateStill() }
        }
        observeChanges()
    }

    private func observeChanges() {
        let effectsChange = effects.notificationCenter.addObserver(
            forName: FWEffects.didChange, object: effects, queue: .main
        ) { [weak self] _ in self?.updatePlayback() }
        let background = lifecycle.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.inBackground = true
            self?.updatePlayback()
        }
        let foreground = lifecycle.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.inBackground = false
            self?.updatePlayback()
        }
        observations = [effectsChange, background, foreground]
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        observations.forEach { effects.notificationCenter.removeObserver($0); lifecycle.removeObserver($0) }
        readiness?.invalidate()
        looper?.disableLooping()
        player?.pause()
    }

    /// Centres the mark in `room`, the clear part of the page above its text: 66 % of the page's width, up to
    /// `maximumWidth`, and smaller when the room is short.
    func makePageConstraints(_ make: ConstraintMaker, in room: UILayoutGuide, page: UIView) {
        make.center.equalTo(room)
        make.height.lessThanOrEqualTo(room)
        make.width.lessThanOrEqualTo(Self.maximumWidth)
        make.width.equalTo(page).multipliedBy(Self.widthFraction).priority(.high)
    }

    /// The mark's centre in `page`, for the page's `layoutSubviews`. It lays out each view between the two, outermost
    /// first: from inside a layout pass, `layoutIfNeeded` on iOS 27 places only the next level down.
    func laidOutCenter(in page: UIView) -> CGPoint {
        var containers: [UIView] = []
        var container = superview
        while let current = container, current !== page {
            containers.append(current)
            container = current.superview
        }
        containers.reversed().forEach { $0.layoutIfNeeded() }
        return convert(CGPoint(x: bounds.midX, y: bounds.midY), to: page)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        loopLayer.frame = bounds
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updatePlayback()
    }

    override var isHidden: Bool {
        didSet { updatePlayback() }
    }

    // MARK: - The loop

    private func updatePlayback() {
        if showsStillOnly {
            looper?.disableLooping()
            looper = nil
            player?.pause()
            player = nil
            loopLayer.player = nil
        } else if window != nil, !isHidden, !inBackground {
            if player == nil, let url = media.loop {
                let queue = AVQueuePlayer()
                queue.isMuted = true
                queue.preventsDisplaySleepDuringVideoPlayback = false
                queue.allowsExternalPlayback = false
                looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
                player = queue
                loopLayer.player = queue
            }
            player?.play()
        } else {
            player?.pause()
        }
        updateStill()
    }

    private func updateStill() {
        stillView.isHidden = loopLayer.player != nil && loopLayer.isReadyForDisplay
    }
}
