import XCTest
@testable import fearless
import Cuckoo
import SSFModels
import SoraFoundation

class StoriesTests: XCTestCase {
    func testSetup() {
        // given
        let view = MockStoriesViewProtocol()
        let wireframe = MockStoriesWireframeProtocol()

        let locale = LocalizationManager.shared.selectedLocale
        let model = StoriesFactory().createModel(for: StakingType.relaychain)!.value(for: locale)
        
        let interactor = StoriesInteractor(model: model)
        let selectedIndex = 2

        let storiesViewModelFactory = StoriesViewModelFactory()
        
        let presenter = StoriesPresenter(selectedStoryIndex: selectedIndex,
                                         viewModelFactory: storiesViewModelFactory)

        presenter.view = view
        presenter.interactor = interactor
        presenter.wireframe = wireframe
        interactor.presenter = presenter

        // when

        let viewModelExpectation = XCTestExpectation()

        stub(view) { stub in
            when(stub.didRecieve(viewModel: any([SlideViewModel].self), startingFrom: any(StaringIndex.self))).then { (viewModel: [SlideViewModel], starting) in
                XCTAssertEqual(viewModel[starting.index].content, model.stories[selectedIndex].slides[starting.index].description)
                viewModelExpectation.fulfill()
            }
        }

        interactor.setup()

        // then

        wait(for: [viewModelExpectation], timeout: Constants.defaultExpectationDuration)
    }
}

import SoraUI
import UIKit

@MainActor
final class StoriesScreenContractTests: XCTestCase {
    private var controller: StoriesViewController!
    private var presenter: StoriesContractPresenter!
    private var window: UIWindow!
    private var animationsWereEnabled = true

