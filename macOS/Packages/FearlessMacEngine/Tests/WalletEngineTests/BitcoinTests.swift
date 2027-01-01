import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class BitcoinTests: XCTestCase {
    fileprivate static let words = String(repeating: "abandon ", count: 11) + "about"
    fileprivate static let first = "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu"
    fileprivate static let recipient = "bc1qslk39wvggqa0vl8nd6jckaz54dw3vk45c5w60m"
    fileprivate static let sourceTx = String(repeating: "11", count: 32)
    fileprivate static let block = String(repeating: "bb", count: 32)
    private let password = "Public-Test-Password-2026"
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        try removeStorage(directory)
    }

    func testWrappedSegWitVectorAndMixedInputSigning() throws {
        let words = String(repeating: "abandon ", count: 11) + "about"
        let account = try BitcoinKeyDerivation.deriveAccountDescriptor(mnemonic: words, network: .testnet, purpose: .wrapped)
        let wrapped = try account.address(change: 0, index: 0)
        XCTAssertEqual(wrapped, "2Mww8dCYPUpKHofjgcXcBCEGmniw9CoaiD2")
        let path = try BitcoinKeyDerivation.getReceivePath(network: .testnet, purpose: .wrapped)
        XCTAssertEqual(path, "m/49'/1'/0'/0/0")
        let nativePath = try BitcoinKeyDerivation.getReceivePath(network: .testnet)
        let native = try BitcoinKeyDerivation.deriveKey(mnemonic: words, derivationPath: nativePath, network: .testnet)
        let key = try BitcoinKeyDerivation.deriveKey(mnemonic: words, derivationPath: path, network: .testnet)
        XCTAssertEqual(key.address, wrapped)
        XCTAssertThrowsError(try BitcoinKeyDerivation.Purpose.spendingPath(path, network: .mainnet))
        XCTAssertThrowsError(try BitcoinKeyDerivation.Purpose.spendingPath("m/49'/1'/0'/2/0", network: .testnet))
        XCTAssertThrowsError(try BitcoinKeyDerivation.Purpose.spendingPath("m/49'/1'/0'/0/01", network: .testnet))
        XCTAssertThrowsError(try BitcoinIndexerRoutes.normalizeSourceAddress(wrapped, network: .mainnet))
        XCTAssertThrowsError(try BitcoinIndexerRoutes.normalizeSourceAddress(wrapped.lowercased(), network: .testnet))
        XCTAssertEqual(try BitcoinIndexerRoutes.normalizeSourceAddress(wrapped, network: .testnet), wrapped)

        let txid = String(repeating: "11", count: 32)
        let nativeCoin = BitcoinSpendableUtxo(address: native.address, derivationPath: nativePath, txid: txid, valueSats: 10_000, vout: 0)
        func wrappedCoin(_ address: String, script: String? = nil) -> BitcoinSpendableUtxo {
            BitcoinSpendableUtxo(address: address, derivationPath: path, scriptPubKey: script, txid: txid, valueSats: 10_000, vout: 1)
        }
        let coins = [nativeCoin, wrappedCoin(wrapped)]
        let selector = BitcoinUtxoSelector()
        let sweep = try selector.sweep(feeRateSatPerVbyte: 2, utxos: coins)
        XCTAssertEqual(sweep.feeSats, 402)
        let selection = try selector.select(
            amountSats: 15_000, changeAddress: native.address, feeRateSatPerVbyte: 2, network: .testnet, utxos: coins
        )
        XCTAssertEqual(selection.feeSats, 464)
        func build(_ coin: BitcoinSpendableUtxo) throws -> BitcoinBuiltTransaction {
            try BitcoinTransactionBuilder.buildP2wpkhTransaction(
                privateKeys: [path: key.privateKey, nativePath: native.privateKey],
                inputs: [nativeCoin, coin],
                outputs: [.init(address: native.address, valueSats: 15_000)],
                changeAddress: native.address,
                feeSats: selection.feeSats,
                network: .testnet
            )
        }
        let signed = try build(wrappedCoin(wrapped))
        XCTAssertTrue(signed.txHex.contains("0100000017160014"))
        XCTAssertEqual(signed.feeSats, selection.feeSats)
        XCTAssertLessThanOrEqual(signed.vsize * 2, Int(signed.feeSats))
        XCTAssertThrowsError(try build(wrappedCoin(wrapped.lowercased())))
        XCTAssertThrowsError(try build(wrappedCoin(wrapped, script: "0014")))
    }

    func testWrappedBitcoinRequiresOptInAndUnlockAndKeepsNativeReceive() async throws {
        let wallet = try await fixture()
        let service: any WalletServicing = wallet.store
        let wrapped = try BitcoinKeyDerivation.deriveAccountDescriptor(mnemonic: Self.words, purpose: .wrapped)
        let change = try wrapped.address(change: 1, index: 2)
        wallet.indexer.fund(change)
        let path = try BitcoinKeyDerivation.getReceivePath(index: 2, change: 1, purpose: .wrapped)
        let initial = await service.wrappedBitcoinEnabled(for: wallet.id)
        XCTAssertFalse(initial)
        do {
            _ = try await wallet.store.bitcoinSigningKeys(of: wallet.id, paths: [path], approval: .password(password))
            XCTFail("Used a wrapped key before recovery was enabled")
        } catch { XCTAssertEqual(error as? WalletError, .invalidSeed) }
        do {
            try await service.setWrappedBitcoin(for: wallet.id, approval: .password("incorrect"))
            XCTFail("Enabled recovery without approval")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        try await service.setWrappedBitcoin(for: wallet.id, approval: .password(password))
        let receive = try await service.receiveAddress(of: wallet.id, on: Catalog.bitcoinID)
        XCTAssertEqual(receive, Self.first)
        let balances = await wallet.network.balances(of: wallet.id, assets: [BitcoinNetworkService.assetID])
        let balance = try XCTUnwrap(balances[BitcoinNetworkService.assetID]).get()
        XCTAssertEqual(balance.transferable.units, "100000")
        let page = try await wallet.network.activity(of: wallet.id, assets: [BitcoinNetworkService.assetID], before: nil, limit: 5)
        XCTAssertEqual(page.items.first?.direction, .incoming)
        let request = try payment(wallet.id)
        let prepared = await wallet.network.prepare(request)
        XCTAssertTrue(prepared.canSubmit, String(describing: prepared.issues))
        XCTAssertEqual(prepared.fee?.amount.units, "328")
        XCTAssertEqual(prepared.maxSendable?.units, "99734")
        let stream = try await wallet.network.submit(request, approval: .password(password))
        _ = try await collect(stream)
        let bytes = try XCTUnwrap(wallet.indexer.submittedBytes.first)
        XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("0100000017160014"))
        try await service.setWrappedBitcoin(for: wallet.id, approval: nil)
        let disabled = await service.wrappedBitcoinEnabled(for: wallet.id)
        XCTAssertFalse(disabled)
        try await service.setWrappedBitcoin(for: wallet.id, approval: .password(password))
        await wallet.store.lock()
        let locked = await service.wrappedBitcoinEnabled(for: wallet.id)
        XCTAssertFalse(locked)
    }

    func testSigningMatchesCrossPlatformVector() throws {
        let path = try BitcoinKeyDerivation.getReceivePath()
        let key = try BitcoinKeyDerivation.deriveKey(mnemonic: Self.words, derivationPath: path)
        let signed = try BitcoinTransactionBuilder.buildP2wpkhTransaction(
            privateKeys: [path: key.privateKey],
            inputs: [.init(address: Self.first, derivationPath: path, txid: Self.sourceTx, valueSats: 100_000, vout: 1)],
            outputs: [.init(address: Self.recipient, valueSats: 50_000)],
            changeAddress: Self.first,
            feeSats: 282
        )
        XCTAssertEqual(signed.changeSats, 49_718)
        XCTAssertEqual(signed.vsize, 141)
        XCTAssertEqual(signed.txid, "94c9b9d5070f24e06725b1000d9b1a0d46473d07b59088aca35e3d3da345023d")
        XCTAssertEqual(signed.txHex, "0200000000010111111111111111111111111111111111111111111111111111111111111111110100000000ffffffff0250c300000000000016001487ed12b988403af67cf36ea58b7454ab5d165ab436c2000000000000160014c0cebcd6c3d3ca8c75dc5ec62ebe55330ef910e202473044022009ec0c24a20c4346c6516065723e2e83e6a7e4dd278fb66e27f36d9108d7ef4c022077f115bfbd68a2bc7a4c100766d9cceaf5300bcfcdc775be0248e7fb5a58216801210330d54fd0dd420a6e5f8d3624f5f3482cae350f79d5f0753bf5beef9c2d91af3c00000000")
    }

    func testMaximumOmitsInputsThatCostMoreThanTheyContribute() throws {
        let smallCoins = (0 ..< 99).map { vout in
            BitcoinSpendableUtxo(txid: Self.sourceTx, valueSats: 330, vout: Int64(vout))
        }
        let large = BitcoinSpendableUtxo(txid: String(repeating: "22", count: 32), valueSats: 1_000_000, vout: 0)
        let selector = BitcoinUtxoSelector()
        let sweep = try selector.sweep(feeRateSatPerVbyte: 1_000, utxos: smallCoins + [large])
        XCTAssertEqual(sweep.inputCount, 1)
        XCTAssertEqual(sweep.maxSendableSats, 890_000)
        let selection = try selector.select(
            amountSats: sweep.maxSendableSats, changeAddress: Self.first,
            feeRateSatPerVbyte: 1_000, utxos: smallCoins + [large]
        )
        XCTAssertEqual(selection.selectedUtxos, [large])
    }

    func testDiscoverBalanceReviewSignAndTrackBitcoin() async throws {
        let wallet = try await fixture()
        let first = try await wallet.store.address(of: wallet.id, on: Catalog.bitcoinID)
        let receive = try await wallet.store.receiveAddress(of: wallet.id, on: Catalog.bitcoinID)
        let descriptor = try await wallet.store.bitcoinDescriptor(of: wallet.id)
        XCTAssertEqual(first, Self.first)
        XCTAssertEqual(receive, try descriptor.address(change: 0, index: 1))
        XCTAssertNotEqual(receive, first)

        let balances = await wallet.network.balances(of: wallet.id, assets: [BitcoinNetworkService.assetID])
        let balance = try XCTUnwrap(balances[BitcoinNetworkService.assetID]).get()
        XCTAssertEqual(balance.transferable.units, "100000")
        XCTAssertEqual(balance.total.units, "100000")
        XCTAssertEqual(balance.locked.units, "0")

        let wrongAddress = "tb1q6rz28mcfaxtmd6v789l9rrlrusdprr9pqcpvkl"
        let validation = await wallet.network.validateRecipient(wrongAddress, on: Catalog.bitcoinID)
        guard case .wrongNetwork = validation else { return XCTFail("Accepted a testnet address") }

        let request = try payment(wallet.id)
        let prepared = await wallet.network.prepare(request)
        XCTAssertTrue(prepared.canSubmit, String(describing: prepared.issues))
        XCTAssertEqual(prepared.fee?.amount.units, "282")
        XCTAssertEqual(prepared.maxSendable?.units, "99780")
        do {
            _ = try await wallet.network.submit(request, approval: .password("invalid"))
            XCTFail("Signed Bitcoin without approval")
        } catch {
            XCTAssertEqual(error as? WalletError, .wrongPassword)
        }
        XCTAssertFalse(wallet.indexer.hasBroadcast)

        let stream = try await wallet.network.submit(request, approval: .password(password))
        let progress = try await collect(stream)
        let records = try await wallet.store.localTransfers()
        let hash = try XCTUnwrap(records.first?.item.hash)
        XCTAssertEqual(records.first?.item.status, .success)
        XCTAssertNil(records.first?.bitcoinBroadcast)
        XCTAssertEqual(records.first?.item.amount.units, "50000")
        XCTAssertEqual(progress, [
            .signed, .broadcast(hash: hash, explorerURL: records.first?.item.explorerURL),
            .included(blockHash: Self.block), .finalized
        ])
        XCTAssertTrue(wallet.indexer.hasBroadcast)
        let reservations = try await wallet.store.reservedBitcoinInputs()
        XCTAssertTrue(reservations.isEmpty)

        let page = try await wallet.network.activity(of: wallet.id, assets: [BitcoinNetworkService.assetID], before: nil, limit: 5)
        XCTAssertEqual(Set(page.items.compactMap(\.hash)), Set([hash, Self.sourceTx]))
        XCTAssertEqual(page.items.first(where: { $0.hash == Self.sourceTx })?.direction, .incoming)
        XCTAssertTrue(page.unavailable.isEmpty)
    }

    func testTheSecondIndexerServesEverythingWhileTheFirstIsDown() async throws {
        for fault in [BitcoinTestIndexer.Fault.unreachable, .status(503), .status(429), .garbage] {
            let wallet = try await fixture()
            wallet.indexer.fail("blockstream.info", with: fault)
            let id = BitcoinNetworkService.assetID
            let balances = await wallet.network.balances(of: wallet.id, assets: [id])
            XCTAssertEqual(try balances[id]?.get().transferable.units, "100000", "\(fault)")
            // Two branches of five addresses are asked at once. Then the failed service rests.
            XCTAssertLessThanOrEqual(wallet.indexer.requests(to: "blockstream.info"), 10)
            XCTAssertGreaterThan(wallet.indexer.requests(to: "mempool.space"), 40)
            let history = try await wallet.network.activity(of: wallet.id, assets: [id], before: nil, limit: 5)
            XCTAssertEqual(history.items.map(\.hash), [Self.sourceTx])
            XCTAssertTrue(history.unavailable.isEmpty)
            let request = try payment(wallet.id)
            let prepared = await wallet.network.prepare(request)
            XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
            let stream = try await wallet.network.submit(request, approval: .password(password))
            let progress = try await collect(stream)
            XCTAssertEqual(progress.last, .finalized)
            XCTAssertLessThanOrEqual(wallet.indexer.requests(to: "blockstream.info"), 12)
            try removeStorage(directory)
        }
    }

    /// A wallet has at least 40 addresses to ask about.
    func testABackupThatAsksForPausesStillServesTheWholeWallet() async throws {
        let wallet = try await fixture(), id = BitcoinNetworkService.assetID
        wallet.indexer.fail("blockstream.info", with: .unreachable)
        wallet.indexer.fail("mempool.space", with: .limited(answers: 21, seconds: 1))
        let balances = await wallet.network.balances(of: wallet.id, assets: [id])
        XCTAssertEqual(try balances[id]?.get().total.units, "100000")
        XCTAssertGreaterThan(wallet.indexer.refusals, 0)
        // Ten requests are on their way at once. After a refusal nothing more is asked until the pause is over.
        XCTAssertLessThanOrEqual(wallet.indexer.refusals, 10 * wallet.indexer.pauses)
        let history = try await wallet.network.activity(of: wallet.id, assets: [id], before: nil, limit: 5)
        XCTAssertEqual(history.items.map(\.hash), [Self.sourceTx])
        XCTAssertTrue(history.unavailable.isEmpty)
    }

    /// mempool.space gives about 21 answers and refuses without naming a time. Asking on makes it refuse for longer.
    func testAServiceThatRefusesWithoutNamingATimeIsLeftAlone() async throws {
        let wallet = try await fixture(), id = BitcoinNetworkService.assetID
        wallet.indexer.fail("blockstream.info", with: .unreachable)
        wallet.indexer.fail("mempool.space", with: .status(429))
        let first = await wallet.network.balances(of: wallet.id, assets: [id])
        XCTAssertThrowsError(try XCTUnwrap(first[id]).get())
        let asked = wallet.indexer.requests(to: "mempool.space")
        XCTAssertLessThanOrEqual(asked, 10)
        let second = await wallet.network.balances(of: wallet.id, assets: [id])
        XCTAssertThrowsError(try XCTUnwrap(second[id]).get())
        XCTAssertEqual(wallet.indexer.requests(to: "mempool.space"), asked, "It is not asked again so soon")
        // The first service is still tried, and serves the wallet as soon as it is back.
        wallet.indexer.fail("blockstream.info", with: nil)
        let third = await wallet.network.balances(of: wallet.id, assets: [id])
        XCTAssertEqual(try third[id]?.get().total.units, "100000")
        XCTAssertEqual(wallet.indexer.requests(to: "mempool.space"), asked)
    }

    func testAPauseLongerThanAReadMayWaitIsAnErrorAndNeverAZeroBalance() async throws {
        let wallet = try await fixture(), id = BitcoinNetworkService.assetID
        wallet.indexer.fail("blockstream.info", with: .unreachable)
        wallet.indexer.fail("mempool.space", with: .limited(answers: 21, seconds: 3_600))
        let began = ContinuousClock.now
        let balances = await wallet.network.balances(of: wallet.id, assets: [id])
        XCTAssertThrowsError(try XCTUnwrap(balances[id]).get())
        XCTAssertLessThan(ContinuousClock.now - began, BitcoinIndexer.patience, "It does not wait for a pause that it cannot sit out")
    }

    func testAServiceThatAskedForAPauseIsLeftAloneAndThenPreferredToAFailedOne() {
        let order = BitcoinIndexerOrder(), now = ContinuousClock.now
        let usual = BitcoinIndexerNetwork.mainnet.baseURLs, backup = usual[1]
        XCTAssertNil(order.pausedUntil(backup, at: now))
        XCTAssertNil(order.repeats(backup, at: now), "A service that never refused has simply failed")
        order.failed(usual[0], at: now)
        order.refused(backup, pause: .seconds(4), at: now)
        XCTAssertEqual(order.endpoints(at: now), [backup, usual[0]])
        XCTAssertEqual(order.pausedUntil(backup, at: now), now.advanced(by: .seconds(4)))
        // One more pause for a request that is dropped just after the first one. Then it counts as down.
        let after = now.advanced(by: .seconds(5))
        XCTAssertNil(order.pausedUntil(backup, at: after))
        XCTAssertEqual(order.repeats(backup, at: after), now.advanced(by: .seconds(8)))
        XCTAssertNil(order.repeats(backup, at: now.advanced(by: .seconds(8))))
        order.refused(backup, pause: nil, at: now)
        XCTAssertEqual(order.pausedUntil(backup, at: now), now.advanced(by: BitcoinIndexerOrder.pause))
        // A service that only asked for a pause comes after one that did not.
        order.answered(usual[0])
        XCTAssertEqual(order.endpoints(at: now), usual)
        order.refused(usual[0], pause: nil, at: now)
        order.answered(backup)
        XCTAssertEqual(order.endpoints(at: now.advanced(by: BitcoinIndexerOrder.rest)), usual)
    }

    func testFailedIndexersAreAnErrorAndNeverAZeroBalance() async throws {
        let wallet = try await fixture()
        let id = BitcoinNetworkService.assetID
        for host in ["blockstream.info", "mempool.space"] { wallet.indexer.fail(host, with: .status(500)) }
        let balances = await wallet.network.balances(of: wallet.id, assets: [id])
        XCTAssertThrowsError(try XCTUnwrap(balances[id]).get())
        let history = try await wallet.network.activity(of: wallet.id, assets: [id], before: nil, limit: 5)
        XCTAssertNotNil(history.unavailable[Catalog.bitcoinID])
        let prepared = await wallet.network.prepare(try payment(wallet.id))
        XCTAssertFalse(prepared.canSubmit)
        XCTAssertNil(prepared.maxSendable)
        // Both services rest now. They are still asked.
        for host in ["blockstream.info", "mempool.space"] { wallet.indexer.fail(host, with: nil) }
        let again = await wallet.network.balances(of: wallet.id, assets: [id])
        XCTAssertEqual(try again[id]?.get().total.units, "100000")
    }

    /// Blockstream lists 25 payments on a page. On 2026-12-31 mempool.space listed 50 on one of its first pages.
    func testHistoryIsReadToTheEndWhateverThePageSize() async throws {
        for sizes in [[25, 25, 25, 5], [50, 25, 5], [10, 10, 10], [25], [3]] {
            let wallet = try await fixture()
            wallet.indexer.list(pages: sizes)
            let page = try await wallet.network.activity(of: wallet.id, assets: [BitcoinNetworkService.assetID], before: nil, limit: 200)
            XCTAssertEqual(Set(page.items.compactMap(\.hash)).count, sizes.reduce(0, +), "Pages of \(sizes)")
            XCTAssertTrue(page.unavailable.isEmpty)
            try removeStorage(directory)
        }
    }

    func testAFailedIndexerIsAskedLastForAWhile() {
        let order = BitcoinIndexerOrder(), now = ContinuousClock.now
        let usual = BitcoinIndexerNetwork.mainnet.baseURLs
        XCTAssertEqual(usual.compactMap(\.host), ["blockstream.info", "mempool.space"])
        XCTAssertEqual(order.endpoints(at: now), usual)
        order.failed(usual[0], at: now)
        XCTAssertEqual(order.endpoints(at: now), usual.reversed())
        XCTAssertEqual(order.endpoints(at: now.advanced(by: BitcoinIndexerOrder.rest)), usual)
        order.failed(usual[1], at: now)
        XCTAssertEqual(order.endpoints(at: now), usual)
        order.answered(usual[1])
        XCTAssertEqual(order.endpoints(at: now), usual.reversed())
    }

    func testImmatureCoinbaseIsExcludedUntilSpendable() async throws {
        let wallet = try await fixture()
        wallet.indexer.fundWithCoinbase()
        let id = BitcoinNetworkService.assetID
        let initial = await wallet.network.balances(of: wallet.id, assets: [id])
        let immature = try XCTUnwrap(initial[id]).get()
        XCTAssertEqual(immature.total.units, "100000")
        XCTAssertEqual(immature.transferable.units, "0")
        XCTAssertEqual(immature.locked.units, "100000")

        wallet.indexer.advanceTip()
        let after = await wallet.network.balances(of: wallet.id, assets: [id])
        let mature = try XCTUnwrap(after[id]).get()
        XCTAssertEqual(mature.transferable.units, "100000")
    }

    func testAmbiguousBroadcastRemainsReservedAfterReopening() async throws {
        let wallet = try await fixture()
        wallet.indexer.makeBroadcastAmbiguous()
        let request = try payment(wallet.id)
        let prepared = await wallet.network.prepare(request)
        XCTAssertTrue(prepared.canSubmit)
        let stream = try await wallet.network.submit(request, approval: .password(password))
        let progress = try await collect(stream)
        guard case .outcomeUnknown? = progress.last else { return XCTFail("Lost reply reported a definitive outcome") }

        let reopened = EngineStore(configuration: wallet.configuration)
        try await reopened.unlock(.password(password))
        let network = NetworkServices(store: reopened, session: wallet.configuration.urlSession)
        let reservations = try await reopened.reservedBitcoinInputs()
        XCTAssertEqual(reservations, [.init(txid: Self.sourceTx, vout: 1)])
        // The review still opens, since only confirming it tells the user what stops the account.
        let next = await network.prepare(request), sent = wallet.indexer.submittedBytes
        XCTAssertTrue(next.canSubmit)
        do {
            _ = try await network.submit(request, approval: .password(password))
            XCTFail("A second payment was signed")
        } catch { XCTAssertEqual(Stop(error)?.reasons, [.mayStillLand]) }
        XCTAssertEqual(Set(wallet.indexer.submittedBytes), Set(sent))

        wallet.indexer.confirmConflict()
        let page = try await network.activity(of: wallet.id, assets: [BitcoinNetworkService.assetID], before: nil, limit: 5)
        XCTAssertEqual(page.items.first(where: { $0.direction == .outgoing })?.status, .failed)
        let released = try await reopened.reservedBitcoinInputs()
        XCTAssertTrue(released.isEmpty)
    }

    func testReconciliationResubmitsOnlyTheApprovedSignedBytes() async throws {
        let wallet = try await fixture()
        wallet.indexer.makeBroadcastAmbiguous()
        let request = try payment(wallet.id)
        let prepared = await wallet.network.prepare(request)
        XCTAssertTrue(prepared.canSubmit)
        let stream = try await wallet.network.submit(request, approval: .password(password))
        _ = try await collect(stream)

        let signed = try XCTUnwrap(wallet.indexer.submittedBytes.first)
        let pending = try await wallet.store.localTransfers()
        let ciphertext = try XCTUnwrap(pending.first?.bitcoinBroadcast)
        XCTAssertNil(ciphertext.range(of: signed))

        let updatedPassword = "Updated-Public-Test-Password-2026"
        try await wallet.store.changePassword(current: password, new: updatedPassword)
        wallet.indexer.acceptBroadcasts()
        let reopened = EngineStore(configuration: wallet.configuration)
        try await reopened.unlock(.password(updatedPassword))
        let network = NetworkServices(store: reopened, session: wallet.configuration.urlSession)
        for _ in 0 ..< 20 {
            let page = try await network.activity(
                of: wallet.id, assets: [BitcoinNetworkService.assetID], before: nil, limit: 5
            )
            if page.items.contains(where: { $0.direction == .outgoing && $0.status == .success }) {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        let finished = try await reopened.localTransfers()
        XCTAssertEqual(finished.first?.item.status, .success)
        XCTAssertNil(finished.first?.bitcoinBroadcast)
        XCTAssertGreaterThan(wallet.indexer.submittedBytes.count, 2)
        XCTAssertEqual(Set(wallet.indexer.submittedBytes), [signed])
    }

    private func payment(_ id: WalletID) throws -> TransferRequest {
        TransferRequest(
            walletID: id, assetID: BitcoinNetworkService.assetID, recipient: Self.recipient,
            amount: try BitcoinNetworkService.amount(50_000)
        )
    }

    private func collect(_ stream: AsyncThrowingStream<TransferProgress, Error>) async throws -> [TransferProgress] {
        var progress: [TransferProgress] = []
        for try await update in stream { progress.append(update) }
        return progress
    }

    private func fixture() async throws -> (
        store: EngineStore, network: NetworkServices, id: WalletID,
        configuration: WalletEngineConfiguration, indexer: BitcoinTestIndexer
    ) {
        let indexer = BitcoinTestIndexer()
        BitcoinTestURLProtocol.install(indexer)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [BitcoinTestURLProtocol.self]
        let configuration = WalletEngineConfiguration(
            storageDirectory: directory,
            keychainService: directory.lastPathComponent,
            urlSession: URLSession(configuration: cfg)
        )
        let store = EngineStore(configuration: configuration)
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(
            name: "Bitcoin fixture",
            source: .mnemonic(words: Self.words.split(separator: " ").map(String.init), options: .init())
        )
        let network = NetworkServices(
            store: store, session: configuration.urlSession,
            tracking: .init(bitcoinDeadline: 2, firstDelay: 0.01, maximumDelay: 0.02)
        )
        return (store, network, wallet.id, configuration, indexer)
    }
}

private final class BitcoinTestIndexer: @unchecked Sendable {
    private let lock = NSLock()
    private var broadcasts = [Data]()
    private var accepted = false
    private var ambiguous = false
    private var conflict = false
    private var coinbase = false
    private var funded = BitcoinTests.first
    func fund(_ address: String) { lock.withLock { funded = address } }
    private var tip = 900_000
    var submittedBytes: [Data] { lock.withLock { broadcasts } }
    var hasBroadcast: Bool { !submittedBytes.isEmpty }

    private var pages: [Int] = []
    func list(pages: [Int]) { lock.withLock { self.pages = pages } }

    enum Fault { case unreachable, garbage, status(Int), limited(answers: Int, seconds: Int) }
    /// The answers a limited service has given since its last pause, and when that pause ends.
    private var given = 0
    private var resumes = Date.distantPast
    private var counts = (refusals: 0, pauses: 0)
    var refusals: Int { lock.withLock { counts.refusals } }
    var pauses: Int { lock.withLock { counts.pauses } }

    private func isRefused(_ answers: Int, _ seconds: Int) -> Bool {
        lock.withLock {
            if Date() < resumes { counts.refusals += 1; return true }
            guard given == answers else { given += 1; return false }
            (given, resumes) = (0, Date().addingTimeInterval(Double(seconds)))
            counts.refusals += 1
            counts.pauses += 1
            return true
        }
    }
    private var faults: [String: Fault] = [:]
    private var hosts: [String: Int] = [:]
    func fail(_ host: String, with fault: Fault?) { lock.withLock { faults[host] = fault } }
    func requests(to host: String) -> Int { lock.withLock { hosts[host] ?? 0 } }

    func makeBroadcastAmbiguous() { lock.withLock { ambiguous = true } }
    func acceptBroadcasts() { lock.withLock { ambiguous = false } }
    func confirmConflict() { lock.withLock { conflict = true } }
    func fundWithCoinbase() { lock.withLock { coinbase = true } }
    func advanceTip() { lock.withLock { tip = 900_098 } }

    struct Limited: Error { let seconds: Int }

    func respond(_ request: URLRequest) throws -> (Int, Data) {
        let path = try XCTUnwrap(request.url).path, host = try XCTUnwrap(request.url?.host)
        switch lock.withLock({ hosts[host, default: 0] += 1; return faults[host] }) {
        case .unreachable?: throw URLError(.timedOut)
        case .garbage?: return (200, Data("<html>".utf8))
        case let .status(code)?: return (code, Data())
        case let .limited(answers, seconds)?: if isRefused(answers, seconds) { throw Limited(seconds: seconds) }
        case nil: break
        }
        let parts = path.split(separator: "/").map(String.init)
        let hash = String(repeating: "aa", count: 32)
        let (coinbase, tip, funded, pages) = lock.withLock { (coinbase, tip, funded, pages) }
        let confirmed: [String: Any] = [
            "confirmed": true, "block_hash": BitcoinTests.block,
            "block_height": coinbase ? 899_999 : 800_000, "block_time": 1_700_000_000
        ]
        let inputs: [[String: Any]] = coinbase ? [["is_coinbase": true]] :
            [["is_coinbase": false, "prevout": ["scriptpubkey_address": BitcoinTests.recipient, "value": 101_000]]]
        let incoming: [String: Any] = [
            "txid": BitcoinTests.sourceTx, "status": confirmed, "fee": 1_000,
            "vin": inputs,
            "vout": [["scriptpubkey_address": funded, "value": 100_000]]
        ]
        if path.hasSuffix("/block/" + BitcoinTests.block) {
            return (200, try json([
                "id": BitcoinTests.block, "height": coinbase ? 899_999 : 800_000, "mediantime": 1_699_999_000
            ]))
        }
        if path.hasSuffix("/blocks/tip/height") { return (200, Data(String(tip).utf8)) }
        if path.hasSuffix("/fee-estimates") { return (200, try json(["1": 2.5, "2": 2])) }
        if parts.count >= 3, parts[1] == "address" {
            let active = parts[2] == funded
            if active, !pages.isEmpty, parts.dropFirst(3).starts(with: ["txs", "chain"]) {
                let ids = (0 ..< pages.reduce(0, +)).map { String(format: "%064x", 9999 - $0) }
                let start = parts.count == 6 ? (ids.firstIndex(of: parts[5]) ?? ids.count) + 1 : 0
                var end = 0
                for size in pages where end <= start { end += size }
                return (200, try json(ids[min(start, ids.count) ..< max(end, min(start, ids.count))].map { id in
                    incoming.merging(["txid": id]) { $1 }
                }))
            }
            switch parts.dropFirst(3).joined(separator: "/") {
            case "":
                let empty = stats(tx: 0, funded: 0)
                return (200, try json([
                    "address": parts[2], "chain_stats": active ? stats(tx: max(1, pages.reduce(0, +)), funded: 100_000) : empty,
                    "mempool_stats": empty
                ]))
            case "utxo":
                let output: [String: Any] = ["txid": BitcoinTests.sourceTx, "vout": 1, "value": 100_000, "status": confirmed]
                return (200, try json(active ? [output] : []))
            case "txs/chain": return (200, try json(active ? [incoming] : []))
            default: break
            }
        }
        if request.httpMethod == "POST", path.hasSuffix("/tx") {
            let bytes = try XCTUnwrap(Self.body(request))
            let hex = String(decoding: bytes, as: UTF8.self)
            XCTAssertTrue(hex.hasPrefix("020000000001"))
            let rejected = lock.withLock {
                broadcasts.append(bytes)
                if !ambiguous { accepted = true }
                return ambiguous
            }
            if rejected { return (503, Data()) }
            // Read the actual signed transaction ID from the subsequent /tx lookup;
            // a different broadcast reply exercises the indexer's verification path.
            return (200, Data(hash.utf8))
        }
        if path.hasSuffix("/tx/" + BitcoinTests.sourceTx) { return (200, try json(incoming)) }
        if parts.count == 3, parts[1] == "tx", lock.withLock({ accepted }) {
            return (200, try json(["txid": parts[2], "status": confirmed, "fee": 282]))
        }
        if parts.count == 5, parts[3] == "outspend" {
            let competing: [String: Any] = ["spent": true, "txid": hash, "status": confirmed]
            let didConflict = lock.withLock { self.conflict }
            let result: [String: Any] = didConflict ? competing : ["spent": false]
            return (200, try json(result))
        }
        return (404, Data())
    }

    private func stats(tx: Int, funded: Int) -> [String: Int] {
        ["tx_count": tx, "funded_txo_count": tx, "funded_txo_sum": funded, "spent_txo_count": 0, "spent_txo_sum": 0]
    }

    private func json(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }

    private static func body(_ request: URLRequest) throws -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let size = stream.read(&buffer, maxLength: buffer.count)
            if size == 0 { return data }
            if size < 0 { throw URLError(.cannotDecodeRawData) }
            data.append(contentsOf: buffer.prefix(size))
        }
    }
}

private final class BitcoinTestURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var indexer: BitcoinTestIndexer?
    static func install(_ indexer: BitcoinTestIndexer) { lock.withLock { self.indexer = indexer } }
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let indexer = try XCTUnwrap(Self.lock.withLock { Self.indexer })
            var headers: [String: String]?
            let (status, bytes): (Int, Data)
            do { (status, bytes) = try indexer.respond(request) } catch let limit as BitcoinTestIndexer.Limited {
                (status, bytes, headers) = (429, Data(), ["Retry-After": String(limit.seconds)])
            }
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }

    override func stopLoading() {}
}
