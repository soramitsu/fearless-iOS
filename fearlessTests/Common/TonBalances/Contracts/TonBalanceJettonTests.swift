import BigInt
import Foundation
import XCTest
@testable import fearless

@MainActor
final class TonBalanceJettonTests: TonBalanceTestCase {
    func testKnownJettonUsesTheTokenRootIdentityAndAcknowledgesTheScopedInjector() async throws {
        let fixture = try fixture()
        let result = try await fixture.jetton()
        XCTAssertEqual(result?.data.sendAvailable, 42)
        try await assertCached(42, id: TonBalanceModels.tokenRoot, fixture: fixture)
        let injected = await fixture.injector.jettons
        XCTAssertEqual(injected.count, 1)
        XCTAssertEqual(injected.first?.0, "ton:mainnet")
        XCTAssertEqual(injected.first?.1.first?.item.jettonInfo.address.toRaw(), TonBalanceModels.tokenRoot)
        XCTAssertEqual(injected.first?.1.first?.item.walletAddress.toRaw(), TonBalanceModels.ownerWallet)
        XCTAssertEqual(injected.first?.1.first?.quantity, 42)
        XCTAssertEqual(fixture.http.requests.count, 1)
        XCTAssertTrue(try XCTUnwrap(fixture.http.requests.first?.url).path.hasSuffix("/jettons"))
    }

    func testSuccessfulOmissionReplacesAnExistingJettonBalanceWithZero() async throws {
        let fixture = try fixture()
        _ = try await fixture.jetton()
        await fixture.operations.drain()
        try fixture.http.set("jettons", json: ["balances": []])
        let result = try await fixture.jetton()
        XCTAssertEqual(result?.data.sendAvailable, 0)
        try await assertCached(0, id: TonBalanceModels.tokenRoot, fixture: fixture)
        XCTAssertEqual(fixture.repository.rows.count, 2)
    }

    func testJettonHTTPFailurePreservesThePreviousValueRatherThanSynthesizingZero() async throws {
        let fixture = try fixture()
        _ = try await fixture.jetton()
        await fixture.operations.drain()
        try fixture.http.set("jettons", json: ["error": "synthetic unavailable"], status: 500)
        await expectFailure {
            _ = try await fixture.subject
                .fetchAccountInfo(for: fixture.asset(TonBalanceModels.tokenRoot), wallet: fixture.wallet)
        }
        try await assertCached(42, id: TonBalanceModels.tokenRoot, fixture: fixture)
        XCTAssertEqual(fixture.repository.rows.count, 1)
        let injected = await fixture.injector.jettons
        XCTAssertEqual(injected.count, 1)
    }

    func testJettonDecodingFailureDoesNotBecomeAnAuthoritativeOmission() async throws {
        let fixture = try fixture()
        try fixture.http.set("jettons", json: ["balances": [["balance": "42"]]])
        await expectFailure {
            _ = try await fixture.subject
                .fetchAccountInfo(for: fixture.asset(TonBalanceModels.tokenRoot), wallet: fixture.wallet)
        }
        let rows = try await fixture.persisted()
        let injected = await fixture.injector.jettons
        XCTAssertTrue(rows.isEmpty)
        XCTAssertTrue(injected.isEmpty)
    }