    override func setUpWithError() throws {
        animationsWereEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        presenter = StoriesContractPresenter()
        controller = StoriesViewController(nib: R.nib.storiesViewController)
        controller.presenter = presenter
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "en"))
        controller.loadViewIfNeeded()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        controller.view.frame = window.bounds
        controller.didRecieve(viewModel: Self.slides, startingFrom: .first)
        // Let UIKit deliver the one real appearance; attaching a view to a
        // window and manually invoking appearance duplicates viewWillAppear.
        window.rootViewController = controller
        window.isHidden = false
        controller.view.layoutIfNeeded()
        // UIKit completes root-window appearance on the run loop. Wait for the
        // real progress layer animation before delivering pause/resume gestures.
        let appearance = XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in
            guard let segment = self?.controller.progressBar.stackView.arrangedSubviews.first as? ProgressView else {
                return false
            }
            return segment.progress == 1 && segment.layer.sublayers?.first?.animation(forKey: "path") != nil
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [appearance], timeout: 2), .completed)
        XCTAssertEqual(presenter.events, ["setup"], "Initial appearance must not navigate or close the story")
        presenter.events.removeAll()
    }

    override func tearDown() {
        controller.progressBar.pause()
        controller.progressBar.stop()
        window.isHidden = true
        window.rootViewController = nil
        controller.view.removeFromSuperview()
        controller = nil
        presenter = nil
        window = nil
        UIView.setAnimationsEnabled(animationsWereEnabled)
        super.tearDown()
    }

    private static var slides: [SlideViewModel] {
        [SlideViewModel(title: "Staking", content: "Earn rewards"),
         SlideViewModel(title: "Unbonding", content: "Wait before redeeming"),
         SlideViewModel(title: "Risks", content: nil)]
    }

    private func deliver(_ name: String, _ gesture: UIGestureRecognizer) {
        let selector = NSSelectorFromString(name + "WithGesture:")
        XCTAssertTrue(controller.responds(to: selector), "The native gesture callback must exist")
        guard controller.responds(to: selector) else { return }
        controller.perform(selector, with: gesture)
    }

    private func tap(x: CGFloat) {
        let gesture = StoriesLocationGesture()
        gesture.point = CGPoint(x: x, y: 300)
        deliver("didRecieveTapGesture", gesture)
    }

    private func pan(dx: CGFloat, dy: CGFloat, terminal: UIGestureRecognizer.State = .ended) {
        let gesture = StoriesLocationGesture()
        gesture.point = CGPoint(x: 200, y: 200)
        gesture.simulatedState = .began
        deliver("didRecievePanGesture", gesture)
        gesture.point = CGPoint(x: 200 + dx, y: 200 + dy)
        gesture.simulatedState = .changed
        deliver("didRecievePanGesture", gesture)
        gesture.simulatedState = terminal
        deliver("didRecievePanGesture", gesture)
    }

    func testNibBindsFirstSlideAndProgressSegments() {
        XCTAssertEqual(controller.titleLabel.text, "Staking")
        XCTAssertEqual(controller.contentLabel.text, "Earn rewards")
        XCTAssertEqual(controller.progressBar.stackView.arrangedSubviews.count, 3)
        XCTAssertEqual(controller.progressBar.currentIndex, 0)
    }

    func testNewSlideUpdatesContentAndProgressTogether() {
        controller.didRecieve(newSlideIndex: 1)
        XCTAssertEqual(controller.titleLabel.text, "Unbonding")
        XCTAssertEqual(controller.contentLabel.text, "Wait before redeeming")
        XCTAssertEqual(controller.progressBar.currentIndex, 1)
    }

    func testSlideWithoutContentClearsPriorText() {
        controller.didRecieve(newSlideIndex: 2)
        XCTAssertEqual(controller.titleLabel.text, "Risks")
        XCTAssertNil(controller.contentLabel.text)
    }

    func testReturningToPreviousStoryBindsItsLastSlide() {
        let previous = [StorySlide(description: "a", urlString: nil), StorySlide(description: "b", urlString: nil)]
        controller.didRecieve(viewModel: Array(Self.slides.prefix(2)), startingFrom: .last(array: previous))
        XCTAssertEqual(controller.titleLabel.text, "Unbonding")
        XCTAssertEqual(controller.progressBar.currentIndex, 1)
        XCTAssertEqual(controller.numberOfSegments(), 2)
    }

    func testRebindingStoryReplacesOldProgressSegments() {
        controller.didRecieve(viewModel: [Self.slides[2]], startingFrom: .first)
        XCTAssertEqual(controller.titleLabel.text, "Risks")
        XCTAssertEqual(controller.progressBar.stackView.arrangedSubviews.count, 1)
        XCTAssertEqual(controller.progressBar.currentIndex, 0)
    }

    func testFirstAppearanceRequestsPresenterSetup() {
        XCTAssertEqual(presenter.setups, 1)
        XCTAssertTrue(presenter.events.isEmpty)
    }

    func testReturningAfterDisappearanceDoesNotRepeatSetupOrAdvance() {
        controller.viewDidDisappear(false)
        controller.viewWillAppear(false)
        controller.viewDidAppear(false)
        XCTAssertEqual(presenter.setups, 1)
        XCTAssertTrue(presenter.events.isEmpty)
    }

    func testCloseActionRoutesOnce() {
        controller.closeButtonTouched()
        XCTAssertEqual(presenter.events, ["close"])
    }

    func testLearnMoreButtonRetainsItsNibAction() {
        controller.learnMoreButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.events, ["web"])
    }

    func testAnimationCompletionRequestsExactlyOneNextSlide() {
        controller.didFinishSegmentAnimation()
        XCTAssertEqual(presenter.events, ["next-slide"])
    }

    func testNativeGestureRecognizersAreInstalledAndTapDoesNotCancelButtons() throws {
        let gestures = try XCTUnwrap(controller.view.gestureRecognizers)
        XCTAssertEqual(gestures.filter { $0 is UIPanGestureRecognizer }.count, 1)
        let hold = try XCTUnwrap(gestures.compactMap { $0 as? UILongPressGestureRecognizer }.first)
        XCTAssertEqual(hold.minimumPressDuration, 0.2)
        let tap = try XCTUnwrap(gestures.compactMap { $0 as? UITapGestureRecognizer }.first)
        XCTAssertFalse(tap.cancelsTouchesInView)
        XCTAssertEqual(tap.numberOfTapsRequired, 1)
        XCTAssertTrue(tap.delegate === controller)
    }

    func testLeftTapRequestsPreviousSlide() {
        tap(x: 50); XCTAssertEqual(presenter.events, ["previous-slide"])
    }

    func testCenterTapRequestsPreviousSlide() {
        tap(x: 200); XCTAssertEqual(presenter.events, ["previous-slide"])
    }

    func testRightTapRequestsNextSlide() {
        tap(x: 201); XCTAssertEqual(presenter.events, ["next-slide"])
    }

    func testTapWithoutWindowDoesNotNavigate() {
        controller.view.removeFromSuperview()
        tap(x: 201)
        XCTAssertTrue(presenter.events.isEmpty)
    }

    func testRightSwipeOpensPreviousStoryAtFirstSlide() {
        pan(dx: 151, dy: 0)
        XCTAssertEqual(presenter.events, ["previous-story:0"])
    }

    func testLeftSwipeOpensNextStory() {
        pan(dx: -151, dy: 0); XCTAssertEqual(presenter.events, ["next-story"])
    }

    func testHorizontalThresholdIsStrict() {
        pan(dx: 150, dy: 0)
        pan(dx: -150, dy: 0)
        XCTAssertTrue(presenter.events.isEmpty)
    }

    func testDownwardSwipeClosesStory() {
        pan(dx: 0, dy: 151); XCTAssertEqual(presenter.events, ["close"])
    }

    func testShortDownwardSwipeRestoresOriginalPosition() {
        pan(dx: 0, dy: 150)
        XCTAssertTrue(presenter.events.isEmpty)
        XCTAssertEqual(controller.view.frame.origin, .zero)
    }

    func testUpwardSwipeNeitherClosesNorMovesStory() {
        pan(dx: 0, dy: -200)
        XCTAssertTrue(presenter.events.isEmpty)
        XCTAssertEqual(controller.view.frame.origin, .zero)
    }

    func testCancelledRightSwipeDoesNotChangeStory() {
        pan(dx: 200, dy: 0, terminal: .cancelled)
        XCTAssertTrue(presenter.events.isEmpty)
        XCTAssertEqual(controller.view.frame.origin, .zero)
    }

    func testCancelledLeftSwipeDoesNotChangeStory() {
        pan(dx: -200, dy: 0, terminal: .cancelled)
        XCTAssertTrue(presenter.events.isEmpty)
    }

    func testCancelledDownwardSwipeRestoresScreenWithoutClosing() {
        pan(dx: 0, dy: 200, terminal: .cancelled)
        XCTAssertTrue(presenter.events.isEmpty)
        XCTAssertEqual(controller.view.frame.origin, .zero)
    }

    func testNewGestureDoesNotReusePreviousVerticalDirection() {
        pan(dx: 0, dy: 50)
        pan(dx: -200, dy: 0)
        XCTAssertEqual(presenter.events, ["next-story"])
    }

    func testLongPressPauseAndReleaseDoNotAdvanceSlide() throws {
        let segment = try XCTUnwrap(controller.progressBar.stackView.arrangedSubviews.first as? ProgressView)
        let layer = try XCTUnwrap(segment.layer.sublayers?.last)
        XCTAssertEqual(layer.speed, 1)
        let hold = StoriesHoldGesture()
        hold.simulatedState = .began
        deliver("didRecieveLongPressGesture", hold)
        XCTAssertEqual(layer.speed, 0)
        hold.simulatedState = .ended
        deliver("didRecieveLongPressGesture", hold)
        XCTAssertEqual(layer.speed, 1)
        XCTAssertEqual(layer.timeOffset, 0)
        XCTAssertTrue(presenter.events.isEmpty)
    }

    func testCancelledLongPressResumesWithoutAdvancing() throws {
        let segment = try XCTUnwrap(controller.progressBar.stackView.arrangedSubviews.first as? ProgressView)
        let layer = try XCTUnwrap(segment.layer.sublayers?.last)
        XCTAssertEqual(layer.speed, 1)
        let hold = StoriesHoldGesture()
        hold.simulatedState = .began
        deliver("didRecieveLongPressGesture", hold)
        XCTAssertEqual(layer.speed, 0)
        hold.simulatedState = .cancelled
        deliver("didRecieveLongPressGesture", hold)
        XCTAssertEqual(layer.speed, 1)
        XCTAssertEqual(layer.timeOffset, 0)
        XCTAssertTrue(presenter.events.isEmpty)
    }

    func testLearnMoreTouchIsExcludedFromSlideNavigation() {
        let touch = StoriesTargetTouch()
        touch.target = controller.learnMoreButton
        XCTAssertFalse(controller.gestureRecognizer(UITapGestureRecognizer(), shouldReceive: touch))
    }

    func testLearnMoreDescendantTouchIsExcludedFromSlideNavigation() {
        let label = UILabel()
        controller.learnMoreButton.addSubview(label)
        let touch = StoriesTargetTouch(); touch.target = label
        XCTAssertFalse(controller.gestureRecognizer(UITapGestureRecognizer(), shouldReceive: touch))
    }

    func testContentTouchRemainsAvailableForSlideNavigation() {
        let touch = StoriesTargetTouch(); touch.target = controller.contentLabel
        XCTAssertTrue(controller.gestureRecognizer(UITapGestureRecognizer(), shouldReceive: touch))
    }

    func testLocalizationKeepsLearnMoreActionVisible() {
        controller.applyLocalization()
        XCTAssertEqual(controller.learnMoreButton.imageWithTitleView?.title,
                       R.string.localizable.commonLearnMore(preferredLanguages: ["en"]))
        XCTAssertEqual(controller.segmentDuration(), 5)
    }
}

