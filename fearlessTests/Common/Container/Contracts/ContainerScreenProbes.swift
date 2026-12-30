import UIKit
@testable import fearless

@MainActor
final class ContainerContentProbe: UIViewController, Containable, Reloadable {
    let observable = ViewModelObserverContainer<ContainableObserver>()
    var preferredContentHeight: CGFloat = 120
    private(set) var contentInsets: UIEdgeInsets = .zero
    private(set) var insetAnimations: [Bool] = []
    private(set) var reloadCount = 0
    private(set) var completedParentAdditions = 0
    private(set) var embeddedAtParentAddition: [Bool] = []
    private(set) weak var completedParent: UIViewController?
    weak var reloadableDelegate: ReloadableDelegate?

    var contentView: UIView { view }

    func setContentInsets(_ contentInsets: UIEdgeInsets, animated: Bool) {
        self.contentInsets = contentInsets
        insetAnimations.append(animated)
    }

    func reload() { reloadCount += 1 }

    func notifyReloadStarted() {
        reloadableDelegate?.didInitiateReload(on: self)
    }

    func changePreferredHeight(to height: CGFloat) {
        let listeners = observable.observers.compactMap(\.observer)
        listeners.forEach { $0.willChangePreferredContentHeight() }
        preferredContentHeight = height
        listeners.forEach { $0.didChangePreferredContentHeight(to: height) }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if let parent = parent {
            completedParentAdditions += 1
            completedParent = parent
            embeddedAtParentAddition.append(view.isDescendant(of: parent.view))
        }
    }
}

@MainActor
final class ContainerPaneProbe: UIViewController, Draggable, Reloadable {
    struct StateChange {
        let state: DraggableState
        let animated: Bool
    }

    struct InsetChange {
        let state: DraggableState
        let insets: UIEdgeInsets
    }

    let scrollingContent = UIScrollView()
    weak var delegate: DraggableDelegate?
    weak var reloadableDelegate: ReloadableDelegate?
    private(set) var stateChanges: [StateChange] = []
    private(set) var insetChanges: [InsetChange] = []
    private(set) var reloadCount = 0
    private(set) var completedParentAdditions = 0
    private(set) var embeddedAtParentAddition: [Bool] = []
    private(set) weak var completedParent: UIViewController?

    var draggableView: UIView { view }
    var scrollPanRecognizer: UIPanGestureRecognizer? { scrollingContent.panGestureRecognizer }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(scrollingContent)
    }

    func set(dragableState: DraggableState, animated: Bool) {
        stateChanges.append(StateChange(state: dragableState, animated: animated))
    }

    func set(contentInsets: UIEdgeInsets, for state: DraggableState) {
        insetChanges.append(InsetChange(state: state, insets: contentInsets))
    }

    func canDrag(from _: DraggableState) -> Bool { true }

    func animate(progress _: Double, from _: DraggableState, to _: DraggableState, finalFrame: CGRect) {
        view.frame = finalFrame
    }

    func request(_ state: DraggableState, animated: Bool) {
        delegate?.wantsTransit(to: state, animating: animated)
    }

    func reload() { reloadCount += 1 }

    func notifyReloadStarted() {
        reloadableDelegate?.didInitiateReload(on: self)
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if let parent = parent {
            completedParentAdditions += 1
            completedParent = parent
            embeddedAtParentAddition.append(view.isDescendant(of: parent.view))
        }
    }
}

@MainActor
final class ContainerPlainContentProbe: NSObject, Containable {
    let contentView = UIView()
    let observable = ViewModelObserverContainer<ContainableObserver>()
    let preferredContentHeight: CGFloat = 120
    private(set) var contentInsets: UIEdgeInsets = .zero

    func setContentInsets(_ contentInsets: UIEdgeInsets, animated _: Bool) {
        self.contentInsets = contentInsets
    }
}

@MainActor
final class ContainerPlainPaneProbe: NSObject, Draggable {
    let draggableView = UIView()
    weak var delegate: DraggableDelegate?
    var scrollPanRecognizer: UIPanGestureRecognizer? { nil }
    private(set) var states: [DraggableState] = []
    private(set) var insets: [UIEdgeInsets] = []

    func set(dragableState: DraggableState, animated _: Bool) { states.append(dragableState) }
    func set(contentInsets: UIEdgeInsets, for _: DraggableState) { insets.append(contentInsets) }
    func canDrag(from _: DraggableState) -> Bool { true }

    func animate(progress _: Double, from _: DraggableState, to _: DraggableState, finalFrame: CGRect) {
        draggableView.frame = finalFrame
    }
}

final class ContainerDashboardOutput: WalletChainAccountDashboardPresenterProtocol {
    var setups = 0
    var onSetup: (() -> Void)?

    func setup() {
        setups += 1
        onSetup?()
    }
}
