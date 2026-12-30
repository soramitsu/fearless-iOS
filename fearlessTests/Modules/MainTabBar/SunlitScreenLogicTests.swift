@testable import fearless
import enum SSFModels.NetworkConstants
import SSFUtils
import SnapKit
import UIKit
import XCTest

/// The wallet home's sync indicator reads chain socket states through `WalletSyncUpdate`.
final class WalletHomeSyncTests: XCTestCase {
    func testSocketStatesMapToSyncConnections() {
        let limit = NetworkConstants.websocketReconnectAttemptsLimit
        XCTAssertEqual(WalletSyncUpdate.connection(for: .connected), .connected)
        XCTAssertEqual(WalletSyncUpdate.connection(for: .notConnected), .connecting)
        XCTAssertEqual(WalletSyncUpdate.connection(for: .notReachable), .unreachable)
        XCTAssertEqual(WalletSyncUpdate.connection(for: .connecting(attempt: 1)), .connecting)
        XCTAssertEqual(WalletSyncUpdate.connection(for: .waitingReconnection(attempt: limit)), .connecting)
        XCTAssertEqual(WalletSyncUpdate.connection(for: .connecting(attempt: limit + 1)), .unreachable)
        XCTAssertEqual(WalletSyncUpdate.connection(for: .waitingReconnection(attempt: limit + 1)), .unreachable)
    }
}

/// The tab bar's light well: where it shows and where it sits, for both tab bar generations (before iOS 26
/// the app draws the selection; from iOS 26 the system does).
final class TabBarSunlitWellTests: XCTestCase {
    func testWellShowsOnlyWhereTheSystemDrawsNoSelectionAndNeverUnderPolkaswap() {
        for destination in MainTabBarDestination.allCases {
            XCTAssertEqual(
                TabBarSunlitWell.showsWell(selectedIndex: destination.rawValue, systemDrawsSelection: false),
                destination != .polkaswap,
                "\(destination)"
            )
            XCTAssertFalse(TabBarSunlitWell.showsWell(selectedIndex: destination.rawValue, systemDrawsSelection: true))
        }
        if #available(iOS 26.0, *) {
            XCTAssertTrue(TabBarSunlitWell.systemDrawsSelection)
        } else {
            XCTAssertFalse(TabBarSunlitWell.systemDrawsSelection)
        }
    }

    func testWellCentresUnderEachTabOnTheCapsuleMidline() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 83)
        let capsule = TabBarBackgroundView.capsuleFrame(in: bounds, bottomInset: 34)
        let slot = bounds.width / CGFloat(MainTabBarDestination.allCases.count)
        for destination in MainTabBarDestination.allCases {
            let center = TabBarSunlitWell.wellCenter(in: bounds, bottomInset: 34, selectedIndex: destination.rawValue)
            XCTAssertEqual(center.x, slot * (CGFloat(destination.rawValue) + 0.5), accuracy: 0.001)
            XCTAssertEqual(center.y, capsule.midY - 2, accuracy: 0.001)
            let well = CGRect(
                x: center.x - FWTabWellView.size.width / 2,
                y: center.y - FWTabWellView.size.height / 2,
                width: FWTabWellView.size.width,
                height: FWTabWellView.size.height
            )
            XCTAssertTrue(capsule.contains(well), "\(destination): \(well) outside \(capsule)")
        }
    }

    /// iOS 25 and earlier: the well of the first and last tabs never sits on the capsule's rim, on any phone width.
    func testOuterWellsKeepAGapToTheCapsuleRimOnEveryPhoneWidth() {
        for width: CGFloat in [375, 390, 393, 402, 414, 430, 440, 951] {
            let bounds = CGRect(x: 0, y: 0, width: width, height: 83)
            let capsule = TabBarBackgroundView.capsuleFrame(in: bounds, bottomInset: 34)
            let half = FWTabWellView.size.width / 2
            let first = TabBarSunlitWell.wellCenter(in: bounds, bottomInset: 34, selectedIndex: 0)
            let last = TabBarSunlitWell.wellCenter(
                in: bounds, bottomInset: 34, selectedIndex: MainTabBarDestination.allCases.count - 1
            )
            let gap = TabBarBackgroundView.wellGap - 0.001
            XCTAssertGreaterThanOrEqual(first.x - half - capsule.minX, gap, "\(width)")
            XCTAssertGreaterThanOrEqual(capsule.maxX - last.x - half, gap, "\(width)")
            XCTAssertGreaterThanOrEqual(capsule.minX, 0, "\(width)")
            XCTAssertLessThanOrEqual(capsule.maxX, width, "\(width)")
        }
    }
}

/// Finding a tab's item among the system's own views, which carry no accessibility labels unless VoiceOver or another
/// accessibility client runs.
final class TabBarSystemItemTests: XCTestCase {
    private final class Bar: UITabBar {
        var shownItems: [UITabBarItem] = []
        override var items: [UITabBarItem]? {
            get { shownItems }
            set { shownItems = newValue ?? [] }
        }
    }

