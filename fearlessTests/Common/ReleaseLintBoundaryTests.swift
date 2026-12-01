import BigInt
import Foundation
import SSFPools
import TonSwift
import XCTest
@testable import fearless

final class ReleaseLintBoundaryTests: XCTestCase {
    func testUnsignedABIConversionRetainsSignedBoundaryChecks() {
        for value: Int64 in [-1, Int64.min] {
            XCTAssertNil(ABIEncoder.convertToBigUInt(value as AnyObject))
        }
        XCTAssertEqual(ABIEncoder.convertToBigUInt(Int64.max as AnyObject), BigUInt(Int64.max))
        XCTAssertEqual(ABIEncoder.convertToBigUInt(Int8(0) as AnyObject), .zero)
        XCTAssertEqual(ABIEncoder.convertToBigUInt(UInt64.max as AnyObject), BigUInt(UInt64.max))
    }

    func testUnsignedABIConversionKeepsDecimalBeforeHexAndRejectsUnsupportedValues() {
        XCTAssertEqual(ABIEncoder.convertToBigUInt("10" as AnyObject), 10)
        XCTAssertEqual(ABIEncoder.convertToBigUInt("0x10" as AnyObject), 16)
        XCTAssertNil(ABIEncoder.convertToBigUInt(NSObject()))
    }

    func testBoundedBocReaderRetainsCanonicalEmptyCellBytes() throws {
        let bytes = Data([0xB5, 0xEE, 0x9C, 0x72, 1, 1, 1, 1, 0, 2, 0, 0, 0])
        let parsed = try TonTransferTransactionBuilder.parseBoundedBoc(bytes)
        XCTAssertEqual(parsed.hash(), try Builder().endCell().hash())
        let canonical = try TonCanonicalBoc.serialize(root: parsed)
        XCTAssertEqual(try TonTransferTransactionBuilder.parseBoundedBoc(canonical).hash(), parsed.hash())
    }

    func testBoundedBocReaderRejectsTruncatedWideHeader() {
        let bytes = Data([0xB5, 0xEE, 0x9C, 0x72, 4, 4, 1, 1, 0, 2, 0, 0, 0])
        XCTAssertThrowsError(try TonTransferTransactionBuilder.parseBoundedBoc(bytes)) {
            XCTAssertEqual($0 as? TonTransferTransactionBuilderError, .serializationFailed)
        }
    }

    func testBoundedBocCellValidationRejectsMissingReferenceBytes() {
        let bytes = Data([0xB5, 0xEE, 0x9C, 0x72, 1, 1, 1, 1, 0, 2, 0, 1, 0])
        XCTAssertThrowsError(try TonTransferTransactionBuilder.parseBoundedBoc(bytes)) {
            XCTAssertEqual($0 as? TonTransferTransactionBuilderError, .serializationFailed)
        }
    }

    func testPasskeyTransportRejectsUnexpectedConfigurationCopy() {
        XCTAssertThrowsError(try URLSessionPasskeyBackupHTTPTransport(configuration: InvalidCopyConfiguration())) {
            XCTAssertEqual($0 as? PasskeyBackupError, .invalidTransportConfiguration)
        }
    }

