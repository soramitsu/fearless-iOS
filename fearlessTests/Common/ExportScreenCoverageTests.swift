import SoraUI
import UIKit
import XCTest
@testable import fearless

final class ExportScreenCoverageTests: XCTestCase {
    private let words = (1 ... 12).map { "sample\($0)" }

    func testSetupAndAppearanceCallPresenterExactlyOncePerLifecycleEvent() throws {
        let fixture = try ExportScreenFixture()
        fixture.view.loadViewIfNeeded()
        fixture.view.viewWillAppear(false)
        XCTAssertEqual(fixture.presenter.appearances, 0)
        fixture.view.viewDidAppear(false)
        XCTAssertEqual(fixture.presenter.setups, 1)
        XCTAssertEqual(fixture.presenter.appearances, 1)
        XCTAssertNotNil(fixture.view.navigationItem.leftBarButtonItem)
    }

    func testSingleAndMultipleExportsUseDifferentTitles() throws {
        let single = try ExportScreenFixture(single: true)
        let multiple = try ExportScreenFixture()
        XCTAssertEqual(single.view.title, R.string.localizable.commonExport(preferredLanguages: ["en"]))
        XCTAssertEqual(multiple.view.title, R.string.localizable.exportWallet(preferredLanguages: ["en"]))
        XCTAssertNotEqual(single.view.title, multiple.view.title)
    }

    func testSingleNetworkIsShownWithoutFetchingAnIcon() throws {
        let fixture = try ExportScreenFixture(single: true)
        let network = try XCTUnwrap(fixture.descendants(DetailsTriangularedView.self)
            .first { $0.subtitle == "Test Network" })
        XCTAssertEqual(network.title, R.string.localizable.commonNetwork(preferredLanguages: ["en"]))
    }

    func testNetworkTitleFollowsLocaleChanges() throws {
        let fixture = try ExportScreenFixture(single: true)
        fixture.locale.selectedLocalization = "ja"
        fixture.view.applyLocalization()
        let network = try XCTUnwrap(fixture.descendants(DetailsTriangularedView.self)
            .first { $0.subtitle == "Test Network" })
        XCTAssertEqual(network.title, R.string.localizable.commonNetwork(preferredLanguages: ["ja"]))
    }

