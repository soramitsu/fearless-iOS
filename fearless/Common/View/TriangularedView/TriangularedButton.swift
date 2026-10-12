import Foundation
import SoraUI
import UIKit
import SnapKit

/**
 *  Subclass of `BackgroundedContentControl` designed to provide button that contains
 *  triangulared background with shadows and content view consisting of title and icon.
 *
 *  Class supports `IBDesignable` protocol to provide appearance via Interface Builder.
 */
@IBDesignable
class TriangularedButton: BackgroundedContentControl {
    private var isLoading: Bool = false
    private(set) var wrappingLabel: UILabel?
    private var wrappingHeight: Constraint?

    /// Keep this control's action/loading/disabled semantics while wrapping its title.
    func configureWrappingTitle(locale: Locale, compatibleWith traits: UITraitCollection) {
        if wrappingLabel == nil {
            let label = UILabel()
            label.numberOfLines = 0
            label.textAlignment = .center
            label.isUserInteractionEnabled = false
            label.isAccessibilityElement = false
            addSubview(label)
            label.snp
                .makeConstraints {
                    $0.edges.equalToSuperview().inset(UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
                }
            wrappingLabel = label
            snp.makeConstraints { wrappingHeight = $0.height.equalTo(56).constraint }
        }
        wrappingLabel?.text = imageWithTitleView?.title
        wrappingLabel?.font = .fw(.labelL, locale: locale, compatibleWith: traits)
        wrappingLabel?.textColor = imageWithTitleView?.titleColor
        imageWithTitleView?.isHidden = true
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        guard let label = wrappingLabel else { return super.intrinsicContentSize }
        let size = label.sizeThatFits(CGSize(width: max(1, bounds.width - 32), height: .greatestFiniteMagnitude))
        return CGSize(width: UIView.noIntrinsicMetric, height: max(56, ceil(size.height) + 28))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let label = wrappingLabel else { return }
        imageWithTitleView?.isHidden = true
        label.isHidden = isLoading
        label.textColor = imageWithTitleView?.titleColor
        let size = label.sizeThatFits(CGSize(width: max(1, bounds.width - 32), height: .greatestFiniteMagnitude))
        wrappingHeight?.update(offset: max(56, ceil(size.height) + 28))
        let width = max(1, bounds.width - 32)
        if label.preferredMaxLayoutWidth != width {
            label.preferredMaxLayoutWidth = width
            invalidateIntrinsicContentSize()
        }
    }

    override var accessibilityLabel: String? {
        get { super.accessibilityLabel ?? imageWithTitleView?.title }
        set { super.accessibilityLabel = newValue }
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get {
            var traits = super.accessibilityTraits.union(.button)
            if !isEnabled || isLoading || !isUserInteractionEnabled {
                traits.insert(.notEnabled)
            }
            return traits
        }
        set { super.accessibilityTraits = newValue }
    }

    override func accessibilityActivate() -> Bool {
        guard isEnabled, !isLoading, isUserInteractionEnabled, !isHidden else { return false }
        sendActions(for: .touchUpInside)
        return true
    }

    /// Returns content view that consists of title and icon
    public var imageWithTitleView: ImageWithTitleView? {
        contentView as? ImageWithTitleView
    }

    /// Returns backround view with cut corners
    var triangularedView: TriangularedView? {
        backgroundView as? TriangularedView
    }

    lazy var activityIndicator: UIActivityIndicatorView = {
        if #available(iOS 13, *) {
            return UIActivityIndicatorView(style: .medium)
        }

        return UIActivityIndicatorView(style: .medium)
    }()

    // MARK: Overriden initializers

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        configure()
    }

    override open func prepareForInterfaceBuilder() {
        super.prepareForInterfaceBuilder()

        configure()
    }

    /**
         Creates and setups content and background views. This method **must not** be called
         directly but can be overriden by subclass.
     */
    open func configure() {
        backgroundColor = UIColor.clear
        isAccessibilityElement = true

        if backgroundView == nil {
            backgroundView = TriangularedView()
            backgroundView?.isUserInteractionEnabled = false
        }

        if contentView == nil {
            contentView = ImageWithTitleView()
            contentView?.isUserInteractionEnabled = false
        }

        addSubview(activityIndicator)
        activityIndicator.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.centerY.equalToSuperview()
        }
    }

    func set(enabled: Bool, changeStyle: Bool = true) {
        isEnabled = enabled

        if changeStyle, !isLoading {
            if isEnabled { applyEnabledStyle() } else { applyDisabledStyle() }
        }
    }

    func set(loading: Bool) {
        isLoading = loading
        imageWithTitleView?.isHidden = loading || wrappingLabel != nil
        wrappingLabel?.isHidden = loading
        isUserInteractionEnabled = !loading

        if loading {
            activityIndicator.startAnimating()
            applyDisabledStyle()
        } else {
            activityIndicator.stopAnimating()
            set(enabled: isEnabled, changeStyle: false)
        }
    }
}