final class StoriesContractPresenter: StoriesPresenterProtocol {
    var events: [String] = []
    var setups = 0
    func setup() {
        setups += 1
        events.append("setup")
    }

    func activateClose() {
        events.append("close")
    }

    func activateWeb() {
        events.append("web")
    }

    func proceedToNextStory() {
        events.append("next-story")
    }

    func proceedToPreviousStory(startingFrom slide: StaringIndex) {
        events.append("previous-story:\(slide.index)")
    }

    func proceedToNextSlide() {
        events.append("next-slide")
    }

    func proceedToPreviousSlide() {
        events.append("previous-slide")
    }
}

final class StoriesLocationGesture: UITapGestureRecognizer {
    var point = CGPoint.zero
    var simulatedState = UIGestureRecognizer.State.possible
    override var state: UIGestureRecognizer.State {
        get { simulatedState }
        set { simulatedState = newValue }
    }

    override func location(in _: UIView?) -> CGPoint {
        point
    }

    override func location(ofTouch _: Int, in _: UIView?) -> CGPoint {
        point
    }
}

final class StoriesHoldGesture: UILongPressGestureRecognizer {
    var simulatedState = UIGestureRecognizer.State.possible
    override var state: UIGestureRecognizer.State {
        get { simulatedState }
        set { simulatedState = newValue }
    }
}