    private let frames = [
        CGRect(x: 25, y: 4, width: 83, height: 54), CGRect(x: 88, y: 4, width: 83, height: 54),
        CGRect(x: 151, y: 4, width: 91, height: 54)
    ]

    /// A bar whose system capsule draws its items twice, as iOS 26 does, `titles` from left to right.
    private func bar(items: [String?], drawn titles: [String?], rightToLeft: Bool = false) -> UITabBar {
        let bar = Bar(frame: CGRect(x: 0, y: 0, width: 402, height: 83))
        bar.semanticContentAttribute = rightToLeft ? .forceRightToLeft : .forceLeftToRight
        bar.shownItems = items.map { UITabBarItem(title: $0, image: nil, selectedImage: nil) }
        let capsule = UIView(frame: CGRect(x: 21, y: 0, width: 360, height: 62))
        bar.addSubview(capsule)
        for _ in 0 ..< 2 {
            let row = UIView(frame: capsule.bounds)
            capsule.addSubview(row)
            for (title, frame) in zip(titles, frames) {
                let control = UIControl(frame: frame.offsetBy(dx: -21, dy: 0))
                let wrapper = UIView(frame: control.bounds)
                let label = UILabel(frame: CGRect(x: 20, y: 33, width: 40, height: 14))
                label.text = title
                label.accessibilityLabel = nil
                wrapper.addSubview(label)
                control.addSubview(wrapper)
                row.addSubview(control)
            }
        }
        bar.addSubview(TabBarMiddleButton(frame: CGRect(x: 173, y: -28, width: 56, height: 56)))
        return bar
    }

    func testTheItemIsFoundByItsShownTitle() {
        let titles = ["Wallet", "Earn", "Settings"]
        let bar = bar(items: titles, drawn: titles)
        for index in titles.indices {
            XCTAssertEqual(TabBarSunlitWell.systemItemFrame(in: bar, index: index), frames[index], titles[index])
        }
        XCTAssertNil(TabBarSunlitWell.systemItemFrame(in: bar, index: 3))
    }

    /// The system enlarges the item under a finger, just when the tab changes.
    func testATouchedItemKeepsItsRestingFrame() throws {
        let titles = ["Wallet", "Earn", "Settings"]
        let bar = bar(items: titles, drawn: titles)
        for row in try XCTUnwrap(bar.subviews.first { $0.bounds.width == 360 }).subviews {
            row.subviews[1].transform = CGAffineTransform(scaleX: 1.16, y: 1.16)
        }
        for index in titles.indices {
            XCTAssertEqual(TabBarSunlitWell.systemItemFrame(in: bar, index: index), frames[index], titles[index])
        }
    }

    func testRightToLeftMirrorsTheRow() {
        let titles = ["Wallet", "Earn", "Settings"]
        let titled = bar(items: titles, drawn: titles.reversed(), rightToLeft: true)
        // Without a title that settles it, the place in the row does.
        let untitled = bar(items: titles, drawn: [nil, nil, nil], rightToLeft: true)
        let repeated = bar(items: ["Tab", "Tab", "Tab"], drawn: ["Tab", "Tab", "Tab"], rightToLeft: true)
        for index in titles.indices {
            let expected = frames[titles.count - 1 - index]
            XCTAssertEqual(TabBarSunlitWell.systemItemFrame(in: titled, index: index), expected, titles[index])
            XCTAssertEqual(TabBarSunlitWell.systemItemFrame(in: untitled, index: index), expected, titles[index])
            XCTAssertEqual(TabBarSunlitWell.systemItemFrame(in: repeated, index: index), expected, titles[index])
        }
    }

    func testTheRowOrderSettlesMissingAndRepeatedTitles() {
        for drawn: [String?] in [[nil, nil, nil], ["Tab", "Tab", "Tab"]] {
            let bar = bar(items: drawn, drawn: drawn)
            for index in frames.indices {
                XCTAssertEqual(TabBarSunlitWell.systemItemFrame(in: bar, index: index), frames[index], "\(drawn) \(index)")
            }
        }
        // Fewer drawn items than tabs and no matching title: no guess.
        XCTAssertNil(TabBarSunlitWell.systemItemFrame(in: bar(items: ["A", "B", "C", "D"], drawn: ["X", "Y", "Z"]), index: 0))
        XCTAssertNil(TabBarSunlitWell.systemItemFrame(in: Bar(frame: .zero), index: 0))
    }
}

