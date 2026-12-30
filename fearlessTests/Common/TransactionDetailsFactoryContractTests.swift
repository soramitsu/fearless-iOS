import XCTest
@testable import fearless

final class TransactionDetailsFactoryContractTests: XCTestCase {
    func testOutgoingTransferShowsReviewedSenderCounterpartyAndNegativeAmount() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let model = try fixture.transfer(fixture.transaction())
        XCTAssertEqual(model.from, "reviewed-account"); XCTAssertEqual(model.to, "counterparty")
        XCTAssertEqual(model.amount, "-1.25 NAT")
        XCTAssertEqual(model.transactionType, .outgoing)
    }

    func testIncomingTransferShowsCounterpartyAndReviewedRecipient() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let model = try fixture.transfer(fixture.transaction(TransactionType.incoming.rawValue))
        XCTAssertEqual(model.from, "counterparty"); XCTAssertEqual(model.to, "reviewed-account")
        XCTAssertEqual(model.amount, "+1.25 NAT")
    }

    func testKnownCounterpartyAddressRemainsVisibleWhenDisplayNameIsAbsent() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let model = try fixture.transfer(fixture.transaction(peerName: nil))
        XCTAssertEqual(model.to, "peer-id")
    }

    func testIncomingKnownCounterpartyAddressRemainsVisibleWhenDisplayNameIsAbsent() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let model = try fixture.transfer(fixture.transaction(TransactionType.incoming.rawValue, peerName: nil))
        XCTAssertEqual(model.from, "peer-id")
        XCTAssertEqual(model.to, "reviewed-account")
    }

    func testAllTransferFeesAreSummedWithNativePrecision() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let model = try fixture.transfer(fixture.transaction(fees: [Decimal(125) / 1000, Decimal(25) / 100]))
        XCTAssertEqual(model.fee, "0.375 NAT")
        XCTAssertEqual(model.total, "1.625 NAT")
    }

    func testNonNativeTransferFeeKeepsItsNativeAssetLabel() throws {
        let fixture = TransactionDetailsFactoryFixture(nativeTransfer: false)
        let model = try fixture.transfer(fixture.transaction())
        XCTAssertEqual(model.amount, "-1.25 TOK")
        XCTAssertEqual(model.fee, "0.125 NAT")
    }

    func testOutgoingTotalDoesNotAddNativeFeeToDifferentTokenAmount() throws {
        let fixture = TransactionDetailsFactoryFixture(nativeTransfer: false)
        let model = try fixture.transfer(fixture.transaction(TransactionType.outgoing.rawValue))
        XCTAssertNil(model.total)
    }

    func testIncomingTotalDoesNotAddNativeFeeToDifferentTokenAmount() throws {
        let fixture = TransactionDetailsFactoryFixture(nativeTransfer: false)
        let model = try fixture.transfer(fixture.transaction(TransactionType.incoming.rawValue))
        XCTAssertNil(model.total)
    }

    func testSwapTotalDoesNotAddNativeFeeToDifferentTokenAmount() throws {
        let fixture = TransactionDetailsFactoryFixture(nativeTransfer: false)
        let model = try fixture.transfer(fixture.transaction(TransactionType.swap.rawValue))
        XCTAssertNil(model.total)
    }

    func testBridgeTotalDoesNotAddNativeFeeToDifferentTokenAmount() throws {
        let fixture = TransactionDetailsFactoryFixture(nativeTransfer: false)
        let model = try fixture.transfer(fixture.transaction(TransactionType.bridge.rawValue))
        XCTAssertNil(model.total)
    }

    func testMissingUtilityAssetDoesNotRelabelFeeAsTransferredToken() throws {
        let fixture = TransactionDetailsFactoryFixture(nativeTransfer: false, hasUtility: false)
        let model = try fixture.transfer(fixture.transaction())
        XCTAssertNil(model.fee)
        XCTAssertEqual(model.amount, "-1.25 TOK")
    }

    func testEmptyFeeListHasExplicitZero() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let model = try fixture.transfer(fixture.transaction(fees: []))
        XCTAssertEqual(model.fee, "0 NAT")
        XCTAssertEqual(model.total, "1.25 NAT")
    }

    func testStatusMatrixRetainsLocalizedLabelAndIcon() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let states: [(AssetTransactionStatus, String)] = [
            (.pending, "Pending"), (.commited, "Completed"), (.rejected, "Failed")
        ]
        for (status, expected) in states {
            let model = try XCTUnwrap(fixture.model(fixture.transaction(status: status)))
            XCTAssertEqual(model.status, expected)
            XCTAssertNotNil(model.statusIcon)
            XCTAssertEqual(model.transaction.status, status)
        }
    }

    func testTransactionHashAndPayloadRemainExact() throws {
        let fixture = TransactionDetailsFactoryFixture(); let transaction = fixture.transaction()
        let model = try XCTUnwrap(fixture.model(transaction))
        XCTAssertEqual(model.extrinsicHash, "tx-17")
        XCTAssertEqual(model.transaction, transaction)
        XCTAssertFalse(model.dateString?.isEmpty ?? true)
    }

    func testLegacyBlockContextPreservesTheRecordedTransactionId() throws {
        let fixture = TransactionDetailsFactoryFixture()
        for block in ["0xabcdef012345", "abcdef012345"] {
            let model = try XCTUnwrap(fixture.model(fixture.transaction(context: ["reefBlockHash": block])))
            XCTAssertEqual(model.extrinsicHash, "tx-17")
        }
    }

    func testShortLegacyBlockHashDoesNotAlterTheCopiedTransactionId() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let model = try XCTUnwrap(fixture.model(fixture.transaction(context: ["reefBlockHash": "0x12"])))
        XCTAssertEqual(model.extrinsicHash, "tx-17")
    }

    func testRewardExposesEraValidatorAndPositiveTokenValue() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let model = try XCTUnwrap(
            fixture.model(fixture.transaction(TransactionType.reward.rawValue)) as? RewardTransactionDetailsViewModel
        )
        XCTAssertEqual(model.era, "42"); XCTAssertEqual(model.validator, "validator-or-module")
        XCTAssertEqual(model.reward, "1.25 NAT")
    }

    func testSlashExposesEraValidatorAndTokenValue() throws {
        let fixture = TransactionDetailsFactoryFixture()
        let model = try XCTUnwrap(
            fixture.model(fixture.transaction(TransactionType.slash.rawValue)) as? SlashTransactionDetailsViewModel
        )
        XCTAssertEqual(model.era, "42"); XCTAssertEqual(model.validator, "validator-or-module")
        XCTAssertEqual(model.slash, "1.25 NAT")
    }

    func testExtrinsicUsesModuleCallAndActualSenderIdentity() throws {
        let fixture = TransactionDetailsFactoryFixture(nativeTransfer: false)
        let transaction = fixture.transaction(TransactionType.extrinsic.rawValue)
        let model = try XCTUnwrap(fixture.model(transaction) as? ExtrinsicTransactionDetailsViewModel)
        XCTAssertEqual(model.module, "validator-or-module"); XCTAssertEqual(model.call, "call-name")
        XCTAssertEqual(model.sender, "peer-id"); XCTAssertEqual(model.fee, "0.125 NAT")
    }

    func testSwapFeeUsesUtilityAssetRatherThanReceivedToken() throws {
        let fixture = TransactionDetailsFactoryFixture(nativeTransfer: false)
        let model = try fixture.transfer(fixture.transaction(TransactionType.swap.rawValue))
        XCTAssertEqual(model.amount, "1.25 TOK")
        XCTAssertEqual(model.fee, "0.125 NAT")
    }

    func testBridgeFeeUsesUtilityAssetRatherThanBridgedToken() throws {
        let fixture = TransactionDetailsFactoryFixture(nativeTransfer: false)
        let model = try fixture.transfer(fixture.transaction(TransactionType.bridge.rawValue))
        XCTAssertEqual(model.amount, "1.25 TOK")
        XCTAssertEqual(model.fee, "0.125 NAT")
    }

    func testUnsupportedAndUnusedTypesDoNotFabricateTransferDetails() {
        let fixture = TransactionDetailsFactoryFixture()
        XCTAssertNil(fixture.model(fixture.transaction("Unknown future operation")))
        XCTAssertNil(fixture.model(fixture.transaction(TransactionType.unused.rawValue)))
    }
}