final class StoriesTargetTouch: UITouch {
    weak var target: UIView?
    override var view: UIView? {
        target
    }
}

@MainActor
final class StoriesPresenterContractTests: XCTestCase {
    private var presenter: StoriesPresenter!
    private var view: StoriesContractView!
    private var router: StoriesContractRouter!
    private var input: StoriesContractInput!
    private let model = StoriesModel(stories: [
        Story(icon: "A", title: "Rewards", slides: [
            StorySlide(description: "first", urlString: "https://example.test/first"),
            StorySlide(description: "second", urlString: "https://example.test/second"),
        ]),
        Story(icon: "B", title: "Unbond", slides: [
            StorySlide(description: "third", urlString: nil),
            StorySlide(description: "fourth", urlString: "https://example.test/fourth"),
            StorySlide(description: "last", urlString: "https://example.test/last"),
        ]),
    ])

    override func setUp() {
        super.setUp()
        view = StoriesContractView(); router = StoriesContractRouter(); input = StoriesContractInput()
        presenter = StoriesPresenter(selectedStoryIndex: 0, viewModelFactory: StoriesViewModelFactory())
        presenter.view = view; presenter.wireframe = router; presenter.interactor = input
    }

    override func tearDown() {
        presenter = nil; view = nil; router = nil; input = nil
        super.tearDown()
    }

