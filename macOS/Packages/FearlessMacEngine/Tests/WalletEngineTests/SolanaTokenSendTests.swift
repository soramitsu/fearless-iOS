import CryptoKit
import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// Sending SPL and Token-2022 tokens that no catalog lists, and the rule for every extension.
final class SolanaTokenSendTests: XCTestCase {
    private typealias Stub = SolanaLedgerStub
    private var ledger: SolanaLedgerStub!
    private var network: NetworkServices!
    private let password = "Solana-Fixture-Only-2026"
    private let mint = Stub.key(21)
    private let recipient = SolanaWire.base58(Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
    private var wallet: WalletID!

    override func setUp() async throws {
        ledger = SolanaLedgerStub()
        network = ledger.network()
        try await ledger.store.initialize(password: password)
        wallet = try await ledger.store.addWallet(name: "Published vector", source: .mnemonic(
            words: Array(repeating: "abandon", count: 11) + ["about"], options: .standard
        )).id
    }

    override func tearDownWithError() throws { try removeStorage(ledger.directory) }

    private func request(_ units: String = "1500", decimals: Int = 3, mint: String? = nil) throws -> TransferRequest {
        try TransferRequest(walletID: wallet, assetID: AssetID(chainID: .solanaMainnet, key: "spl:" + (mint ?? self.mint)), recipient: recipient,
                            amount: XCTUnwrap(TokenAmount(units: units, decimals: decimals)))
    }

    /// Puts the token in the wallet and reads it, as the balances screen does.
    private func hold(_ units: UInt64 = 10000, program: String = SolanaPrograms.token2022, extensions: [Data] = [], account: [Data] = [Stub.record(.immutableOwner)]) async throws {
        ledger.addMint(mint, decimals: 3, program: program, extensions: extensions)
        try ledger.addTokens(mint, units, program: program, extensions: program == SolanaPrograms.token ? [] : account)
        await network.forgetSolanaListing(of: Stub.owner)
        let held = await network.heldTokens(of: wallet, on: .solanaMainnet)
        XCTAssertTrue(held.assets.contains { $0.id.key == "spl:" + mint })
    }

    private func refusal(_ extensions: [Data], file: StaticString = #filePath, line: UInt = #line) async throws -> String {
        ledger = SolanaLedgerStub()
        try await setUpAgain()
        try await hold(extensions: extensions)
        let result = await network.prepare(try request())
        XCTAssertFalse(result.canSubmit, file: file, line: line)
        XCTAssertTrue(ledger.state.value.simulated.isEmpty && ledger.state.value.sent.isEmpty, file: file, line: line)
        guard case let .refused(reason)? = result.issues.last, result.issues.count == 1 else {
            XCTFail("Expected one refusal, received \(result.issues)", file: file, line: line)
            return ""
        }
        return reason
    }

    private func setUpAgain() async throws {
        network = ledger.network()
        try await ledger.store.initialize(password: password)
        wallet = try await ledger.store.addWallet(name: "Published vector", source: .mnemonic(
            words: Array(repeating: "abandon", count: 11) + ["about"], options: .standard
        )).id
    }

    private func compiled(_ wire: Data?) throws -> SolanaCompiledTransaction {
        try SolanaCompiledTransaction(base64: XCTUnwrap(wire).base64EncodedString())
    }

    private func send(_ req: TransferRequest) async throws -> [TransferProgress] {
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(req, approval: .password(password)) { stages.append(stage) }
        return stages
    }

    // MARK: Payments

    func testAnUncataloguedSPLTokenIsSentWithACheckedTransferAndANewAccount() async throws {
        try await hold(program: SolanaPrograms.token)
        let req = try request(), prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertEqual(prepared.maxSendable?.plainString, "10")
        XCTAssertEqual(ledger.state.value.rentRequests.first, 165)
        XCTAssertEqual(prepared.fee?.accountDeposit?.units, String((165 + 128) * 6960))
        XCTAssertNil(prepared.fee?.tokenFee)
        let stages = try await send(req)
        XCTAssertEqual(stages.last, .finalized)
        let tx = try compiled(ledger.state.value.sent.first)
        XCTAssertEqual(tx.instructions.count, 2)
        XCTAssertEqual(tx.instructions[0].data, Data([1]))
        XCTAssertEqual(tx.keys[tx.instructions[0].program], SolanaPrograms.associated)
        XCTAssertEqual(tx.keys[tx.instructions[1].program], SolanaPrograms.token)
        XCTAssertEqual(tx.instructions[1].data, Data([12, 220, 5, 0, 0, 0, 0, 0, 0, 3]))
        XCTAssertEqual(tx.keys[tx.instructions[1].accounts[2]], try SolanaSwapPlan.associated(recipient, mint: mint, token: SolanaPrograms.token))
        // It was run without a signature first, on one of the app's own nodes.
        XCTAssertEqual(ledger.state.value.simulated.count, 2)
        XCTAssertEqual(ledger.calls(Stub.molt, "simulateTransaction") + ledger.calls(Stub.molt, "sendTransaction") + ledger.calls(Stub.molt, "getLatestBlockhash"), 0)
        let row = try await ledger.store.localActivity(wallet).first
        XCTAssertEqual(row?.assetSymbol, TokenLabel.short(mint))
        XCTAssertEqual(row?.amount.plainString, "1.5")
        XCTAssertEqual(row?.status, .success)
    }

    func testAToken2022TokenUsesItsOwnProgramForTheAccountAndTheTransfer() async throws {
        try await hold(extensions: [Stub.record(.metadataPointer, Data(count: 64)), Stub.metadata(mint: mint, name: "Extended", symbol: "EXT")])
        let req = try request(), prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertEqual(ledger.state.value.rentRequests.first, 170)
        let stages = try await send(req)
        XCTAssertEqual(stages.last, .finalized)
        let tx = try compiled(ledger.state.value.sent.first)
        XCTAssertEqual(tx.keys[tx.instructions[1].program], SolanaPrograms.token2022)
        XCTAssertEqual(tx.keys[tx.instructions[0].accounts[5]], SolanaPrograms.token2022)
        XCTAssertEqual(tx.instructions[1].data.first, 12)
        XCTAssertEqual(tx.keys[tx.instructions[1].accounts[0]], try SolanaSwapPlan.associated(Stub.owner, mint: mint, token: SolanaPrograms.token2022))
        let row = try await ledger.store.localActivity(wallet).first
        XCTAssertEqual(row?.assetSymbol, "EXT")
    }

    func testAHeldTokenCanBeSentWhileNoServiceListsTokens() async throws {
        try await hold()
        ledger.refuseEveryListing()
        network = ledger.network()
        let req = try request(), prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertEqual(prepared.maxSendable?.plainString, "10")
        let stages = try await send(req)
        XCTAssertEqual(stages.last, .finalized)
        // An account that was emptied meanwhile is not believed to hold the last amount.
        try ledger.addTokens(mint, 0, program: SolanaPrograms.token2022, extensions: [Stub.record(.immutableOwner)])
        let empty = await network.prepare(try request("1600"))
        XCTAssertFalse(empty.canSubmit)
        XCTAssertEqual(ledger.state.value.sent.count, 1)
    }

    func testATokenThisWalletNeverHeldCannotBeSent() async throws {
        let result = await network.prepare(try request())
        XCTAssertEqual(result.issues, [.unsupportedAsset])
    }

    func testDecimalsOnTheChainMustMatchWhatWasShown() async throws {
        try await hold()
        ledger.addMint(mint, decimals: 6, program: SolanaPrograms.token2022, extensions: [Stub.record(.metadataPointer, Data(count: 64))])
        let result = await network.prepare(try request())
        XCTAssertEqual(result.issues, [.unsupportedAsset])
    }

    // MARK: The transfer fee

    func testATokenWithATransferFeeNamesTheExactFeeAndShowsIt() async throws {
        // 1.25%, at most 15 units; the older rate still applies in epoch 700.
        try await hold(extensions: [Stub.fee(older: (125, 15), newer: (200, 1000), epoch: 701)])
        let req = try request(), prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertEqual(prepared.fee?.tokenFee?.units, "15")
        XCTAssertEqual(ledger.state.value.rentRequests.first, 182)
        ledger.state.mutate { $0.epoch = 701 }
        do {
            _ = try await send(req)
            XCTFail("A changed fee was not reviewed")
        } catch { XCTAssertTrue("\(error)".contains("Review"), "\(error)") }
        XCTAssertTrue(ledger.state.value.sent.isEmpty)
        let again = await network.prepare(req)
        XCTAssertEqual(again.fee?.tokenFee?.units, "30")
        let stages = try await send(req)
        XCTAssertEqual(stages.last, .finalized)
        let tx = try compiled(ledger.state.value.sent.first)
        XCTAssertEqual(tx.instructions[1].data, Data([26, 1, 220, 5, 0, 0, 0, 0, 0, 0, 3, 30, 0, 0, 0, 0, 0, 0, 0]))
    }

    func testAFeeThatIsZeroInBothPlacesIsAnOrdinaryTransfer() async throws {
        try await hold(extensions: [Stub.fee(older: (0, 0), newer: (0, 500), epoch: 600), Stub.record(.confidentialTransferFeeConfig, Data(count: 129))])
        let prepared = await network.prepare(try request())
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertNil(prepared.fee?.tokenFee)
        let tx = try compiled(ledger.state.value.simulated.first)
        XCTAssertEqual(tx.instructions[1].data.first, 12)
    }

    func testAFeeThatStartsInALaterEpochIsNamedAsZeroUntilThen() async throws {
        try await hold(extensions: [Stub.fee(older: (0, 0), newer: (100, 1000), epoch: 800)])
        let prepared = await network.prepare(try request())
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertNil(prepared.fee?.tokenFee)
        let tx = try compiled(ledger.state.value.simulated.first)
        XCTAssertEqual(tx.instructions[1].data, Data([26, 1, 220, 5, 0, 0, 0, 0, 0, 0, 3]) + Data(count: 8))
    }

    func testTheFeeIsRoundedUpAndCapped() {
        let fee = SolanaMint.Fee(basisPoints: 50, maximum: 1000)
        XCTAssertEqual(fee.withheld(from: 1), 1)
        XCTAssertEqual(fee.withheld(from: 200), 1)
        XCTAssertEqual(fee.withheld(from: 201), 2)
        XCTAssertEqual(fee.withheld(from: .max), 1000)
        XCTAssertEqual(fee.withheld(from: 0), 0)
        XCTAssertEqual(SolanaMint.Fee(basisPoints: 10000, maximum: .max).withheld(from: .max), .max)
    }

    func testFifteenAccountsWithAFeeFitIntoOneTransactionAndTheRestIsNotOffered() async throws {
        try await hold(100, extensions: [Stub.fee(older: (100, 1000), newer: (100, 1000), epoch: 0)])
        for index in 0..<17 { try ledger.addTokens(mint, 100, at: Stub.key(UInt8(100 + index)), program: SolanaPrograms.token2022, extensions: [Stub.record(.immutableOwner)]) }
        let prepared = await network.prepare(try request())
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertEqual(prepared.maxSendable?.units, "1500")
        XCTAssertEqual(prepared.fee?.tokenFee?.units, "15")
        let wire = try XCTUnwrap(ledger.state.value.simulated.first)
        XCTAssertLessThanOrEqual(wire.count, 1232)
        XCTAssertEqual(try compiled(wire).instructions.count, 16)
        let stages = try await send(try request())
        XCTAssertEqual(stages.last, .finalized)
    }

    func testTheSignerAcceptsOnlyTheReviewedFormOfAPayment() throws {
        let key = Curve25519.Signing.PrivateKey(), sender = SolanaWire.base58(key.publicKey.rawRepresentation)
        let payment = try SolanaTokenPayment(token: .init(mint: mint, program: SolanaPrograms.token2022, decimals: 3), sender: sender, recipient: recipient)
        func wire(_ message: Data) throws -> Data { try SolanaWire.transaction(message: message, signature: key.signature(for: message)) }
        let hash = Stub.key(3)
        for create in [true, false] {
            XCTAssertNoThrow(try wire(payment.message(amount: 9, blockhash: hash, create: create)))
            let paid = try payment.message(amount: 9, blockhash: hash, create: create, fees: [1])
            XCTAssertNoThrow(try wire(paid))
            var other = paid
            other[other.count - 18] = 2 // another fee instruction (withdraw withheld tokens)
            XCTAssertThrowsError(try wire(other))
        }
        XCTAssertThrowsError(try payment.message(amount: 9, blockhash: hash, create: false, fees: [1, 2]))
        let classic = try SolanaTokenPayment(token: .init(mint: mint, program: SolanaPrograms.token, decimals: 3), sender: sender, recipient: recipient)
        XCTAssertThrowsError(try classic.message(amount: 9, blockhash: hash, create: false, fees: [1]))
        let foreign = try SolanaTokenPayment(token: .init(mint: mint, program: Stub.key(9), decimals: 3), sender: sender, recipient: recipient)
        XCTAssertThrowsError(try wire(foreign.message(amount: 9, blockhash: hash, create: false)))
    }

    // MARK: Extensions of the mint

    func testEveryAllowedExtensionIsSentNormally() async throws {
        let allowed: [(String, [Data])] = [
            ("metadataPointer", [Stub.record(.metadataPointer, Data(count: 64))]),
            ("tokenMetadata", [Stub.metadata(mint: mint, name: "Name", symbol: "SYM")]),
            ("groupPointer", [Stub.record(.groupPointer, Data(count: 64))]),
            ("tokenGroup", [Stub.record(.tokenGroup, Data(count: 80))]),
            ("groupMemberPointer", [Stub.record(.groupMemberPointer, Data(count: 64))]),
            ("tokenGroupMember", [Stub.record(.tokenGroupMember, Data(count: 72))]),
            ("mintCloseAuthority", [Stub.record(.mintCloseAuthority, Data(count: 32))]),
            ("permanentDelegate", [Stub.record(.permanentDelegate, Data(repeating: 7, count: 32))]),
            ("confidentialTransferMint", [Stub.record(.confidentialTransferMint, Data(count: 65))]),
            ("transferHook without a program", [Stub.record(.transferHook, Data(repeating: 7, count: 32) + Data(count: 32))]),
            ("pausableConfig that is not paused", [Stub.record(.pausableConfig, Data(repeating: 7, count: 32) + [0])]),
            ("defaultAccountState initialized", [Stub.record(.defaultAccountState, Data([1]))]),
            // The set PayPal USD had on 2026-12-31.
            ("PYUSD", [Stub.record(.mintCloseAuthority, Data(count: 32)), Stub.record(.permanentDelegate, Data(count: 32)), Stub.fee(older: (0, 0), newer: (0, 0), epoch: 0),
                       Stub.record(.confidentialTransferMint, Data(count: 65)), Stub.record(.confidentialTransferFeeConfig, Data(count: 129)),
                       Stub.record(.transferHook, Data(count: 64)), Stub.record(.metadataPointer, Data(count: 64)), Stub.metadata(mint: mint, name: "PayPal USD", symbol: "PYUSD")])
        ]
        for (name, extensions) in allowed {
            ledger = SolanaLedgerStub()
            try await setUpAgain()
            try await hold(extensions: extensions)
            let result = await network.prepare(try request())
            XCTAssertTrue(result.canSubmit, "\(name): \(result.issues)")
            XCTAssertEqual(ledger.state.value.simulated.count, 1, name)
        }
        XCTAssertEqual(ledger.state.value.rentRequests.first, 187, "A new PYUSD account is 187 bytes")
    }

    func testEveryRefusedExtensionSaysWhy() async throws {
        let refused: [(String, [Data])] = [
            ("cannot be transferred", [Stub.record(.nonTransferable)]),
            ("own program on every transfer", [Stub.record(.transferHook, Data(count: 32) + Data(repeating: 9, count: 32))]),
            ("paused all transfers", [Stub.record(.pausableConfig, Data(count: 32) + [1])]),
            ("grows with interest", [Stub.record(.interestBearingConfig, Data(count: 52))]),
            ("scaled by its issuer", [Stub.record(.scaledUiAmountConfig, Data(count: 56))]),
            ("confidential transfer fee", [Stub.fee(older: (0, 0), newer: (10, 10), epoch: 0), Stub.record(.confidentialTransferFeeConfig, Data(count: 129))]),
            ("confidential transfer fee", [Stub.record(.confidentialTransferFeeConfig, Data(count: 129))]),
            ("(extension 24)", [Stub.record(.confidentialMintBurn, Data(count: 196))]),
            ("(extension 99)", [Stub.record(99, Data(count: 4))]),
            ("(extension 9000)", [Stub.record(.metadataPointer, Data(count: 64)), Stub.record(9000, Data())]),
            // Account-only extensions do not belong on a mint.
            ("(extension 8)", [Stub.record(.memoTransfer, Data([0]))]),
            ("rules of this token cannot be read", [Stub.record(.transferHook, Data(count: 63))]),
            ("rules of this token cannot be read", [Stub.record(.pausableConfig, Data(count: 32))]),
            ("rules of this token cannot be read", [Stub.record(.transferFeeConfig, Data(count: 100))]),
            ("more data than Fearless can check", [Stub.record(.tokenGroup, Data(count: 5000))])
        ]
        for (words, extensions) in refused {
            let reason = try await refusal(extensions)
            XCTAssertTrue(reason.contains(words), "\(words): \(reason)")
        }
    }

    func testATokenWhoseAccountsStartFrozenNeedsAnApprovedRecipient() async throws {
        try await hold(extensions: [Stub.record(.defaultAccountState, Data([2]))])
        let refused = await network.prepare(try request())
        guard case let .refused(reason)? = refused.issues.first else { return XCTFail("\(refused.issues)") }
        XCTAssertTrue(reason.contains("must approve every new account"), reason)
        try ledger.addTokens(mint, 0, owner: recipient, program: SolanaPrograms.token2022, state: 2)
        let frozen = await network.prepare(try request())
        XCTAssertFalse(frozen.canSubmit)
        try ledger.addTokens(mint, 0, owner: recipient, program: SolanaPrograms.token2022)
        let approved = await network.prepare(try request())
        XCTAssertTrue(approved.canSubmit, "\(approved.issues)")
        XCTAssertNil(approved.fee?.accountDeposit)
    }

    func testARuleThatChangesAfterTheReviewStopsThePayment() async throws {
        try await hold(extensions: [Stub.record(.pausableConfig, Data(count: 33))])
        let req = try request(), prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        ledger.addMint(mint, decimals: 3, program: SolanaPrograms.token2022, extensions: [Stub.record(.pausableConfig, Data(count: 32) + [1])])
        do {
            _ = try await send(req)
            XCTFail("Signed a payment of a paused token")
        } catch { XCTAssertEqual(error as? WalletError, .unknown("The issuer has paused all transfers of this token.")) }
        XCTAssertTrue(ledger.state.value.sent.isEmpty)
    }

    // MARK: Extensions of the accounts

    /// 295 bytes. Byte 261 allows confidential payments to the account, byte 262 ordinary ones.
    private func confidential(allowsOrdinary: Bool) -> Data {
        var value = Data(count: 295)
        value[261] = 1
        value[262] = allowsOrdinary ? 1 : 0
        return Stub.record(.confidentialTransferAccount, value)
    }

    func testAccountExtensionsOfTheSenderAndTheRecipient() async throws {
        let allowed: [(String, Data)] = [
            ("immutableOwner", Stub.record(.immutableOwner)),
            ("transferFeeAmount", Stub.record(.transferFeeAmount, Data(count: 8))),
            ("transferHookAccount", Stub.record(.transferHookAccount, Data([0]))),
            ("pausableAccount", Stub.record(.pausableAccount)),
            ("cpiGuard", Stub.record(.cpiGuard, Data([1]))),
            ("confidentialTransferAccount", confidential(allowsOrdinary: true)),
            ("memoTransfer that is off", Stub.record(.memoTransfer, Data([0])))
        ]
        // These say what an account accepts. They do not stop it from paying.
        let refusedToReceive: [(String, Data)] = [
            ("with a memo", Stub.record(.memoTransfer, Data([1]))),
            ("only confidential payments", confidential(allowsOrdinary: false)),
            ("only confidential payments", Stub.record(.confidentialTransferAccount, Data(repeating: 1, count: 262)))
        ]
        let refused: [(String, Data)] = [
            ("(extension 13)", Stub.record(.nonTransferableAccount)),
            ("(extension 17)", Stub.record(.confidentialTransferFeeAmount, Data(count: 64))),
            ("(extension 77)", Stub.record(77, Data(count: 3)))
        ]
        try await hold()
        for (name, record) in allowed {
            try ledger.addTokens(mint, 10000, program: SolanaPrograms.token2022, extensions: [record])
            try ledger.addTokens(mint, 1, owner: recipient, program: SolanaPrograms.token2022, extensions: [record])
            let result = await network.prepare(try request())
            XCTAssertTrue(result.canSubmit, "\(name): \(result.issues)")
        }
        for (_, record) in refusedToReceive {
            try ledger.addTokens(mint, 10000, program: SolanaPrograms.token2022, extensions: [record])
            try ledger.addTokens(mint, 1, owner: recipient, program: SolanaPrograms.token2022)
            let result = await network.prepare(try request())
            XCTAssertTrue(result.canSubmit, "\(result.issues)")
        }
        for (words, record) in refused + refusedToReceive {
            for isRecipient in refused.contains(where: { $0.0 == words }) ? [true, false] : [true] {
                try ledger.addTokens(mint, 10000, program: SolanaPrograms.token2022, extensions: isRecipient ? [] : [record])
                try ledger.addTokens(mint, 1, owner: recipient, program: SolanaPrograms.token2022, extensions: isRecipient ? [record] : [])
                let result = await network.prepare(try request())
                XCTAssertFalse(result.canSubmit, words)
                guard case let .refused(reason)? = result.issues.first else { XCTFail("\(words): \(result.issues)"); continue }
                XCTAssertTrue(reason.contains(words), "\(words): \(reason)")
            }
        }
    }
}