    func testPasskeyTransportPreservesCallerConfigurationAndRelyingParty() throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 321
        configuration.httpShouldSetCookies = true
        let transport = try URLSessionPasskeyBackupHTTPTransport(configuration: configuration)
        XCTAssertEqual(transport.inFlightRequestCount, 0)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 321)
        XCTAssertTrue(configuration.httpShouldSetCookies)
        XCTAssertEqual(PasskeyBackupContract.passkeyRelyingPartyId, "fearlesswallet.io")
        XCTAssertNoThrow(try PasskeyBackupContract.validateRelyingPartyId())
        XCTAssertThrowsError(try PasskeyBackupContract.validateRelyingPartyId("other.example"))
    }

    func testExtractedIrohaMetadataMappingKeepsLengthAndControlCharacterBounds() {
        XCTAssertEqual(IrohaAccountInfoMapping.sanitizedAssetText("  XOR  "), "XOR")
        XCTAssertEqual(IrohaAccountInfoMapping.sanitizedAssetText(String(repeating: "a", count: 80))?.count, 80)
        XCTAssertNil(IrohaAccountInfoMapping.sanitizedAssetText(String(repeating: "a", count: 81)))
        XCTAssertNil(IrohaAccountInfoMapping.sanitizedAssetText("X\u{0}OR"))
        XCTAssertEqual(IrohaAccountInfoMapping.shortenedAssetIdentifier("123456789012"), "123456789012")
        XCTAssertEqual(IrohaAccountInfoMapping.shortenedAssetIdentifier("1234567890123"), "12345…90123")
    }

    func testPoolWithdrawalValidationUsesFreshReservesAndRetainsInvalidAmountRejection() throws {
        let base = PooledAssetInfo(id: "base", precision: 3)
        let target = PooledAssetInfo(id: "target", precision: 4)
        let stale = RemoveLiquidityInfo(
            dexId: "0",
            baseAsset: base,
            targetAsset: target,
            baseAssetAmount: 2,
            targetAssetAmount: 3,
            baseAssetReserves: 1,
            totalIssuances: 1,
            slippage: 1
        )
        let current = try ReviewedPolkaswapPoolsOperationService.validatedCurrentWithdrawal(
            stale, currentBaseReserves: 100, currentIssuance: 1000
        )
        XCTAssertEqual(current.assetDesired, 20)
        XCTAssertEqual(current.baseAssetAmount, stale.baseAssetAmount)
        XCTAssertEqual(current.targetAssetAmount, stale.targetAssetAmount)
        XCTAssertEqual(current.slippage, stale.slippage)
        let invalid = RemoveLiquidityInfo(
            dexId: "0",
            baseAsset: base,
            targetAsset: target,
            baseAssetAmount: 0,
            targetAssetAmount: 3,
            baseAssetReserves: 1,
            totalIssuances: 1,
            slippage: 1
        )
        XCTAssertThrowsError(try ReviewedPolkaswapPoolsOperationService.validatedCurrentWithdrawal(
            invalid, currentBaseReserves: 100, currentIssuance: 1000
        )) {
            XCTAssertEqual($0 as? ReviewedPolkaswapPoolSubmissionError, .invalidAmount)
        }
    }

    func testPoolSupplyValidationRetainsAmountAndSlippageBoundaries() throws {
        let base = PooledAssetInfo(id: "base", precision: 3)
        let target = PooledAssetInfo(id: "target", precision: 4)
        let valid = SupplyLiquidityInfo(
            dexId: "0",
            baseAsset: base,
            targetAsset: target,
            baseAssetAmount: 2,
            targetAssetAmount: 3,
            slippage: 0
        )
        XCTAssertNoThrow(try ReviewedPolkaswapPoolsOperationService.validateSupplyAmounts(valid))
        for values: (Decimal, Decimal, Decimal) in [(0, 3, 0), (2, 0, 0), (2, 3, -1), (2, 3, 100)] {
            let invalid = SupplyLiquidityInfo(
                dexId: "0",
                baseAsset: base,
                targetAsset: target,
                baseAssetAmount: values.0,
                targetAssetAmount: values.1,
                slippage: values.2
            )
            XCTAssertThrowsError(try ReviewedPolkaswapPoolsOperationService.validateSupplyAmounts(invalid)) {
                XCTAssertEqual($0 as? ReviewedPolkaswapPoolSubmissionError, .invalidAmount)
            }
        }
    }
}

private final class InvalidCopyConfiguration: URLSessionConfiguration, @unchecked Sendable {
    override func copy(with _: NSZone? = nil) -> Any { NSObject() }
}