    func testSetupRequestsInteractorOnce() {
        presenter.setup(); XCTAssertEqual(input.setups, 1)
    }

    func testReceivedModelUsesRealFactoryAndStartsAtFirstSlide() {
        presenter.didReceive(storiesModel: model)
        XCTAssertEqual(view.stories.last?.map(\.title), ["A Rewards", "A Rewards"])
        XCTAssertEqual(view.stories.last?.map(\.content), ["first", "second"])
        XCTAssertEqual(view.starts, [0])
    }

    func testNextSlidePublishesNewIndexWithinStory() {
        presenter.didReceive(storiesModel: model); presenter.proceedToNextSlide()
        XCTAssertEqual(view.slideIndices, [1]); XCTAssertEqual(view.stories.count, 1)
    }

    func testNextAtLastSlidePublishesNextStoryAtFirstSlide() {
        presenter.didReceive(storiesModel: model)
        presenter.proceedToNextSlide(); presenter.proceedToNextSlide()
        XCTAssertEqual(view.stories.last?.map(\.content), ["third", "fourth", "last"])
        XCTAssertEqual(view.starts, [0, 0]); XCTAssertEqual(router.closes, 0)
    }

    func testPreviousWithinStoryPublishesPreviousIndex() {
        presenter.didReceive(storiesModel: model)
        presenter.proceedToNextSlide(); presenter.proceedToPreviousSlide()
        XCTAssertEqual(view.slideIndices, [1, 0]); XCTAssertEqual(router.closes, 0)
    }

    func testPreviousAtFirstSlideOpensPriorStoryAtItsLastSlide() {
        presenter.didReceive(storiesModel: model)
        presenter.proceedToNextStory(); presenter.proceedToPreviousSlide()
        XCTAssertEqual(view.stories.last?.map(\.content), ["first", "second"])
        XCTAssertEqual(view.starts, [0, 0, 1])
        presenter.activateWeb()
        XCTAssertEqual(router.urls.map(\.absoluteString), ["https://example.test/second"])
    }

    func testPreviousAtFirstStoryClosesWithoutPublishingNegativeIndex() {
        presenter.didReceive(storiesModel: model); presenter.proceedToPreviousSlide()
        XCTAssertEqual(router.closes, 1); XCTAssertEqual(view.starts, [0]); XCTAssertTrue(view.slideIndices.isEmpty)
    }

    func testNextPastFinalStoryClosesWithoutPublishingAnotherStory() {
        presenter.didReceive(storiesModel: model)
        presenter.proceedToNextStory(); presenter.proceedToNextStory()
        XCTAssertEqual(router.closes, 1); XCTAssertEqual(view.stories.count, 2)
    }

    func testLearnMoreRoutesExactCurrentSlideURLAndScreen() {
        presenter.didReceive(storiesModel: model); presenter.activateWeb()
        XCTAssertEqual(router.urls.map(\.absoluteString), ["https://example.test/first"])
        XCTAssertTrue(router.webOwner === view)
    }

    func testLearnMoreWithoutURLDoesNotOpenBrowser() {
        presenter.didReceive(storiesModel: model); presenter.proceedToNextStory(); presenter.activateWeb()
        XCTAssertTrue(router.urls.isEmpty)
    }

    func testLearnMoreBeforeModelDoesNotOpenBrowser() {
        presenter.activateWeb(); XCTAssertTrue(router.urls.isEmpty)
    }

    func testLearnMoreAfterViewDetachesDoesNotOpenBrowser() {
        presenter.didReceive(storiesModel: model); presenter.view = nil; presenter.activateWeb()
        XCTAssertTrue(router.urls.isEmpty)
    }