    func testMnemonicBindsAllWordsAndNumberedColumns() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(.mnemonic, models: [fixture.mnemonic(words)])
        XCTAssertEqual(fixture.descendants(TitledMnemonicView.self).count, 1)
        let texts = fixture.descendants(UILabel.self).compactMap(\.text)
        for word in words {
            XCTAssertTrue(texts.contains(word))
        }
        XCTAssertTrue(texts.contains("1"))
        XCTAssertTrue(texts.contains("12"))
        XCTAssertEqual(fixture.titles, ["Main en"])
    }

    func testSharedMnemonicIsRenderedOnceForTwoCryptoAccounts() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(.mnemonic, models: [fixture.mnemonic(words), fixture.mnemonic(words, ethereum: true)])
        XCTAssertEqual(fixture.descendants(TitledMnemonicView.self).count, 1)
        XCTAssertEqual(fixture.buttons.count, 1)
        let paths = fixture.descendants(DetailsTriangularedView.self).compactMap(\.subtitle)
        XCTAssertTrue(paths.contains("//test"))
        XCTAssertTrue(paths.contains("test/eth"))
    }

    func testDistinctMnemonicsRemainSeparate() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(.mnemonic, models: [fixture.mnemonic(words), fixture.mnemonic(Array(words.reversed()))])
        XCTAssertEqual(fixture.descendants(TitledMnemonicView.self).count, 2)
    }

    func testMnemonicRebindRemovesPreviousWords() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(.mnemonic, models: [fixture.mnemonic(words)])
        let replacement = (1 ... 12).map { "replacement\($0)" }
        fixture.bind(.mnemonic, models: [fixture.mnemonic(replacement)])
        let texts = fixture.descendants(UILabel.self).compactMap(\.text)
        XCTAssertEqual(fixture.descendants(TitledMnemonicView.self).count, 1)
        XCTAssertFalse(texts.contains("sample1"))
        XCTAssertTrue(texts.contains("replacement12"))
    }

    func testLocalizingSharedMnemonicDoesNotDuplicateOrDropItsView() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(.mnemonic, models: [fixture.mnemonic(words), fixture.mnemonic(words, ethereum: true)])
        for language in ["ja", "en", "ja"] {
            fixture.locale.selectedLocalization = language
            fixture.view.applyLocalization()
            XCTAssertEqual(fixture.descendants(TitledMnemonicView.self).count, 1)
            XCTAssertEqual(fixture.titles, ["Main \(language)"])
        }
    }

    func testSeedUsesMultilineDataAndSubstrateAdvancedDetails() throws {
        let fixture = try ExportScreenFixture(single: true, main: false)
        fixture.bind(.seed, models: [fixture.string(.seed, value: "synthetic-seed")])
        let data = try XCTUnwrap(fixture.descendants(MultilineTriangularedView.self).first)
        XCTAssertEqual(data.subtitleLabel.text, "synthetic-seed")
        XCTAssertFalse(try XCTUnwrap(fixture.descendants(ExpandableActionControl.self).first).isHidden)
        XCTAssertTrue(fixture.buttons.isEmpty)
    }

    func testSingleEthereumSeedHasNoAdvancedControl() throws {
        let fixture = try ExportScreenFixture(single: true, ethereum: true, main: false)
        fixture.bind(.seed, models: [fixture.string(.seed, ethereum: true)])
        XCTAssertTrue(try XCTUnwrap(fixture.descendants(ExpandableActionControl.self).first).isHidden)
    }

    func testMultipleSeedsKeepAdvancedCryptoDetails() throws {
        let fixture = try ExportScreenFixture(main: false)
        fixture.bind(.seed, models: [fixture.string(.seed), fixture.string(.seed, ethereum: true)])
        XCTAssertFalse(try XCTUnwrap(fixture.descendants(ExpandableActionControl.self).first).isHidden)
        XCTAssertEqual(fixture.descendants(MultilineTriangularedView.self).count, 2)
    }

    func testAdvancedToggleShowsAndHidesItsDetailContainers() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(.mnemonic, models: [fixture.mnemonic(words)])
        let toggle = try XCTUnwrap(fixture.descendants(ExpandableActionControl.self).first)
        let path = try XCTUnwrap(fixture.descendants(DetailsTriangularedView.self)
            .first { $0.subtitle == "//test" })
        XCTAssertTrue(try XCTUnwrap(path.superview).isHidden)
        for active in [true, false, true] {
            toggle.sendActions(for: .touchUpInside)
            XCTAssertEqual(path.superview?.isHidden, !active)
        }
    }

    func testKeystoreOffersIndependentNetworkExportsAndAccessoryAction() throws {
        let fixture = try ExportScreenFixture(accessory: true)
        fixture.bind(
            .keystore,
            models: [fixture.string(.keystore), fixture.string(.keystore, ethereum: true)]
        )
        XCTAssertEqual(fixture.buttons.count, 3)
        fixture.buttons.forEach { $0.sendActions(for: .touchUpInside) }
        XCTAssertEqual(fixture.presenter.substrateExports, 1)
        XCTAssertEqual(fixture.presenter.ethereumExports, 1)
        XCTAssertEqual(fixture.presenter.accessories, 1)
        XCTAssertEqual(fixture.presenter.exports, 0)
        XCTAssertTrue(try XCTUnwrap(fixture.descendants(ExpandableActionControl.self).first).isHidden)
    }

    func testRepeatedKeystoreBindDoesNotDuplicateActions() throws {
        let fixture = try ExportScreenFixture(accessory: true)
        for _ in 0 ..< 3 {
            fixture.bind(
                .keystore,
                models: [fixture.string(.keystore), fixture.string(.keystore, ethereum: true)]
            )
        }
        fixture.buttons.forEach { $0.sendActions(for: .touchUpInside) }
        XCTAssertEqual(fixture.buttons.count, 3)
        XCTAssertEqual(fixture.presenter.substrateExports, 1)
        XCTAssertEqual(fixture.presenter.ethereumExports, 1)
        XCTAssertEqual(fixture.presenter.accessories, 1)
    }

    func testRemovingEthereumKeystoreRemovesItsAction() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(
            .keystore,
            models: [fixture.string(.keystore), fixture.string(.keystore, ethereum: true)]
        )
        fixture.bind(.keystore, models: [fixture.string(.keystore)])
        XCTAssertEqual(fixture.buttons.count, 1)
        fixture.buttons.forEach { $0.sendActions(for: .touchUpInside) }
        XCTAssertEqual(fixture.presenter.substrateExports, 1)
        XCTAssertEqual(fixture.presenter.ethereumExports, 0)
    }

    func testChangingKeystoreToMnemonicReplacesExportActions() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(
            .keystore,
            models: [fixture.string(.keystore), fixture.string(.keystore, ethereum: true)]
        )
        fixture.bind(.mnemonic, models: [fixture.mnemonic(words)])
        XCTAssertEqual(fixture.titles, ["Main en"])
        fixture.buttons.forEach { $0.sendActions(for: .touchUpInside) }
        XCTAssertEqual(fixture.presenter.exports, 1)
        XCTAssertEqual(fixture.presenter.substrateExports, 0)
        XCTAssertEqual(fixture.presenter.ethereumExports, 0)
    }

    func testChangingMnemonicToKeystoreRemovesContinueAction() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(.mnemonic, models: [fixture.mnemonic(words)])
        fixture.bind(.keystore, models: [fixture.string(.keystore)])
        XCTAssertEqual(fixture.buttons.count, 1)
        fixture.buttons.forEach { $0.sendActions(for: .touchUpInside) }
        XCTAssertEqual(fixture.presenter.exports, 0)
        XCTAssertEqual(fixture.presenter.substrateExports, 1)
    }

    func testEmptyModelRemovesPreviousExportActionsAndData() throws {
        let fixture = try ExportScreenFixture()
        fixture.bind(.mnemonic, models: [fixture.mnemonic(words)])
        fixture.bind(.mnemonic, models: [])
        XCTAssertTrue(fixture.buttons.isEmpty)
        XCTAssertTrue(fixture.descendants(TitledMnemonicView.self).isEmpty)
        XCTAssertTrue(try XCTUnwrap(fixture.descendants(ExpandableActionControl.self).first).isHidden)
    }

    func testKeystoreLocalizationRefreshesActionsAndDataLabels() throws {
        let fixture = try ExportScreenFixture(accessory: true)
        fixture.bind(
            .keystore,
            models: [fixture.string(.keystore), fixture.string(.keystore, ethereum: true)]
        )
        fixture.locale.selectedLocalization = "ja"
        fixture.view.applyLocalization()
        XCTAssertTrue(fixture.titles
            .contains(R.string.localizable.exportSubstrateTitle(preferredLanguages: ["ja"])))
        XCTAssertTrue(fixture.titles
            .contains(R.string.localizable.exportEthereumTitle(preferredLanguages: ["ja"])))
        XCTAssertTrue(fixture.titles.contains("Accessory ja"))
    }

    func testSeedDisplayPreservesModelOrder() throws {
        let fixture = try ExportScreenFixture(main: false)
        fixture.bind(
            .seed,
            models: [fixture.string(.seed, value: "first"), fixture.string(.seed, value: "second")]
        )
        let data = try XCTUnwrap(fixture.descendants(MultilineTriangularedView.self).first)
        let stack = try XCTUnwrap(data.superview as? UIStackView)
        let values = stack.arrangedSubviews
            .compactMap { ($0 as? MultilineTriangularedView)?.subtitleLabel.text }
        XCTAssertEqual(values, ["first", "second"])
    }

    func testMainAndAccessoryActionsAreIndependentAfterRebinding() throws {
        let fixture = try ExportScreenFixture(accessory: true)
        for _ in 0 ..< 3 {
            fixture.bind(.mnemonic, models: [fixture.mnemonic(words)])
        }
        fixture.buttons.forEach { $0.sendActions(for: .touchUpInside) }
        XCTAssertEqual(fixture.presenter.exports, 1)
        XCTAssertEqual(fixture.presenter.accessories, 1)
    }
}
