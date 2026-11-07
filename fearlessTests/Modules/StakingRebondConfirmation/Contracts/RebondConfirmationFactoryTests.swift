import SoraFoundation
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class RebondConfirmationFactoryTests: XCTestCase {
    let locale = Locale(identifier: "en_US")

    func factory(_ mode: RebondConfirmationFixture.Mode, _ f: RebondConfirmationFixture, icons: ValidatorInfoIconProbe = ValidatorInfoIconProbe()) -> StakingRebondConfirmationViewModelFactoryProtocol {
        let balance = BalanceViewModelFactory(targetAssetInfo: f.data.asset.asset.displayInfo, selectedMetaAccount: f.data.wallet)
        switch mode {
        case .relay:
            return StakingRebondConfirmationRelaychainViewModelFactory(balanceViewModelFactory: balance, chainAsset: f.data.asset, iconGenerator: icons)
        case .parachain:
            return StakingRebondConfirmationParachainViewModelFactory(balanceViewModelFactory: balance, chainAsset: f.data.asset, wallet: f.data.wallet, iconGenerator: icons)
        }
    }

    func testRelayFormatsUnmaturedAmountAndExactControllerIdentity() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay(); let icons = ValidatorInfoIconProbe()
        let model = try XCTUnwrap(factory(.relay, f, icons: icons).createViewModel(viewModelState: state))
        let account = try XCTUnwrap(state.controller)
        XCTAssertEqual(model.senderAddress, try AddressFactory.address(for: account.accountId, chain: f.data.asset.chain))
        XCTAssertEqual(model.senderName, account.name); XCTAssertEqual(model.amount.value(for: locale), "7")
        XCTAssertEqual(icons.addresses, [model.senderAddress]); XCTAssertNil(model.senderIcon)
    }

    func testRelayRequiresControllerAndInputBeforeShowingReview() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay(ready: false); let make = factory(.relay, f)
        XCTAssertNil(make.createViewModel(viewModelState: state))
        try state.didReceiveStakingLedger(result: .success(f.ledger()))
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 5)))
        XCTAssertNil(make.createViewModel(viewModelState: state))
        state.didReceiveController(result: .success(f.data.validation.account()))
        XCTAssertNotNil(make.createViewModel(viewModelState: state))
        state.didReceiveController(result: .success(nil))
        XCTAssertNil(make.createViewModel(viewModelState: state))
    }

    func testRelayAssetRequiresKnownUnbondingEvenWithCustomAmount() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay(.custom(amount: 2), ready: false); let make = factory(.relay, f)
        XCTAssertNil(make.createAssetBalanceViewModel(viewModelState: state, priceData: nil))
        try state.didReceiveStakingLedger(result: .success(f.ledger()))
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 5)))
        let asset = try XCTUnwrap(make.createAssetBalanceViewModel(viewModelState: state, priceData: nil)).value(for: locale)
        XCTAssertEqual(asset.symbol, "TST"); XCTAssertTrue(try XCTUnwrap(asset.balance).contains("7"))
    }

    func testParachainFormatsCancellationAmountAndWalletAccount() throws {
        let f = RebondConfirmationFixture(); let state = try f.parachain(); let icons = ValidatorInfoIconProbe()
        let model = try XCTUnwrap(factory(.parachain, f, icons: icons).createViewModel(viewModelState: state))
        let account = try XCTUnwrap(f.data.wallet.fetch(for: f.data.asset.chain.accountRequest()))
        XCTAssertEqual(model.senderAddress, try AddressFactory.address(for: account.accountId, chain: f.data.asset.chain))
        XCTAssertEqual(model.senderName, account.name); XCTAssertEqual(model.amount.value(for: locale), "12.34")
        XCTAssertEqual(icons.addresses, [model.senderAddress])
    }

    func testFactoriesRejectOtherStateForEveryResource() throws {
        let f = RebondConfirmationFixture()
        for (mode, other) in [(RebondConfirmationFixture.Mode.relay, RebondConfirmationFixture.Mode.parachain), (.parachain, .relay)] {
            let make = factory(mode, f); let h = try f.handle(other)
            h.receiveFee(.success(RuntimeDispatchInfo(feeValue: 125)))
            XCTAssertNil(make.createViewModel(viewModelState: h.state))
            XCTAssertNil(make.createAssetBalanceViewModel(viewModelState: h.state, priceData: nil))
            XCTAssertNil(make.createFeeViewModel(viewModelState: h.state, priceData: nil))
        }
    }

    func testFeeResourcesRequireQuoteAndPreserveExactAmount() throws {
        for mode in RebondConfirmationFixture.Mode.allCases {
            let f = RebondConfirmationFixture(); let h = try f.handle(mode); let make = factory(mode, f)
            XCTAssertNil(make.createFeeViewModel(viewModelState: h.state, priceData: nil))
            h.receiveFee(.success(RuntimeDispatchInfo(feeValue: 125)))
            let fee = try XCTUnwrap(make.createFeeViewModel(viewModelState: h.state, priceData: nil)).value(for: locale)
            XCTAssertTrue(fee.amount.contains("1.25")); XCTAssertTrue(fee.amount.contains("TST"))
        }
    }

    func testEveryFlowBuildsRealAssetBalanceResource() throws {
        for mode in RebondConfirmationFixture.Mode.allCases {
            let f = RebondConfirmationFixture(); let h = try f.handle(mode)
            let asset = try XCTUnwrap(factory(mode, f).createAssetBalanceViewModel(viewModelState: h.state, priceData: nil)).value(for: locale)
            XCTAssertEqual(asset.symbol, "TST")
            XCTAssertTrue(try XCTUnwrap(asset.balance).contains(mode == .relay ? "7" : "12.34"))
        }
    }

    func testAmountResourcesReformatForDifferentLocale() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay(.custom(amount: Decimal(125) / 100))
        let model = try XCTUnwrap(factory(.relay, f).createViewModel(viewModelState: state))
        XCTAssertEqual(model.amount.value(for: locale), "1.25")
        XCTAssertEqual(model.amount.value(for: Locale(identifier: "de_DE")), "1,25")
    }
}