    func testNavigationBeforeModelDoesNotPublishOrClose() {
        presenter.proceedToNextSlide(); presenter.proceedToPreviousSlide(); presenter.proceedToNextStory()
        presenter.proceedToPreviousStory(startingFrom: .first)
        XCTAssertTrue(view.stories.isEmpty); XCTAssertTrue(view.slideIndices.isEmpty); XCTAssertEqual(router.closes, 0)
    }

    func testReplacingModelResetsSelectedSlideBeforeOpeningURL() {
        presenter.didReceive(storiesModel: model); presenter.proceedToNextSlide()
        presenter.didReceive(storiesModel: model); presenter.activateWeb()
        XCTAssertEqual(router.urls.map(\.absoluteString), ["https://example.test/first"])
        XCTAssertEqual(view.starts, [0, 0])
    }

    func testRealInteractorPublishesItsRetainedModelThroughPresenter() {
        let interactor = StoriesInteractor(model: model); interactor.presenter = presenter
        presenter.interactor = interactor; presenter.setup()
        XCTAssertEqual(view.stories.last?.map(\.content), ["first", "second"])
    }

    func testPresenterDoesNotRetainItsScreen() {
        weak var weakView = view
        view = nil
        XCTAssertNil(weakView); XCTAssertNil(presenter.view)
    }
}

final class StoriesContractView: UIViewController, StoriesViewProtocol {
    var stories: [[SlideViewModel]] = []
    var starts: [Int] = []
    var slideIndices: [Int] = []
    func didRecieve(viewModel: [SlideViewModel], startingFrom slide: StaringIndex) {
        stories.append(viewModel); starts.append(slide.index)
    }

    func didRecieve(newSlideIndex index: Int) {
        slideIndices.append(index)
    }

    func applyLocalization() {}
}

final class StoriesContractRouter: StoriesWireframeProtocol {
    var closes = 0
    var urls: [URL] = []
    weak var webOwner: ControllerBackedProtocol?
    func close(view _: StoriesViewProtocol?) {
        closes += 1
    }

    func showWeb(url: URL, from view: ControllerBackedProtocol, style _: WebPresentableStyle) {
        urls.append(url); webOwner = view
    }
}

final class StoriesContractInput: StoriesInteractorInputProtocol {
    var setups = 0
    func setup() {
        setups += 1
    }
}

@MainActor
final class StoriesProgressContractTests: XCTestCase {
    private var bar: StoriesProgressBar!
    private var source: StoriesProgressContractSource!
    private var observer: StoriesProgressContractObserver!

    override func setUp() {
        super.setUp()
        source = StoriesProgressContractSource(); observer = StoriesProgressContractObserver()
        bar = StoriesProgressBar(frame: CGRect(x: 0, y: 0, width: 300, height: 10))
        bar.dataSource = source; bar.delegate = observer; bar.redrawSegments(startingPosition: 0)
    }

    override func tearDown() {
        bar.pause(); bar.stop(); bar = nil; source = nil; observer = nil
        super.tearDown()
    }

    private var segments: [ProgressView] {
        bar.stackView.arrangedSubviews.compactMap { $0 as? ProgressView }
    }

    func testRedrawAtLaterSlideCompletesOnlyPriorSegments() {
        bar.redrawSegments(startingPosition: 2)
        XCTAssertEqual(segments.map(\.progress), [1, 1, 0]); XCTAssertEqual(bar.currentIndex, 2)
    }

    func testMovingForwardMarksPreviousSegmentComplete() {
        bar.setCurrentSegment(newIndex: 1)
        XCTAssertEqual(segments.map(\.progress), [1, 0, 0]); XCTAssertEqual(bar.currentIndex, 1)
    }

    func testMovingBackResetsBothCurrentAndDestinationProgress() {
        bar.redrawSegments(startingPosition: 2); bar.setCurrentSegment(newIndex: 1)
        XCTAssertEqual(segments.map(\.progress), [1, 0, 0]); XCTAssertEqual(bar.currentIndex, 1)
    }

    func testOutOfRangeForwardIndexLeavesCurrentSegmentUnchanged() {
        bar.setCurrentSegment(newIndex: 99)
        XCTAssertEqual(bar.currentIndex, 0); XCTAssertEqual(segments.map(\.progress), [0, 0, 0])
    }

