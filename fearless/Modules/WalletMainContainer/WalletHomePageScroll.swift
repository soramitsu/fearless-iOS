import UIKit

/// The NFT page keeps its view-mode controls between the wallet header and its list. Their two viewports
/// coordinate a drag, while the outer page alone handles a status-bar request. The asset home instead uses
/// its native list as the page (see `WalletHomePageHeader`).
final class WalletHomePageScrollView: UIScrollView, UIGestureRecognizerDelegate, UIScrollViewDelegate {
    /// The list that scrolls inside the page. Its drags also move the page.
    weak var nestedScrollView: UIScrollView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func scrollViewShouldScrollToTop(_: UIScrollView) -> Bool {
        // Reset the inner NFT list first so its scroll coordination does not hold the header off screen.
        if let list = nestedScrollView {
            list.setContentOffset(CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top), animated: false)
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === panGestureRecognizer
            && otherGestureRecognizer === nestedScrollView?.panGestureRecognizer
    }
}

/// Which of the two scroll positions may move. One drag moves both scroll views, so after every move one of them is
/// held where it was.
enum WalletHomeScrollChain {
    struct Offsets: Equatable {
        /// How far the header has scrolled away: 0 shows all of it, `pageMax` none of it.
        var page: CGFloat
        /// How far the list has scrolled from its top; negative while it is pulled down (pull to refresh).
        var list: CGFloat
    }

    enum Move {
        /// The page moved: a drag (on the header or the list) or its deceleration.
        case page
        /// The list moved under a finger or while decelerating.
        case list
        /// The list was scrolled by the app (for example to show a row).
        case listProgrammatically
    }

    private static let tolerance: CGFloat = 0.5

    static func resolve(_ offsets: Offsets, pageMax: CGFloat, moved: Move) -> Offsets {
        var resolved = offsets
        let headerShown = offsets.page < pageMax - tolerance
        switch moved {
        case .page:
            // The list is in its rows: the header waits until the list is back at its top.
            if offsets.list > tolerance, headerShown {
                resolved.page = pageMax
            }
        case .list:
            if offsets.list > tolerance, headerShown {
                // The header is still on screen: the page scrolls, the list stays at its top.
                resolved.list = 0
            } else if offsets.list < -tolerance, offsets.page > tolerance {
                // Pulling down with the header away: the page brings the header back; pull to refresh waits for it.
                resolved.list = 0
            }
        case .listProgrammatically:
            // Rows the app scrolled to are shown: the header makes way.
            if offsets.list > tolerance, headerShown {
                resolved.page = pageMax
            }
        }
        return resolved
    }
}

/// Adds the wallet header to the asset list's native header stack. The stack also moves into the existing
/// empty-state scroller, keeping discovery and the wallet together without a second vertical gesture.
final class WalletHomePageHeader {
    private(set) weak var scrollView: UIScrollView?
    private weak var header: UIView?
    private weak var listLayout: ChainAssetListViewLayout?
    private let container = UIView()
    private var heightConstraint: NSLayoutConstraint?
    private var reservedHeight: CGFloat = 0
    var isAttached: Bool {
        header != nil
    }

    func attach(_ header: UIView, to scrollView: UIScrollView, in listLayout: ChainAssetListViewLayout) {
        self.scrollView = scrollView
        self.header = header
        self.listLayout = listLayout
        let stack = listLayout.headerViewContainer
        stack.insertArrangedSubview(container, at: 0)
        stack.setCustomSpacing(8, after: container)
        container.translatesAutoresizingMaskIntoConstraints = false
        container.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        heightConstraint = container.heightAnchor.constraint(equalToConstant: 0)
        heightConstraint?.isActive = true
        container.addSubview(header)
        header.translatesAutoresizingMaskIntoConstraints = true
    }

    func layoutHeader(foldedAt navigationView: UIView?) {
        guard let scrollView, let header, let listLayout, scrollView.bounds.width > 0 else { return }
        if scrollView === listLayout.tableView, listLayout.tableView.tableHeaderView == nil {
            listLayout.setHeaderView()
        }
        let width = scrollView.bounds.width
        let fullHeight = ceil(header.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height)
        header.frame = CGRect(x: 0, y: 0, width: width, height: fullHeight)
        header.layoutIfNeeded()
        let height = navigationView?.frame.maxY ?? fullHeight
        container.clipsToBounds = navigationView != nil
        guard height + 8 != reservedHeight else { return }
        let previousOffset = scrollView.contentOffset.y
        let top = -scrollView.adjustedContentInset.top
        let wasAtTop = abs(previousOffset - top) < 1
        let wasInRows = previousOffset > top + reservedHeight
        let delta = height + 8 - reservedHeight
        heightConstraint?.constant = height
        reservedHeight = height + 8
        listLayout.invalidateHeaderSize()
        listLayout.layoutIfNeeded()
        if wasAtTop || wasInRows {
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: wasAtTop ? top : previousOffset + delta),
                animated: false
            )
        }
    }

    func detach() {
        let previousOffset = scrollView?.contentOffset.y ?? 0
        heightConstraint?.isActive = false
        heightConstraint = nil
        header?.removeFromSuperview()
        container.removeFromSuperview()
        listLayout?.invalidateHeaderSize()
        listLayout?.layoutIfNeeded()
        if let scrollView {
            let top = -scrollView.adjustedContentInset.top
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: max(top, previousOffset - reservedHeight)),
                animated: false
            )
        }
        reservedHeight = 0
        scrollView = nil
        header = nil
        listLayout = nil
    }
}