    func testJettonQuantityAboveUInt64RetainsAllBaseUnits() async throws {
        let fixture = try fixture()
        let amount = "340282366920938463463374607431768211455"
        try fixture.http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON(balance: amount)]])
        let result = try await fixture.jetton()
        XCTAssertEqual(result?.data.sendAvailable, BigUInt(amount))
        try await assertCached(try XCTUnwrap(BigUInt(amount)), id: TonBalanceModels.tokenRoot, fixture: fixture)
    }

    func testInvalidJettonAmountsRejectTheResponseWithoutPublishingOrCachingIt() async throws {
        for amount in ["-1", "1.5", "not-a-number"] {
            let fixture = try fixture()
            try fixture.http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON(balance: amount)]])
            await expectFailure {
                _ = try await fixture.subject
                    .fetchAccountInfo(for: fixture.asset(TonBalanceModels.tokenRoot), wallet: fixture.wallet)
            }
            let rows = try await fixture.persisted()
            let injected = await fixture.injector.jettons
            XCTAssertTrue(rows.isEmpty)
            XCTAssertTrue(injected.isEmpty)
        }
    }

    func testDuplicateTokenRootEntriesAreRejectedInsteadOfDoubleCredited() async throws {
        let fixture = try fixture()
        try fixture.http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON(),
                                                            TonBalanceModels
                                                                .jettonJSON(wallet: TonBalanceModels.otherWallet)]])
        await expectFailure {
            _ = try await fixture.subject
                .fetchAccountInfo(for: fixture.asset(TonBalanceModels.tokenRoot), wallet: fixture.wallet)
        }
        let rows = try await fixture.persisted()
        let injected = await fixture.injector.jettons
        XCTAssertTrue(rows.isEmpty)
        XCTAssertTrue(injected.isEmpty)
    }

    func testDuplicateOwnerWalletEntriesAreRejectedEvenForDifferentTokenRoots() async throws {
        let fixture = try fixture()
        try fixture.http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON(),
                                                            TonBalanceModels
                                                                .jettonJSON(
                                                                    tokenRoot: TonBalanceModels
                                                                        .otherTokenRoot
                                                                )]])
        await expectFailure {
            _ = try await fixture.subject
                .fetchAccountInfo(for: fixture.asset(TonBalanceModels.tokenRoot), wallet: fixture.wallet)
        }
        let rows = try await fixture.persisted()
        XCTAssertTrue(rows.isEmpty)
        let injected = await fixture.injector.jettons
        XCTAssertTrue(injected.isEmpty)
    }

    func testInvalidTokenRootOrOwnerWalletAddressCannotBecomeAJettonBalance() async throws {
        for payload in [
            TonBalanceModels.jettonJSON(tokenRoot: "invalid"),
            TonBalanceModels.jettonJSON(wallet: "invalid")
        ] {
            let fixture = try fixture()
            try fixture.http.set("jettons", json: ["balances": [payload]])
            await expectFailure {
                _ = try await fixture.subject
                    .fetchAccountInfo(for: fixture.asset(TonBalanceModels.tokenRoot), wallet: fixture.wallet)
            }
            let rows = try await fixture.persisted()
            XCTAssertTrue(rows.isEmpty)
        }
    }

    func testUnsupportedJettonDecimalsCannotReachCacheOrInjector() async throws {
        for decimals in [-1, 256] {
            let fixture = try fixture()
            try fixture.http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON(decimals: decimals)]])
            await expectFailure {
                _ = try await fixture.subject
                    .fetchAccountInfo(for: fixture.asset(TonBalanceModels.tokenRoot), wallet: fixture.wallet)
            }
            let rows = try await fixture.persisted()
            let injected = await fixture.injector.jettons
            XCTAssertTrue(rows.isEmpty)
            XCTAssertTrue(injected.isEmpty)
        }
    }

    func testOwnerWalletAliasIsFundedWhileTheDuplicateTokenRootStaysZero() async throws {
        let fixture = try fixture(assets: [TonBalanceModels.native(), TonBalanceModels.jetton(),
                                           TonBalanceModels.jetton(TonBalanceModels.ownerWallet)])
        let legacy = try await fixture.jetton(TonBalanceModels.ownerWallet)
        let modern = try await fixture.jetton()
        XCTAssertEqual(legacy?.data.sendAvailable, 42)
        XCTAssertEqual(modern?.data.sendAvailable, 0)
        try await assertCached(42, id: TonBalanceModels.ownerWallet, fixture: fixture)
        try await assertCached(0, id: TonBalanceModels.tokenRoot, fixture: fixture)
    }

    func testSameSymbolDoesNotCreditAnUnreturnedTokenRoot() async throws {
        let fixture = try fixture(assets: [TonBalanceModels.native(), TonBalanceModels.jetton(),
                                           TonBalanceModels.jetton(TonBalanceModels.otherTokenRoot)])
        let result = try await fixture.jetton(TonBalanceModels.otherTokenRoot)
        XCTAssertEqual(result?.data.sendAvailable, 0)
        try await assertCached(0, id: TonBalanceModels.otherTokenRoot, fixture: fixture)
    }
}
