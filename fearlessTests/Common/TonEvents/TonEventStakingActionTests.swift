import Foundation
import TonAPI
import XCTest
@testable import fearless

final class TonEventStakingActionTests: XCTestCase {
    private typealias Fix = TonEventModelFixture

    func testStakeDepositAndWithdrawalPreservePoolAndStaker() throws {
        var source = Fix.action()
        source.DepositStake = .init(
            amount: 31,
            staker: Fix.account(),
            pool: Fix.account(Fix.peer),
            implementation: .whales
        )
        guard case let .depositStake(deposit) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected stake deposit")
        }
        XCTAssertEqual(deposit.amount, 31)
        Fix.assertAddress(deposit.staker.address, equals: Fix.owner)
        Fix.assertAddress(deposit.pool.address, equals: Fix.peer)
        source.DepositStake = nil
        source.WithdrawStake = .init(
            amount: 29,
            staker: Fix.account(),
            pool: Fix.account(Fix.peer),
            implementation: .tf
        )
        guard case let .withdrawStake(withdrawal) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected stake withdrawal")
        }
        XCTAssertEqual(withdrawal.amount, 29)
        Fix.assertAddress(withdrawal.staker.address, equals: Fix.owner)
        Fix.assertAddress(withdrawal.pool.address, equals: Fix.peer)
    }

    func testWithdrawalRequestDefaultsOnlyAbsentAmountToZero() throws {
        for amount in [nil, 17] as [Int64?] {
            var source = Fix.action()
            source.WithdrawStakeRequest = .init(
                amount: amount,
                staker: Fix.account(),
                pool: Fix.account(Fix.peer),
                implementation: .liquidTF
            )
            guard case let .withdrawStakeRequest(value) = try AccountEventAction(action: source).type else {
                return XCTFail("Expected stake withdrawal request")
            }
            XCTAssertEqual(value.amount, amount ?? 0)
            Fix.assertAddress(value.staker.address, equals: Fix.owner)
            Fix.assertAddress(value.pool.address, equals: Fix.peer)
        }
    }

    func testJettonSwapPreservesBothTokenSidesAndExactAmounts() throws {
        var source = Fix.action()
        source.JettonSwap = .init(
            dex: "stonfi",
            amount_in: Fix.hugeAmount,
            amount_out: "123",
            ton_in: 0,
            ton_out: 4,
            user_wallet: Fix.account(),
            router: Fix.account(Fix.peer),
            jetton_master_in: Fix.jetton(),
            jetton_master_out: Fix.jetton()
        )
        guard case let .jettonSwap(value) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected jetton swap")
        }
        XCTAssertEqual(value.dex, "stonfi")
        XCTAssertEqual(value.amountIn.description, Fix.hugeAmount)
        XCTAssertEqual(value.amountOut.description, "123")
        XCTAssertFalse(value.tonIn)
        XCTAssertTrue(value.tonOut)
        Fix.assertAddress(value.user.address, equals: Fix.owner)
        Fix.assertAddress(value.router.address, equals: Fix.peer)
        XCTAssertEqual(value.jettonInfoIn?.symbol, "JET")
        XCTAssertEqual(value.jettonInfoOut?.symbol, "JET")
    }

    func testJettonSwapWithoutTokenMetadataOrNativeAmountsKeepsOptionalStateEmpty() throws {
        let payload = Components.Schemas.JettonSwapAction(
            dex: "dedust",
            amount_in: "0",
            amount_out: "0",
            user_wallet: Fix.account(),
            router: Fix.account(Fix.peer)
        )
        let value = try AccountEventAction.JettonSwap(jettonSwap: payload)
        XCTAssertNil(value.jettonInfoIn)
        XCTAssertNil(value.jettonInfoOut)
        XCTAssertFalse(value.tonIn)
        XCTAssertFalse(value.tonOut)
    }

    func testMintAndBurnPreserveOwnerWalletAmountAndToken() throws {
        var source = Fix.action()
        source.JettonMint = .init(
            recipient: Fix.account(),
            recipients_wallet: Fix.peer,
            amount: Fix.hugeAmount,
            jetton: Fix.jetton()
        )
        guard case let .jettonMint(mint) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected mint")
        }
        Fix.assertAddress(mint.recipient.address, equals: Fix.owner)
        Fix.assertAddress(mint.recipientsWallet, equals: Fix.peer)
        XCTAssertEqual(mint.amount.description, Fix.hugeAmount)
        Fix.assertAddress(mint.jettonInfo.address, equals: Fix.token)
        source.JettonMint = nil
        source.JettonBurn = .init(
            sender: Fix.account(),
            senders_wallet: Fix.peer,
            amount: Fix.hugeAmount,
            jetton: Fix.jetton()
        )
        guard case let .jettonBurn(burn) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected burn")
        }
        Fix.assertAddress(burn.sender.address, equals: Fix.owner)
        Fix.assertAddress(burn.senderWallet, equals: Fix.peer)
        XCTAssertEqual(burn.amount.description, Fix.hugeAmount)
        Fix.assertAddress(burn.jettonInfo.address, equals: Fix.token)
    }

    func testSmartContractExecutionPreservesOperationAndPayload() throws {
        var source = Fix.action()
        source.SmartContractExec = .init(
            executor: Fix.account(),
            contract: Fix.account(Fix.contract),
            ton_attached: 71,
            operation: "execute",
            payload: "body"
        )
        guard case let .smartContractExec(value) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected smart contract execution")
        }
        Fix.assertAddress(value.executor.address, equals: Fix.owner)
        Fix.assertAddress(value.contract.address, equals: Fix.contract)
        XCTAssertEqual(value.tonAttached, 71)
        XCTAssertEqual(value.operation, "execute")
        XCTAssertEqual(value.payload, "body")
    }

    func testDomainRenewalPreservesDomainContractAndRenewer() throws {
        var source = Fix.action()
        source.DomainRenew = .init(domain: "wallet.ton", contract_address: Fix.contract, renewer: Fix.account())
        guard case let .domainRenew(value) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected domain renewal")
        }
        XCTAssertEqual(value.domain, "wallet.ton")
        Fix.assertAddress(value.contractAddress, equals: Fix.contract)
        Fix.assertAddress(value.renewer.address, equals: Fix.owner)
    }

    func testUnknownActionRemainsRepresentableWithPreviewAndStatus() throws {
        let value = try AccountEventAction(action: Fix.action())
        guard case .unknown = value.type else { return XCTFail("Expected unknown action") }
        XCTAssertEqual(value.status, .ok)
        XCTAssertEqual(value.preview.value, "12 TON")
    }

    func testRequiredInvalidAddressesThrowInsteadOfProducingAnotherParticipant() throws {
        var transfer = Fix.transfer()
        transfer.senders_wallet = "invalid"
        XCTAssertThrowsError(try AccountEventAction.JettonTransfer(jettonTransfer: transfer))
        transfer = Fix.transfer()
        transfer.recipients_wallet = "invalid"
        XCTAssertThrowsError(try AccountEventAction.JettonTransfer(jettonTransfer: transfer))
        XCTAssertThrowsError(
            try AccountEventAction
                .ContractDeploy(contractDeploy: .init(address: "invalid", interfaces: []))
        )
        XCTAssertThrowsError(try AccountEventAction.DomainRenew(domainRenew: .init(
            domain: "wallet.ton", contract_address: "invalid", renewer: Fix.account()
        )))
    }
}