@MainActor
final class WalletHomeActionLayoutTests: XCTestCase {
    func testHomeActionsRemainReadableAndReachableAcrossLocalesAndLiveTextSizes() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        let controller = UIViewController()
        let layout = WalletMainContainerViewLayout()
        layout.sunlit.syncDial.set(.counts(done: 32, failed: 0, total: 36), animated: false)
        controller.view = layout
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        for category: UIContentSizeCategory in [.large, .accessibilityExtraExtraExtraLarge, .large] {
            if #available(iOS 17.0, *) {
                window.traitOverrides.preferredContentSizeCategory = category
            }
            for language in ["en", "ru", "ja", "zh-Hans", "id", "pt-PT", "tr", "vi"] {
                layout.locale = Locale(identifier: language)
                window.layoutIfNeeded()
                layout.layoutIfNeeded()
                try await Task.sleep(nanoseconds: 20_000_000)
                window.layoutIfNeeded()
                let dial = layout.sunlit.syncDial
                XCTAssertGreaterThanOrEqual(dial.bounds.width, 44)
                XCTAssertGreaterThanOrEqual(dial.bounds.height, 44)
                XCTAssertGreaterThan(dial.countLabel.bounds.width, 0)
                XCTAssertGreaterThanOrEqual(dial.frame.minX, layout.sunBadgeView.convert(
                    layout.sunBadgeView.bounds, to: layout.sunlit.heroSurface
                ).maxX)
                for button in layout.sunlit.actionButtons {
                    let measure = UILabel()
                    measure.numberOfLines = 0
                    measure.font = button.titleLabel.font
                    measure.text = button.titleLabel.text
                    let expected = measure.sizeThatFits(CGSize(
                        width: button.titleLabel.bounds.width, height: .greatestFiniteMagnitude
                    ))
                    XCTAssertLessThanOrEqual(
                        expected.height,
                        button.titleLabel.bounds.height + 1,
                        "Complete action caption: \(language), \(category), \(measure.text ?? "")"
                    )
                    XCTAssertGreaterThanOrEqual(button.bounds.width, 44)
                    XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
                    let scroll = layout.headerScrollView
                    scroll.scrollRectToVisible(button.convert(button.bounds, to: scroll), animated: false)
                    layout.layoutIfNeeded()
                    let frame = button.convert(button.bounds, to: layout)
                    let viewport = scroll.convert(scroll.bounds, to: layout)
                    XCTAssertGreaterThanOrEqual(frame.minY, viewport.minY - 1)
                    XCTAssertLessThanOrEqual(frame.maxY, viewport.maxY + 1)
                    let hit = window.hitTest(button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window), with: nil)
                    XCTAssertTrue(hit === button || hit?.isDescendant(of: button) == true)
                }
            }
        }
    }
}

@MainActor
final class PortfolioLensGeometryTests: XCTestCase {
    func testSelectionSurfaceTracksLiveTextSizeWidthAndSelectionChanges() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        let controller = UIViewController()
        window.rootViewController = controller
        let control = PortfolioLensControl()
        control.setTitle("Tokens", forSegmentAt: 0)
        control.setTitle("Networks", forSegmentAt: 1)
        controller.view.addSubview(control)
        control.snp.makeConstraints { make in
            make.top.equalTo(controller.view.safeAreaLayoutGuide).offset(16)
            make.leading.trailing.equalToSuperview().inset(16)
        }
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        let thumb = try XCTUnwrap(control.subviews.compactMap { $0 as? FWNeuView }.first { $0.style == .raised1 })
        let scenarios: [(UIContentSizeCategory, CGFloat)] = [
            (.large, 320), (.accessibilityExtraExtraExtraLarge, 320), (.large, 640), (.large, 320)
        ]
        for (category, width) in scenarios {
            control.selectedSegmentIndex = 1 - control.selectedSegmentIndex
            if #available(iOS 17.0, *) {
                window.traitOverrides.preferredContentSizeCategory = category
            }
            window.frame.size.width = width
            window.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 20_000_000)
            window.layoutIfNeeded()
            let button = control.segmentButtons[control.selectedSegmentIndex]
            let expected = button.convert(button.bounds, to: control)
            XCTAssertGreaterThan(expected.width, 44)
            XCTAssertEqual(thumb.frame.minX, expected.minX, accuracy: 0.5)
            XCTAssertEqual(thumb.frame.minY, expected.minY, accuracy: 0.5)
            XCTAssertEqual(thumb.frame.width, expected.width, accuracy: 0.5)
            XCTAssertEqual(thumb.frame.height, expected.height, accuracy: 0.5)
            XCTAssertTrue(control.bounds.contains(thumb.frame))
        }
    }
}

@MainActor
final class SheetRimMotionBoundaryTests: XCTestCase {
    func testEverySheetRimStaysStillAcrossAttachmentAndResize() throws {
        let sheet = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        FWSheetRim.attach(to: sheet)
        let rim = try XCTUnwrap(sheet.layer.sublayers?.first { $0.name == "fw.sheetRim" })
        XCTAssertEqual(rim.opacity, 1)
        XCTAssertTrue(rim.animationKeys()?.isEmpty ?? true)
        XCTAssertTrue(sheet.bounds.contains(rim.frame))
        rim.add(CABasicAnimation(keyPath: "opacity"), forKey: "stale")
        sheet.frame.size.width = 640
        FWSheetRim.attach(to: sheet)
        FWSheetRim.layout(in: sheet)
        XCTAssertEqual(sheet.layer.sublayers?.filter { $0.name == "fw.sheetRim" }.count, 1)
        XCTAssertEqual(rim.opacity, 1)
        XCTAssertTrue(rim.animationKeys()?.isEmpty ?? true)
        XCTAssertTrue(sheet.bounds.contains(rim.frame))
        XCTAssertGreaterThan(rim.frame.width, 320)
    }
}