    func testRedrawReplacesSegmentsInsteadOfAccumulatingSubviews() {
        source.count = 2; bar.redrawSegments(startingPosition: 0)
        XCTAssertEqual(segments.count, 2); XCTAssertEqual(bar.stackView.subviews.count, 2)
    }

    func testSegmentAnimationUsesDataSourceDuration() {
        source.duration = 9; bar.redrawSegments(startingPosition: 0)
        XCTAssertEqual(segments.map(\.animationDuration), [9, 9, 9])
    }

    func testRepeatedLayoutDoesNotAccumulateHeightConstraints() {
        for _ in 0 ..< 5 {
            bar.layoutSubviews()
        }
        bar.stackView.layoutIfNeeded()
        for segment in segments {
            // UIKit adds a priority-25 ambiguity-suppression height for fitting.
            let heights = segment.constraints.filter {
                $0.isActive && $0.firstAttribute == .height && $0.secondItem == nil &&
                    $0.priority.rawValue > UILayoutPriority.fittingSizeLevel.rawValue
            }
            XCTAssertEqual(heights.count, 1, "Active height constraints: \(segment.constraints)")
            XCTAssertEqual(heights.first?.constant, 2)
            XCTAssertEqual(segment.bounds.height, 2, accuracy: 0.01)
        }
    }

    func testStoppingAnActiveTimerDoesNotFinishStory() {
        bar.start(); bar.stop(); XCTAssertEqual(observer.finishes, 0)
    }

    func testRestartingAnActiveTimerDoesNotFinishStory() {
        bar.start(); bar.start(); XCTAssertEqual(observer.finishes, 0)
    }

    func testPauseAndResumeDoNotFinishStory() {
        bar.start(); bar.pause(); bar.resume(); XCTAssertEqual(observer.finishes, 0)
    }

    func testTimerCompletionCallbackNotifiesOnce() {
        bar.start(); bar.didStop(with: 0); bar.pause()
        XCTAssertEqual(observer.finishes, 1)
    }

    func testStartingNewSegmentAfterPauseActuallyAnimatesItsProgress() throws {
        bar.start(); bar.pause()
        bar.setCurrentSegment(newIndex: 1); bar.start()
        XCTAssertEqual(bar.currentIndex, 1)
        XCTAssertEqual(segments[1].progress, 1)
        let layer = try XCTUnwrap(segments[1].layer.sublayers?.last)
        XCTAssertEqual(layer.speed, 1)
        let animation = try XCTUnwrap(layer.animation(forKey: "path"))
        XCTAssertEqual(animation.duration, source.duration)
        XCTAssertEqual(observer.finishes, 0)
    }

    func testStoppedPausedTimerCannotResumeItsDiscardedAnimation() throws {
        bar.start(); bar.pause(); bar.stop(); bar.resume()
        let layer = try XCTUnwrap(segments[0].layer.sublayers?.last)
        XCTAssertNil(layer.animation(forKey: "path"))
        XCTAssertEqual(observer.finishes, 0)
    }

    func testNonpositiveOrNonfiniteDurationRetainsSafeDefault() {
        for duration: TimeInterval in [0, -1, .nan, .infinity] {
            source.duration = duration; bar.redrawSegments(startingPosition: 0)
            XCTAssertEqual(segments.map(\.animationDuration), [5, 5, 5])
        }
    }

    func testPaddingUpdatesNativeStackSpacing() {
        bar.padding = 7; XCTAssertEqual(bar.padding, 7); XCTAssertEqual(bar.stackView.spacing, 7)
    }
}

final class StoriesProgressContractSource: StoriesProgressBarDataSource {
    var count = 3
    var duration: TimeInterval = 5
    func numberOfSegments() -> Int {
        count
    }

    func segmentDuration() -> TimeInterval {
        duration
    }
}

final class StoriesProgressContractObserver: StoriesProgressBarDelegate {
    var finishes = 0
    func didFinishSegmentAnimation() {
        finishes += 1
    }
}
