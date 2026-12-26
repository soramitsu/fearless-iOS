import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class NftDetailsScreenCoverageTests: XCTestCase {
    func testOwnedAndAvailableRebindingUpdatesSendVisibility() {
        let view = NftDetailsViewLayout()
        for type in [NftType.owned, .available, .owned] {
            view.bind(viewModel: model(type: type))
            XCTAssertEqual(view.sendButton.isHidden, type == .available)
            XCTAssertFalse(view.shareButton.isHidden)
        }
    }

    func testFullMetadataBindsTheMatchingRows() {
        let view = NftDetailsViewLayout()
        view.bind(viewModel: model())
        XCTAssertEqual(view.navigationTitleLabel.text, "Artwork")
        XCTAssertEqual(view.desciptionLabel.text, "Description")
        XCTAssertEqual(view.collectionView.valueLabel.text, "Collection")
        XCTAssertEqual(view.ownerView.valueLabel.text, "Alice")
        XCTAssertEqual(view.tokenIdView.valueLabel.text, "42")
        XCTAssertEqual(view.creatorView.valueLabel.text, "Creator")
        XCTAssertEqual(view.networkView.valueLabel.text, "Ethereum")
        XCTAssertEqual(view.tokenTypeView.valueLabel.text, "ERC-721")
        XCTAssertEqual(view.priceView.valueLabel.text, "1 ETH")
        XCTAssertTrue(metadataRows(view).allSatisfy { !$0.isHidden })
    }

    func testMissingMetadataHidesAndClearsEveryOptionalRow() {
        let view = NftDetailsViewLayout()
        view.bind(viewModel: model())
        view.bind(viewModel: model(empty: true))
        for row in metadataRows(view) {
            XCTAssertTrue(row.isHidden, "Empty metadata should not reserve a labeled row")
            XCTAssertNil(row.valueLabel.text)
        }
        XCTAssertNil(view.navigationTitleLabel.text)
        XCTAssertNil(view.desciptionLabel.text)
    }

    func testMetadataReturnsAfterAnEmptyRebind() {
        let view = NftDetailsViewLayout()
        view.bind(viewModel: model(empty: true))
        view.bind(viewModel: model())
        XCTAssertTrue(metadataRows(view).allSatisfy { !$0.isHidden })
        XCTAssertEqual(view.ownerView.valueLabel.text, "Alice")
        XCTAssertEqual(view.tokenTypeView.valueLabel.text, "ERC-721")
    }

    func testLocaleRefreshesTitlesWithoutChangingBoundValues() {
        let view = NftDetailsViewLayout()
        view.bind(viewModel: model())
        for language in ["en", "ja"] {
            let locale = Locale(identifier: language)
            view.locale = locale
            XCTAssertEqual(
                view.ownerView.titleLabel.text,
                R.string.localizable.nftOwnerTitle(preferredLanguages: locale.rLanguages)
            )
            XCTAssertEqual(
                view.collectionView.titleLabel.text,
                R.string.localizable.nftCollectionTitle(preferredLanguages: locale.rLanguages)
            )
            XCTAssertEqual(
                view.sendButton.imageWithTitleView?.title,
                R.string.localizable.walletSendTitle(preferredLanguages: locale.rLanguages)
            )
            XCTAssertEqual(
                view.shareButton.imageWithTitleView?.title,
                R.string.localizable.commonShare(preferredLanguages: locale.rLanguages)
            )
            XCTAssertEqual(view.ownerView.valueLabel.text, "Alice")
            XCTAssertEqual(view.priceView.valueLabel.text, "1 ETH")
        }
    }

    func testRepeatedBindingKeepsTheSameRowsInTheScrollContainer() {
        let view = NftDetailsViewLayout()
        let original = view.contentView.stackView.arrangedSubviews
        for index in 0 ..< 4 {
            view.bind(viewModel: model(empty: index.isMultiple(of: 2)))
            XCTAssertEqual(view.contentView.stackView.arrangedSubviews.count, original.count)
            XCTAssertTrue(zip(original, view.contentView.stackView.arrangedSubviews).allSatisfy { $0 === $1 })
        }
    }

    func testCompactAndWideLayoutsKeepButtonsInsideSafeArea() {
        let view = NftDetailsViewLayout()
        view.bind(viewModel: model())
        for width in [320.0, 768.0] {
            view.frame = CGRect(x: 0, y: 0, width: width, height: 844)
            view.setNeedsLayout()
            view.layoutIfNeeded()
            for button in [view.sendButton, view.shareButton] {
                let frame = button.convert(button.bounds, to: view)
                XCTAssertGreaterThanOrEqual(frame.minX, 0)
                XCTAssertLessThanOrEqual(frame.maxX, width)
                XCTAssertEqual(frame.height, UIConstants.actionHeight, accuracy: 0.1)
            }
        }
    }

    func testControllerLoadsOutputExactlyOnce() {
        let output = NftDetailsOutputSpy()
        let view = controller(output: output)
        view.loadViewIfNeeded()
        XCTAssertEqual(output.actions, ["load"])
        XCTAssertTrue(output.view === view)
    }

    func testBackSendAndShareReachTheirOwnOutputActions() {
        let output = NftDetailsOutputSpy()
        let view = controller(output: output)
        view.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        view.rootView.sendButton.sendActions(for: .touchUpInside)
        view.rootView.shareButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.actions, ["load", "back", "send", "share"])
    }

    func testCopyCallbacksNotifyOutputAndPreserveBoundValues() {
        let output = NftDetailsOutputSpy()
        let view = controller(output: output)
        view.didReceive(viewModel: model())
        for (row, expected) in [(view.rootView.ownerView, "Alice"),
                                (view.rootView.tokenIdView, "42"),
                                (view.rootView.creatorView, "Creator")] {
            row.onCopy?()
            XCTAssertEqual(row.valueLabel.text, expected)
        }
        XCTAssertEqual(output.actions, ["load", "copy", "copy", "copy"])
    }

    func testControllerRebindChangesVisibleOwnershipAndMetadata() {
        let view = controller()
        view.didReceive(viewModel: model())
        view.didReceive(viewModel: model(type: .available, empty: true))
        XCTAssertTrue(view.rootView.sendButton.isHidden)
        XCTAssertTrue(view.rootView.ownerView.isHidden)
        XCTAssertNil(view.rootView.ownerView.valueLabel.text)
    }

    func testControllerLocalizationPreservesCurrentMetadata() {
        let view = controller()
        view.didReceive(viewModel: model())
        view.applyLocalization()
        XCTAssertEqual(view.rootView.locale.identifier, view.selectedLocale.identifier)
        XCTAssertEqual(view.rootView.navigationTitleLabel.text, "Artwork")
    }

    func testActionClosuresDoNotRetainReleasedController() {
        let output = NftDetailsOutputSpy()
        var view: NftDetailsViewController? = controller(output: output)
        let rootView = view?.rootView
        weak var released = view
        view = nil
        XCTAssertNil(released)
        rootView?.sendButton.sendActions(for: .touchUpInside)
        rootView?.ownerView.onCopy?()
        XCTAssertEqual(output.actions, ["load"])
    }
}

