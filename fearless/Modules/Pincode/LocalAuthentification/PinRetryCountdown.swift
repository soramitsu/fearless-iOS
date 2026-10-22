import SoraUI
import UIKit

/// Shows how long PIN entry stays paused after repeated wrong PINs and pauses
/// the digit and backspace keys until then. The biometric key stays usable.
final class PinRetryCountdown {
    private weak var label: UILabel?
    private weak var numpad: NumpadView?
    private let sinceBoot: () -> TimeInterval
    private var deadline: TimeInterval?
    private var shownSeconds: Int?
    private var timer: Timer?

    var locale = Locale.current {
        didSet {
            shownSeconds = nil
            refresh()
        }
    }

    /// Called when the message appears, changes or hides, so the owner can update its layout.
    var onChange: (() -> Void)?

    var isActive: Bool { deadline != nil }

    init(
        label: UILabel,
        numpad: NumpadView?,
        sinceBoot: @escaping () -> TimeInterval = PinAttemptClock.system.sinceBoot
    ) {
        self.label = label
        self.numpad = numpad
        self.sinceBoot = sinceBoot
        label.isHidden = true
    }

    deinit {
        timer?.invalidate()
    }

    func start(remaining: TimeInterval) {
        guard remaining > 0 else {
            stop()
            return
        }
        let wasActive = isActive
        deadline = sinceBoot() + remaining
        shownSeconds = nil
        setEntryKeysEnabled(false)
        refresh()
        if !wasActive, isActive, let announcement = label?.accessibilityLabel {
            UIAccessibility.post(notification: .announcement, argument: announcement)
        }
        guard isActive, timer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        guard let deadline else { return }
        let remaining = deadline - sinceBoot()
        guard remaining > 0 else {
            stop()
            return
        }
        let seconds = Int(remaining.rounded(.up))
        guard seconds != shownSeconds, let label else { return }
        shownSeconds = seconds
        let languages = locale.rLanguages
        label.text = R.string.localizable.pincodeRetryDelay(
            Self.format(seconds: seconds, style: .positional, locale: locale),
            preferredLanguages: languages
        )
        label.accessibilityLabel = R.string.localizable.pincodeRetryDelay(
            Self.format(seconds: seconds, style: .full, locale: locale),
            preferredLanguages: languages
        )
        label.isHidden = false
        onChange?()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        let wasActive = isActive
        deadline = nil
        shownSeconds = nil
        setEntryKeysEnabled(true)
        label?.isHidden = true
        label?.text = nil
        label?.accessibilityLabel = nil
        if wasActive { onChange?() }
    }

    static func format(seconds: Int, style: DateComponentsFormatter.UnitsStyle, locale: Locale) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = style
        formatter.allowedUnits = [.minute, .second]
        formatter.zeroFormattingBehavior = style == .positional ? .pad : .dropAll
        return formatter.string(from: TimeInterval(seconds)) ?? String(seconds)
    }

    private func setEntryKeysEnabled(_ enabled: Bool) {
        guard let numpad else { return }
        for key in numpad.subviews.compactMap({ $0 as? RoundedButton }) where Self.isEntryKey(key, of: numpad) {
            key.isEnabled = enabled
        }
    }

    /// Digit and backspace keys. The accessory key starts biometric authentication.
    private static func isEntryKey(_ key: RoundedButton, of numpad: NumpadView) -> Bool {
        if let title = key.imageWithTitleView?.title, !title.isEmpty { return true }
        guard let backspace = numpad.backspaceIcon else { return false }
        return key.imageWithTitleView?.iconImage === backspace
    }
}
