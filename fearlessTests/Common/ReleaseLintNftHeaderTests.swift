import UIKit
import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class ReleaseLintNftHeaderTests: XCTestCase {
    func testUnexpectedHeaderTypeReturnsDequeuedViewWithoutCrashing() {
        let expected = UICollectionReusableView(frame: .zero)
        let collection = HeaderCollectionView(header: expected)
        let controller = NftCollectionViewController(
            output: NftOutput(), localizationManager: LocalizationManager.shared
        )
        let returned = controller.collectionView(
            collection,
            viewForSupplementaryElementOfKind: UICollectionView.elementKindSectionHeader,
            at: IndexPath(item: 0, section: 1)
        )
        XCTAssertTrue(returned === expected)
    }

    func testRegisteredHeaderStillReceivesOwnedNftTitle() {
        let expected = CollectionViewSectionHeader(frame: .zero)
        let collection = HeaderCollectionView(header: expected)
        let controller = NftCollectionViewController(
            output: NftOutput(), localizationManager: LocalizationManager.shared
        )
        let returned = controller.collectionView(
            collection,
            viewForSupplementaryElementOfKind: UICollectionView.elementKindSectionHeader,
            at: IndexPath(item: 0, section: 1)
        )
        XCTAssertTrue(returned === expected)
        XCTAssertEqual(expected.label.text, R.string.localizable.nftCollectionMyNfts(
            preferredLanguages: controller.selectedLocale.rLanguages
        ))
    }
}

private final class HeaderCollectionView: UICollectionView {
    private let header: UICollectionReusableView

    init(header: UICollectionReusableView) {
        self.header = header
        super.init(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func dequeueReusableSupplementaryView(
        ofKind _: String, withReuseIdentifier _: String, for _: IndexPath
    ) -> UICollectionReusableView {
        header
    }
}

private final class NftOutput: NftCollectionViewOutput {
    func didLoad(view _: NftCollectionViewInput) {}
    func viewAppeared() {}
    func didBackButtonTapped() {}
    func didSelect(nft _: NFT, type _: NftType) {}
    func didTapActionButton(nft _: NFT, type _: NftType) {}
    func loadNext() {}
}
