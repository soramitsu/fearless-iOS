@testable import fearless
import Foundation
import SoraFoundation
import SoraKeystore
import SSFModels
import XCTest

@MainActor
final class WalletMainModelTests: XCTestCase {
    func testAllNetworkModelPreservesWalletAndLocalizedFilterWithoutAddress() {
        let f = WalletMainModelFixture()
        let model = f.build(.all)
        XCTAssertEqual(model.walletName, "synthetic-main-one")
        XCTAssertEqual(model.selectedFilter, R.string.localizable.chainSelectionAllNetworks(preferredLanguages: ["en"]))
        XCTAssertNotNil(model.selectedFilterImage)
        XCTAssertNil(model.address)
        XCTAssertNotNil(model.accountScoreViewModel)
        XCTAssertTrue(f.statistics.requests.isEmpty)
    }

    func testPopularModelUsesLocalizedPopularLabel() {
        let f = WalletMainModelFixture()
        let model = f.build(.popular)
        XCTAssertEqual(model.selectedFilter, R.string.localizable.networkManagementPopular(preferredLanguages: ["en"]))
        XCTAssertNotNil(model.selectedFilterImage)
        XCTAssertNil(model.address)
    }

    func testFavouriteModelUsesLocalizedFavouriteLabel() {
        let f = WalletMainModelFixture()
        let model = f.build(.favourite)
        XCTAssertEqual(model.selectedFilter, R.string.localizable.networkManagmentFavourite(preferredLanguages: ["en"]))
        XCTAssertNotNil(model.selectedFilterImage)
        XCTAssertNil(model.address)
    }

    func testSpecificChainModelResolvesSyntheticSubstrateAccount() {
        let f = WalletMainModelFixture()
        let model = f.build(.chain("chosen"), chains: [WalletMainContractFixture.chain("other"), WalletMainContractFixture.chain("chosen")])
        XCTAssertEqual(model.selectedFilter, "Network chosen")
        XCTAssertNil(model.selectedFilterImage)
        // Independent SS58 fixture: prefix42,32 public account bytes0x71,blake2b checksum.
        XCTAssertEqual(model.address, "5EdSy5si5T8EXo1nRWB4CZXZKPst4eCLdX1sGr2Uu9JrgWnW")
    }

    func testMissingSpecificChainCannotExposeAnotherNetworkAddress() {
        let f = WalletMainModelFixture()
        let model = f.build(.chain("missing"), chains: [WalletMainContractFixture.chain("other")])
        XCTAssertEqual(model.selectedFilter, "")
        XCTAssertNil(model.address)
        XCTAssertNil(model.selectedFilterImage)
    }

    func testWalletWithoutMatchingAccountCannotDisplayInventedAddress() {
        let f = WalletMainModelFixture()
        let model = f.build(.chain("chosen"), chains: [WalletMainContractFixture.chain("chosen")], wallet: WalletDetailsContractFixture.wallet(account: false))
        XCTAssertEqual(model.selectedFilter, "Network chosen")
        XCTAssertNil(model.address)
    }

    func testAccountScoreReceivesExactEthereumIdentityWithoutStartingTransport() {
        let f = WalletMainModelFixture()
        let model = f.build(.all, wallet: WalletMainContractFixture.wallet(ethereum: true))
        XCTAssertEqual(model.accountScoreViewModel?.address, "0x" + String(repeating: "42", count: 20))
        XCTAssertTrue(f.statistics.requests.isEmpty)
    }
}

@MainActor
final class WalletMainModelFixture {
    let statistics = ProfileDisplayStatistics()
    let settings = InMemorySettingsManager()
    lazy var factory = WalletMainContainerViewModelFactory(accountScoreFetcher: statistics, settings: settings)
    func build(_ filter: NetworkManagmentFilter, chains: [ChainModel] = [], wallet: fearless.MetaAccountModel? = nil) -> WalletMainContainerViewModel {
        factory.buildViewModel(selectedFilter: filter, selectedChains: chains,
                               selectedMetaAccount: wallet ?? WalletMainContractFixture.wallet(), locale: Locale(identifier: "en"))
    }
}