private extension NftDetailsScreenCoverageTests {
    func metadataRows(_ view: NftDetailsViewLayout) -> [TitleValueView] {
        [view.collectionView, view.ownerView, view.tokenIdView, view.creatorView,
         view.networkView, view.tokenTypeView, view.priceView]
    }

    func controller(output: NftDetailsOutputSpy = NftDetailsOutputSpy()) -> NftDetailsViewController {
        let view = NftDetailsViewController(output: output, localizationManager: nil)
        view.loadViewIfNeeded()
        return view
    }

    func model(type: NftType = .owned, empty: Bool = false) -> NftDetailViewModel {
        let nft = NFT(
            chain: ChainModelGenerator.generate(count: 1)[0],
            tokenId: "42", title: nil, description: nil, smartContract: "contract",
            metadata: nil, mediaThumbnail: nil, media: nil, tokenType: .erc721,
            collectionName: nil, collection: nil
        )
        return NftDetailViewModel(
            nftName: empty ? nil : "Artwork", nftDescription: empty ? nil : "Description",
            collectionName: empty ? nil : "Collection", owner: empty ? nil : "Alice",
            tokenId: empty ? nil : "42", chain: empty ? nil : "Ethereum", imageViewModel: nil,
            nft: nft, tokenType: empty ? nil : "ERC-721", nftType: type,
            creator: empty ? nil : "Creator", priceString: empty ? nil : "1 ETH"
        )
    }
}

private final class NftDetailsOutputSpy: NftDetailsViewOutput {
    var actions: [String] = []
    weak var view: NftDetailsViewInput?
    func didLoad(view: NftDetailsViewInput) {
        self.view = view
        actions.append("load")
    }

    func didBackButtonTapped() {
        actions.append("back")
    }

    func didTapSendButton() {
        actions.append("send")
    }

    func didTapShareButton() {
        actions.append("share")
    }

    func didTapCopy() {
        actions.append("copy")
    }
}
