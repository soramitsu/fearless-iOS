import BigInt
@testable import fearless
import Foundation
import SSFModels
import XCTest

@MainActor
final class AssetNetworkModelTests: XCTestCase {
    private let factory = AssetNetworksViewModelFactory(balanceViewModelFactory: AssetBalanceFormatterFactory())
    private func rows(_ assets: [ChainAsset], wallet: fearless.MetaAccountModel,
                      balances: [ChainAssetKey: AccountInfo?] = [:], filter: AssetNetworksFilter = .allNetworks,
                      sort: AssetNetworksSortType = .name, issues: [ChainIssue] = [], settings: [ChainSettings] = []) -> [AssetNetworksTableCellModel]
    {
        factory.buildViewModels(chainAssets: assets, accountInfos: balances, wallet: wallet,
                                locale: Locale(identifier: "en_US"), filter: filter, sort: sort, chainsWithIssue: issues, chainSettings: settings)
    }

    func testNoAssetsProducesNoInventedNetworkRows() {
        XCTAssertTrue(rows([], wallet: AssetNetworkContractData.wallet()).isEmpty)
    }

    func testAllNetworksIncludeUnfundedAvailableAccounts() throws {
        let asset = AssetNetworkContractData.asset("Available")
        let result = rows([asset], wallet: AssetNetworkContractData.wallet())
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.chainAsset.chain.chainId, asset.chain.chainId)
        XCTAssertEqual(result.first?.cryptoBalanceLabelText, "0 DOT")
        XCTAssertFalse(try XCTUnwrap(result.first).hasIssues)
    }

    func testMyNetworksExcludeAbsentAndExplicitZeroBalances() throws {
        let absent = AssetNetworkContractData.asset("Absent"), zero = AssetNetworkContractData.asset("Zero")
        let wallet = AssetNetworkContractData.wallet()
        let balances = try AssetNetworkContractData.balances(wallet, [(zero, 0)])
        XCTAssertTrue(rows([absent, zero], wallet: wallet, balances: balances, filter: .myNetworks).isEmpty)
    }

    func testMyNetworksKeepOnlyTheFundedExactAssetAccount() throws {
        let zero = AssetNetworkContractData.asset("Zero"), funded = AssetNetworkContractData.asset("Funded")
        let wallet = AssetNetworkContractData.wallet()
        let balances = try AssetNetworkContractData.balances(wallet, [(zero, 0), (funded, 250)])
        let result = rows([zero, funded], wallet: wallet, balances: balances, filter: .myNetworks)
        XCTAssertEqual(result.map(\.chainAsset.chain.chainId), [funded.chain.chainId])
        XCTAssertEqual(result.first?.cryptoBalanceLabelText, "2.5 DOT")
    }

    func testFrozenFundsAreNotMisrepresentedAsSpendableNetworkBalance() throws {
        let asset = AssetNetworkContractData.asset("Frozen"), wallet = AssetNetworkContractData.wallet()
        let account = try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest()))
        let info = AccountInfo(nonce: 0, consumers: 0, providers: 0, data: AccountData(free: 500, reserved: 250, frozen: 500))
        let balances: [ChainAssetKey: AccountInfo?] = [asset.uniqueKey(accountId: account.accountId): info]
        XCTAssertTrue(rows([asset], wallet: wallet, balances: balances, filter: .myNetworks).isEmpty)
        XCTAssertEqual(rows([asset], wallet: wallet, balances: balances).first?.cryptoBalanceLabelText, "0 DOT")
    }

    func testNetworkWithoutWalletAccountCannotBorrowAnotherAccountBalance() {
        let asset = AssetNetworkContractData.asset("No account")
        XCTAssertTrue(rows([asset], wallet: AssetNetworkContractData.wallet(hasAccount: false)).isEmpty)
    }

    func testNameSortUsesVisibleNetworkNames() {
        let z = AssetNetworkContractData.asset("Zulu"), a = AssetNetworkContractData.asset("Alpha")
        XCTAssertEqual(rows([z, a], wallet: AssetNetworkContractData.wallet()).map(\.chainNameLabelText), ["Alpha", "Zulu"])
    }

    func testPopularityPlacesRankedNetworkBeforeUnrankedNetwork() {
        let unranked = AssetNetworkContractData.asset("Unranked"), ranked = AssetNetworkContractData.asset("Ranked", rank: 1)
        XCTAssertEqual(rows([unranked, ranked], wallet: AssetNetworkContractData.wallet(), sort: .popularity).map(\.chainAsset.chain.chainId), [ranked.chain.chainId, unranked.chain.chainId])
    }

    func testFiatSortUsesPriceTimesSpendableBalanceRatherThanTokenQuantity() throws {
        let many = AssetNetworkContractData.asset("Many", price: "1"), valuable = AssetNetworkContractData.asset("Valuable", price: "4")
        let wallet = AssetNetworkContractData.wallet()
        let balances = try AssetNetworkContractData.balances(wallet, [(many, 300), (valuable, 100)])
        let result = rows([many, valuable], wallet: wallet, balances: balances, sort: .fiat)
        XCTAssertEqual(result.map(\.chainAsset.chain.chainId), [valuable.chain.chainId, many.chain.chainId])
        XCTAssertEqual(result.map(\.fiatBalanceLabelText), ["$4.00", "$3.00"])
    }

    func testUnpricedBalanceCannotOutrankKnownFiatValue() throws {
        let unpriced = AssetNetworkContractData.asset("Unknown"), priced = AssetNetworkContractData.asset("Known", price: "2")
        let wallet = AssetNetworkContractData.wallet()
        let balances = try AssetNetworkContractData.balances(wallet, [(unpriced, 9000), (priced, 100)])
        let result = rows([unpriced, priced], wallet: wallet, balances: balances, sort: .fiat)
        XCTAssertEqual(result.map(\.chainAsset.chain.chainId), [priced.chain.chainId, unpriced.chain.chainId])
        XCTAssertEqual(result.first?.fiatBalanceLabelText, "$2.00")
    }

    func testIssueWarningIsScopedToTheExactChain() {
        let a = AssetNetworkContractData.asset("A"), b = AssetNetworkContractData.asset("B")
        let result = rows([a, b], wallet: AssetNetworkContractData.wallet(), issues: [.network(chains: [a.chain])])
        XCTAssertEqual(result.map(\.hasIssues), [true, false])
    }

    func testMutedNetworkWarningDoesNotHideMissingAccountWarning() throws {
        let a = AssetNetworkContractData.asset("A")
        let result = rows([a], wallet: AssetNetworkContractData.wallet(), issues: [.network(chains: [a.chain]), .missingAccount(chains: [a.chain])], settings: [ChainSettings(chainId: a.chain.chainId, autobalanced: true, issueMuted: true)])
        XCTAssertTrue(try XCTUnwrap(result.first).hasIssues)
    }

    func testMutedNetworkWarningIsSuppressedWhenNoAccountIssueExists() throws {
        let a = AssetNetworkContractData.asset("A")
        let result = rows([a], wallet: AssetNetworkContractData.wallet(), issues: [.network(chains: [a.chain])], settings: [ChainSettings(chainId: a.chain.chainId, autobalanced: true, issueMuted: true)])
        XCTAssertFalse(try XCTUnwrap(result.first).hasIssues)
    }

    func testSkippedAccountWarningIsSuppressedForItsWalletOnly() throws {
        let a = AssetNetworkContractData.asset("A")
        let ignored = rows([a], wallet: AssetNetworkContractData.wallet(unused: [a.chain.chainId]), issues: [.missingAccount(chains: [a.chain])])
        let active = rows([a], wallet: AssetNetworkContractData.wallet(), issues: [.missingAccount(chains: [a.chain])])
        XCTAssertFalse(try XCTUnwrap(ignored.first).hasIssues)
        XCTAssertTrue(try XCTUnwrap(active.first).hasIssues)
    }

    func testLaterUnrelatedNetworkGroupCannotEraseAnEarlierMatchingIssue() throws {
        let a = AssetNetworkContractData.asset("A"), b = AssetNetworkContractData.asset("B")
        let result = rows([a], wallet: AssetNetworkContractData.wallet(), issues: [.network(chains: [a.chain]), .network(chains: [b.chain])])
        XCTAssertTrue(try XCTUnwrap(result.first).hasIssues)
    }

    func testLaterEmptyAccountGroupCannotEraseAnEarlierMissingAccount() throws {
        let a = AssetNetworkContractData.asset("A")
        let result = rows([a], wallet: AssetNetworkContractData.wallet(), issues: [.missingAccount(chains: [a.chain]), .missingAccount(chains: [])])
        XCTAssertTrue(try XCTUnwrap(result.first).hasIssues)
    }

    func testMissingIconLeavesImageWorkAbsent() throws {
        let result = rows([AssetNetworkContractData.asset("A")], wallet: AssetNetworkContractData.wallet())
        XCTAssertNil(try XCTUnwrap(result.first).iconViewModel)
    }

    func testSortChoicesKeepOneSelectedIdentityAndSupportExplicitReset() {
        var options = AssetNetworksSort.defaultFilters(selected: .name)
        XCTAssertEqual(options.map(\.id), ["fiat", "popularity", "name"])
        XCTAssertEqual(options.map(\.selected), [false, false, true])
        options[2].reset(); options[0].changeSelectionState(isSelected: true)
        XCTAssertEqual(options.map(\.selected), [true, false, false])
        XCTAssertEqual(options[0].title, "Fiat Balance")
    }
}
