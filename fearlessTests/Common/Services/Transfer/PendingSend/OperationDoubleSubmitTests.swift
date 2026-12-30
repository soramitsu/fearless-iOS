import BigInt
import IrohaCrypto
import RobinHood
import SSFExtrinsicKit
import SSFModels
import SSFPools
import SSFUtils
import XCTest
@testable import fearless

/// `author_submitExtrinsic` gives up after ten seconds although the node may have taken the extrinsic. Confirming a
/// swap, a liquidity change or a stake again must then not send a second one at the next nonce: both would execute.
///
/// Each test drives the screen's own interactor, service or strategy, with its own call, down to the node.
final class OperationDoubleSubmitTests: XCTestCase {
    private let account = Data(repeating: 0x2A, count: 32)

    override func setUp() {
        super.setUp()
        SubstratePendingSendTestJournal.reset()
    }

    override func tearDown() {
        SubstratePendingSendTestJournal.reset()
        super.tearDown()
    }

    // MARK: - Confirmed twice after a lost answer

    func testASwapIsSentOnce() async throws {
        let params = CovDSwapFixtures.params()
        let node = try TrackedOperationNode.remarks(chainId: params.soraChinAsset.chain.chainId)
        let sentCalls = RecordedCalls()
        let builder = try PolkaswapSwapCallBuilder(
            callFactory: SubstrateCallFactoryDefault(runtimeService: DummyRuntimeProvider())
        ).builder(for: params)
        let executor = PolkaswapExtrinsicExecutor(
            service: RemarkingExtrinsicService(node: node, account: account, makeBuilder: sentCalls.makeBuilder),
            signer: TrackedOperationSigner()
        )
        let interactor = PolkaswapSwapConfirmationInteractor(
            params: params,
            submissionAuthorizer: SwapAuthorizer(builder: builder, executor: executor),
            mutationsEnabled: { true },
            disclaimerAccepted: { true }
        )
        let output = CovDSwapResultSpy()
        interactor.setup(with: output)

        try await assertSentOnce(on: node, confirm: interactor.submit) { output.results }

        XCTAssertEqual(sentCalls.names, ["swap"], "One swap was built")
    }

    func testAddingLiquidityIsSentOnce() async throws {
        let fixture = try ReviewedPoolFixture()
        fixture.addPosition()
        try await assertLiquidityIsSentOnce(fixture, operation: fixture.supply(), call: "PoolXYK.deposit_liquidity")
    }

    func testRemovingLiquidityIsSentOnce() async throws {
        let fixture = try ReviewedPoolFixture()
        fixture.addPosition()
        try await assertLiquidityIsSentOnce(fixture, operation: fixture.withdraw(), call: "PoolXYK.withdraw_liquidity")
    }

    func testBondingMoreOnTheRelayStrategyIsSentOnce() async throws {
        let screen = try StakingScreen(account: account)
        let state = StakingBondMoreConfirmationRelaychainViewModelState(
            chainAsset: screen.chainAsset, wallet: screen.wallet, amount: 1,
            dataValidatingFactory: screen.validating, callFactory: screen.calls
        )
        let output = BondMoreConfirmationOutput()
        state.setStateListener(output)
        let strategy = StakingBondMoreConfirmationRelaychainStrategy(
            stakingLocalSubscriptionFactory: screen.kit.subscriptions,
            accountInfoSubscriptionAdapter: screen.kit.accountInfo,
            chainAsset: screen.chainAsset,
            wallet: screen.wallet,
            extrinsicService: screen.node.makeService(account: account),
            feeProxy: screen.kit.feeProxy,
            runtimeService: screen.node.runtime,
            operationManager: screen.kit.operations,
            accountRepository: screen.kit.walletRepository,
            connection: screen.node,
            keystore: screen.keystore,
            signingWrapper: TrackedOperationSigner(),
            output: state,
            callFactory: screen.calls
        )

        try await assertSentOnce(on: screen.node, confirm: { strategy.submit(builderClosure: state.builderClosure) }) {
            output.submissions
        }
    }

    func testBondingMoreInAPoolIsSentOnce() async throws {
        let screen = try StakingScreen(account: account)
        let state = StakingBondMoreConfirmationPoolViewModelState(
            chainAsset: screen.chainAsset, wallet: screen.wallet, amount: 1,
            dataValidatingFactory: screen.validating, callFactory: screen.calls
        )
        let output = BondMoreConfirmationOutput()
        state.setStateListener(output)
        let strategy = StakingBondMoreConfirmationPoolStrategy(
            accountInfoSubscriptionAdapter: screen.kit.accountInfo,
            chainAsset: screen.chainAsset,
            wallet: screen.wallet,
            extrinsicService: screen.node.makeService(account: account),
            feeProxy: screen.kit.feeProxy,
            runtimeService: screen.node.runtime,
            operationManager: screen.kit.operations,
            connection: screen.node,
            keystore: screen.keystore,
            signingWrapper: TrackedOperationSigner(),
            output: state,
            eventCenter: screen.kit.eventCenter,
            logger: CovCUBLoggerSpy(),
            callFactory: screen.calls
        )

        try await assertSentOnce(on: screen.node, confirm: { strategy.submit(builderClosure: state.builderClosure) }) {
            output.submissions
        }
    }

    func testUnbondingOnTheRelayStrategyIsSentOnce() async throws {
        let screen = try StakingScreen(account: account)
        let unbond = try await RelayUnbond(screen: screen, test: self)

        try await assertSentOnce(on: screen.node, confirm: unbond.confirm) { unbond.output.submissions }
    }

    func testUnbondingFromAPoolIsSentOnce() async throws {
        let screen = try StakingScreen(account: account)
        let state = StakingUnbondConfirmPoolViewModelState(
            chainAsset: screen.chainAsset, wallet: screen.wallet, dataValidatingFactory: screen.validating,
            inputAmount: 1, callFactory: screen.calls
        )
        let output = CovCUBUnbondConfirmListenerSpy()
        state.setStateListener(output)
        let strategy = StakingUnbondConfirmPoolStrategy(
            output: state,
            accountInfoSubscriptionAdapter: screen.kit.accountInfo,
            runtimeService: screen.node.runtime,
            operationManager: screen.kit.operations,
            feeProxy: screen.kit.feeProxy,
            chainAsset: screen.chainAsset,
            wallet: screen.wallet,
            connection: screen.node,
            keystore: screen.keystore,
            extrinsicService: screen.node.makeService(account: account),
            signingWrapper: TrackedOperationSigner(),
            eventCenter: screen.kit.eventCenter,
            stakingLocalSubscriptionFactory: screen.kit.subscriptions,
            callFactory: screen.calls
        )

        try await assertSentOnce(on: screen.node, confirm: { strategy.submit(builderClosure: state.builderClosure) }) {
            output.submissions
        }
    }

    func testRebondingIsSentOnce() async throws {
        let screen = try StakingScreen(account: account)
        let state = StakingRebondConfirmationRelaychainViewModelState(
            chainAsset: screen.chainAsset, wallet: screen.wallet, logger: CovCUBLoggerSpy(),
            variant: .custom(amount: 1), dataValidatingFactory: screen.validating, callFactory: screen.calls
        )
        let output = RebondResults()
        state.setStateListener(output)
        let strategy = StakingRebondConfirmationRelaychainStrategy(
            stakingLocalSubscriptionFactory: screen.kit.subscriptions,
            accountInfoSubscriptionAdapter: screen.kit.accountInfo,
            chainAsset: screen.chainAsset,
            wallet: screen.wallet,
            extrinsicService: screen.node.makeService(account: account),
            feeProxy: screen.kit.feeProxy,
            runtimeService: screen.node.runtime,
            operationManager: screen.kit.operations,
            keystore: screen.keystore,
            connection: screen.node,
            accountRepository: screen.kit.walletRepository,
            output: state,
            callFactory: screen.calls
        )
        // The screen signs for the controller it finds, with a service of its own.
        let stash = try screen.stash()
        await MainActor.run { strategy.handleStashItem(result: .success(stash), for: stash.stash) }
        await eventually("the controller is found") { output.providedAccounts > 0 && screen.kit.accountInfo.subscribedAccounts.count == 1 }
        await settleMainQueue()

        try await assertSentOnce(on: screen.node, confirm: { strategy.submit(builderClosure: state.builderClosure) }) {
            output.submissions
        }
    }

    /// Staking on an Asset Hub as it is, through the route the staking screens use there.
    func testAnAssetHubOperationIsSentOnce() async throws {
        let node = try TrackedOperationNode.assetHub()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        assertUnknown(await submit(calls.bondExtra(amount: 5), on: node, answer: .lose), try node.hash(at: 0))
        assertHeld(await submit(calls.bondExtra(amount: 5), on: node))
        XCTAssertEqual(node.taken.count, 1)
    }

    // MARK: - One account, any operation, any wallet

    func testAnOperationOfAnotherKindWaitsForTheLostOne() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        let first = await submit(calls.bondExtra(amount: 5), on: node, answer: .lose)
        assertUnknown(first, try node.hash(at: 0))

        for call in [calls.unbond(amount: 5), calls.rebond(amount: 5), calls.claimPoolRewards(), calls.chill()] {
            assertHeld(await submit(call, on: node))
        }

        XCTAssertEqual(node.taken.count, 1)
        // Another account of the chain is not held.
        let other = await submit(calls.unbond(amount: 5), on: node, account: Data(repeating: 0x2B, count: 32))
        XCTAssertNoThrow(try other.get())
    }

    /// The gate also holds while the first submission is still waiting for its answer, for the full ten seconds.
    func testASecondOperationDuringTheTimeoutAndAfterItIsNotSent() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        node.answer = .silence
        async let first = submit(calls.bondExtra(amount: 5), on: node, answer: .silence)
        await eventually("the first extrinsic is taken") { node.taken.count == 1 }

        assertHeld(await submit(calls.bondExtra(amount: 5), on: node, answer: .hash))
        assertUnknown(await first, try node.hash(at: 0))
        assertHeld(await submit(calls.bondExtra(amount: 5), on: node, answer: .hash))

        XCTAssertEqual(node.taken.count, 1)
    }

    func testAnOperationWaitsForALostTransferAndATransferForALostOperation() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        let transfers = TransferScreen(chainId: node.chainId, account: account)

        // The transfer is lost: the operation waits, until the finalized nonce shows what became of the transfer.
        transfers.extrinsic.submitted = .failure(JSONRPCEngineError.submissionOutcomeUnknown)
        assertUnknown(await transfers.send(), transfers.extrinsic.draft.extrinsicHash)
        assertHeld(await submit(calls.unbond(amount: 5), on: node))
        XCTAssertTrue(node.taken.isEmpty)
        node.finalizedNonce = transfers.extrinsic.draft.nonce + 1
        assertSettled(await submit(calls.unbond(amount: 5), on: node), transfers.extrinsic.draft.extrinsicHash)
        PendingSendReceipts.seen(hash: transfers.extrinsic.draft.extrinsicHash)

        // The operation is lost: the transfer waits.
        assertUnknown(await submit(calls.unbond(amount: 5), on: node, answer: .lose), try node.hash(at: 0))
        transfers.extrinsic.submitted = .success("0xsent")
        transfers.extrinsic.events = []
        transfers.extrinsic.nextNonce = .success(TrackedOperationNode.firstNonce)
        assertHeld(await transfers.send())
        XCTAssertFalse(transfers.extrinsic.events.contains("submit"), "No transfer left the app")
    }

    /// The watched submission of a cross-chain transfer passes the same gate.
    func testAWatchedSubmissionIsHeldToo() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        node.answer = .lose
        assertUnknown(await submitAndWatch(calls.bondExtra(amount: 5), on: node), try node.hash(at: 0))

        node.answer = .hash
        assertHeld(await submitAndWatch(calls.bondExtra(amount: 5), on: node))
        assertHeld(await submit(calls.bondExtra(amount: 5), on: node))
        XCTAssertEqual(node.taken.count, 1)
    }

    /// The same account imported into two wallets has one nonce sequence: what one wallet lost holds the other.
    func testASecondWalletWithTheSameAccountWaits() async throws {
        let node = try TrackedOperationNode.staking()
        let first = try await RelayUnbond(screen: StakingScreen(account: account, node: node), test: self)
        let second = try await RelayUnbond(screen: StakingScreen(account: account, node: node), test: self)
        XCTAssertNotEqual(first.screen.wallet.metaId, second.screen.wallet.metaId)

        node.answer = .lose
        await MainActor.run(body: first.confirm)
        await eventually("the first wallet hears") { first.output.submissions.count == 1 }
        node.answer = .hash
        await MainActor.run(body: second.confirm)
        await eventually("the second wallet hears") { second.output.submissions.count == 1 }

        assertHeld(try XCTUnwrap(second.output.submissions.last))
        XCTAssertEqual(node.taken.count, 1)
    }

    // MARK: - Settling

    func testAFinalizedNonceReportsTheLostOperationUntilThatWasSeenAndTheNextOneGoes() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        _ = await submit(calls.bondExtra(amount: 5), on: node, answer: .lose)

        // The pool already counts it (its index moved), but no finalized block does.
        assertHeld(await submit(calls.bondExtra(amount: 5), on: node))
        node.finalizedNonce = TrackedOperationNode.firstNonce + 1

        for _ in 0 ..< 2 {
            assertSettled(await submit(calls.bondExtra(amount: 5), on: node), try node.hash(at: 0))
        }
        XCTAssertEqual(node.taken.count, 1, "The attempts that report it send nothing")
        PendingSendReceipts.seen(hash: try node.hash(at: 0))
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
        let next = await submit(calls.bondExtra(amount: 5), on: node)
        XCTAssertEqual(try next.get(), try node.hash(at: 1))
    }

    /// The node took the operation, and its sheet was pulled down before the answer. Nobody was told: the next
    /// operation, of any kind, says so and sends nothing.
    func testAnOperationWhoseResultNobodySawIsToldBeforeTheNextOne() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        let hash = try await submit(calls.bondExtra(amount: 5), on: node).get()

        assertHeld(await submit(calls.bondExtra(amount: 5), on: node))
        node.finalizedNonce = TrackedOperationNode.firstNonce + 1
        for call in [calls.bondExtra(amount: 5), calls.unbond(amount: 5)] {
            assertSettled(await submit(call, on: node), hash)
        }
        XCTAssertEqual(node.taken.count, 1, "The bond was made once")

        PendingSendReceipts.seen(hash: hash)
        _ = try await submit(calls.bondExtra(amount: 5), on: node).get()
        XCTAssertEqual(node.taken.count, 2)
    }

    // MARK: - Cross-chain transfers

    /// The node answers a watched extrinsic with a subscription id. A transfer it took, whose receipt never appeared,
    /// was forgotten: a transfer of another amount, or a stake, went out without a word about it.
    func testACrossChainTransferNobodySawIsToldBeforeTheNextOne() async throws {
        let node = try TrackedOperationNode.remarks(chainId: String(repeating: "ab", count: 32))
        let bridge = try CrossChainScreen(node: node, account: account, test: self)

        let first = try await bridge.send(amount: 5, outcome: .unknown)
        let hash = try node.hash(at: 0)
        XCTAssertEqual(try first.get(), .unconfirmed(extrinsicHash: hash))

        assert(try await bridge.send(amount: 6, outcome: .unknown), .priorSendUnresolved(canReplace: false))
        node.finalizedNonce = TrackedOperationNode.firstNonce + 1
        assertSettled(await submit(try TrackedOperationNode.remark(), on: node), hash)
        let stopped = try await bridge.send(amount: 6, outcome: .unknown)
        assert(stopped, .priorSendSucceeded(hash: hash))
        XCTAssertEqual(node.taken.count, 1, "The burn was made once")
        XCTAssertTrue(try bridge.unresolved(amount: 6).isEmpty, "The stopped transfer left no record of its own")

        guard case let .failure(error) = stopped else { return }
        await MainActor.run {
            (error as? PendingSendError)?.sheetViewModel(locale: Locale(identifier: "en")).dismissCompletion?()
        }
        _ = try await bridge.send(amount: 6, outcome: .unknown).get()
        XCTAssertEqual(node.taken.count, 2)
    }

    /// The receipt names the hash of the record, so a transfer whose receipt was seen stops nothing. One that failed
    /// on the chain moved nothing: whether or not somebody saw that, nobody is told that it went through.
    func testACrossChainTransferWhoseEndIsKnownHoldsNobody() async throws {
        let node = try TrackedOperationNode.remarks(chainId: String(repeating: "ab", count: 32))
        let bridge = try CrossChainScreen(node: node, account: account, test: self)

        let included = try await bridge.send(amount: 5, outcome: .succeeded(blockHash: "0xblock")).get()
        XCTAssertEqual(included, .awaitingBridge(extrinsicHash: try node.hash(at: 0)))
        XCTAssertEqual(try PendingSendJournals.substrate.onlyRecord()?.hash, try node.hash(at: 0))
        try PendingSendReceipts.seen(hash: node.hash(at: 0))

        let failed = try await bridge.send(amount: 6, outcome: .failed(blockHash: "0xblock"))
        XCTAssertThrowsError(try failed.get()) { error in
            XCTAssertEqual(
                error as? ReviewedCrossChainDispatchError, .extrinsicFailed(extrinsicHash: try? node.hash(at: 1))
            )
        }
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)

        node.finalizedNonce = TrackedOperationNode.firstNonce + 2
        _ = try await bridge.send(amount: 6, outcome: .unknown).get()
        XCTAssertEqual(node.taken.count, 3)
    }

    func testTheEndOfTheMortalEraReleasesTheAccount() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        _ = await submit(calls.bondExtra(amount: 5), on: node, answer: .lose)
        let record = try XCTUnwrap(PendingSendJournals.substrate.onlyRecord())
        let end = try XCTUnwrap(record.mortalityEndBlock)
        XCTAssertGreaterThan(end, TrackedOperationNode.firstFinalizedBlock)
        XCTAssertEqual(record.nonce, TrackedOperationNode.firstNonce)

        node.finalizedBlock = end
        assertHeld(await submit(calls.bondExtra(amount: 5), on: node))
        node.finalizedBlock = end + 1

        let next = await submit(calls.bondExtra(amount: 5), on: node)
        XCTAssertEqual(try next.get(), try node.hash(at: 1))
    }

    func testARefusedOperationKeepsTheNodesErrorAndHoldsNothing() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        let refusal = SSFUtils.JSONRPCError(message: "Invalid Transaction", code: 1010, data: "Inability to pay some fees")

        let refused = await submit(calls.bondExtra(amount: 5), on: node, answer: .refuse(refusal))
        XCTAssertThrowsError(try refused.get()) { error in
            XCTAssertEqual((error as? SSFUtils.JSONRPCError)?.code, 1010)
        }
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
        let next = await submit(calls.bondExtra(amount: 5), on: node)
        try PendingSendReceipts.seen(hash: next.get())

        // The node has seen a transaction with this nonce, perhaps this very one: that proves nothing.
        let stale = SSFUtils.JSONRPCError(message: "Invalid Transaction", code: 1010, data: "Transaction is outdated")
        let unproven = await submit(calls.bondExtra(amount: 5), on: node, answer: .refuse(stale))
        XCTAssertThrowsError(try unproven.get()) { error in
            guard case .outcomeUnknown = error as? PendingSendError else {
                return XCTFail("Expected an unknown outcome, got \(error)")
            }
        }
        assertHeld(await submit(calls.bondExtra(amount: 5), on: node))
    }

    func testAnOperationThatCannotBeRecordedIsNotSent() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        UserDefaults.standard.set(Data("not a journal".utf8), forKey: SubstratePendingSendTestJournal.key)

        let result = await submit(calls.bondExtra(amount: 5), on: node)

        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? PendingSendError, .priorSendCheckFailed)
        }
        XCTAssertTrue(node.taken.isEmpty)
    }

    // MARK: - Records of an earlier version

    /// Earlier versions wrote `substrate:<wallet>:<chain>:<sender>`. After the update such a record still holds the
    /// account, for transfers and for every operation, in every wallet, and is settled as it would have been.
    func testARecordOfAnEarlierVersionHoldsTheAccountAfterTheUpdate() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        let transfers = TransferScreen(chainId: node.chainId, account: account)
        try saveLegacy("0xlost", nonce: TrackedOperationNode.firstNonce, end: 164, wallet: "wallet-a", node: node)
        transfers.extrinsic.nextNonce = .success(TrackedOperationNode.firstNonce)

        assertHeld(await submit(calls.bondExtra(amount: 5), on: node))
        assertHeld(await transfers.send())
        XCTAssertTrue(node.taken.isEmpty)
        XCTAssertFalse(transfers.extrinsic.events.contains("submit"))

        node.finalizedNonce = TrackedOperationNode.firstNonce + 1
        assertSettled(await submit(calls.bondExtra(amount: 5), on: node), "0xlost")
        PendingSendReceipts.seen(hash: "0xlost")
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
        let next = await submit(calls.bondExtra(amount: 5), on: node)
        XCTAssertNoThrow(try next.get())
    }

    /// Two wallets with the account may each have recorded a send. Neither hold and neither hash is lost: the account
    /// waits for the longer one, and each included hash is reported.
    func testTwoRecordsOfAnEarlierVersionAreBothKept() async throws {
        let node = try TrackedOperationNode.staking()
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
        let nonce = TrackedOperationNode.firstNonce
        try saveLegacy("0xshort", nonce: nonce, end: 164, wallet: "wallet-a", node: node)
        try saveLegacy("0xlong", nonce: nonce, end: 228, wallet: "wallet-b", node: node)

        assertHeld(await submit(calls.bondExtra(amount: 5), on: node))
        node.finalizedBlock = 200
        assertHeld(await submit(calls.bondExtra(amount: 5), on: node))
        XCTAssertTrue(node.taken.isEmpty)
        node.finalizedBlock = 229
        let released = await submit(calls.bondExtra(amount: 5), on: node)
        XCTAssertNoThrow(try released.get())

        SubstratePendingSendTestJournal.reset()
        try saveLegacy("0xfirst", nonce: nonce, end: 500, wallet: "wallet-a", node: node)
        try saveLegacy("0xsecond", nonce: nonce + 1, end: 500, wallet: "wallet-b", node: node)
        node.finalizedNonce = nonce + 2
        assertSettled(await submit(calls.bondExtra(amount: 5), on: node), "0xfirst")
        PendingSendReceipts.seen(hash: "0xfirst")
        assertSettled(await submit(calls.bondExtra(amount: 5), on: node), "0xsecond")
        PendingSendReceipts.seen(hash: "0xsecond")
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
    }

    // MARK: - Helpers

    /// Confirms with the answer lost, then again with the node answering: one extrinsic may go out.
    private func assertSentOnce(
        on node: TrackedOperationNode,
        confirm: @escaping @MainActor () -> Void,
        file: StaticString = #filePath,
        line: UInt = #line,
        results: @escaping @MainActor () -> [Result<String, Error>]
    ) async throws {
        node.answer = .lose
        await MainActor.run(body: confirm)
        await eventually("the first confirm ends", file: file, line: line) { results().count == 1 }
        XCTAssertEqual(node.taken.count, 1, "The node took the first", file: file, line: line)

        node.answer = .hash
        await MainActor.run(body: confirm)
        await eventually("the second confirm ends", file: file, line: line) { results().count == 2 }

        XCTAssertEqual(node.taken.count, 1, "Both extrinsics would execute", file: file, line: line)
        let results = await results()
        guard results.count == 2 else { return }
        assertUnknown(results[0], try node.hash(at: 0), file: file, line: line)
        assertHeld(results[1], file: file, line: line)
    }

    private func assertLiquidityIsSentOnce(
        _ fixture: ReviewedPoolFixture,
        operation: PoolOperation,
        call: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let node = try TrackedOperationNode.remarks(chainId: fixture.chain.chainId)
        let sentCalls = RecordedCalls()
        let service = try XCTUnwrap(ReviewedPolkaswapPoolsOperationService(
            chain: fixture.chain, wallet: fixture.wallet, chainRegistry: fixture.registry, keystore: fixture.keystore,
            selectedWallet: { fixture.selected }, mutationsEnabled: { true }, disclaimerAccepted: { true },
            dependencies: ReviewedPoolServiceDependencies(
                makeExtrinsic: { account, _, _, _ in
                    RemarkingExtrinsicService(
                        node: node,
                        account: account.accountId,
                        makeBuilder: sentCalls.makePoolBuilder
                    )
                },
                makeDataService: { chain, _ in
                    fearless.PolkaswapLiquidityPoolService(
                        upstream: fixture.upstream, poolStorage: fixture.storage, chain: chain
                    )
                },
                makeAccountService: { _ in fixture.balances }
            )
        ), file: file, line: line)
        let results = Results()

        try await assertSentOnce(on: node, confirm: {
            Task {
                let result: Result<String, Error>
                do {
                    result = .success(try await service.submit(liquidityOperation: operation))
                } catch {
                    result = .failure(error)
                }
                await MainActor.run { results.values.append(result) }
            }
        }, file: file, line: line) { results.values }

        XCTAssertTrue(sentCalls.poolPaths.contains([call]), "\(sentCalls.poolPaths)", file: file, line: line)
    }

    /// Submits as a screen of the account does, each time with a service of its own.
    private func submit(
        _ call: any RuntimeCallable,
        on node: TrackedOperationNode,
        account: AccountId? = nil,
        answer: TrackedOperationNode.Answer = .hash
    ) async -> Result<String, Error> {
        node.answer = answer
        let service = node.makeService(account: account ?? self.account)
        return await withCheckedContinuation { continuation in
            service.submit({ try $0.adding(call: call) }, signer: TrackedOperationSigner(), runningIn: .main) {
                continuation.resume(returning: $0)
            }
        }
    }

    private func submitAndWatch(
        _ call: any RuntimeCallable,
        on node: TrackedOperationNode
    ) async -> Result<String, Error> {
        let service = node.makeService(account: account)
        return await withCheckedContinuation { continuation in
            service.submitAndWatch({ try $0.adding(call: call) }, signer: TrackedOperationSigner(), runningIn: .main) { result, _ in
                continuation.resume(returning: result)
            }
        }
    }

    private func saveLegacy(
        _ hash: String,
        nonce: UInt32,
        end: UInt64,
        wallet: String,
        node: TrackedOperationNode
    ) throws {
        try PendingSendJournals.substrate.save(
            SubstratePendingSendRecord(hash: hash, nonce: nonce, mortalityEndBlock: end, recordedAt: Date()),
            for: "substrate:\(wallet):\(node.chainId):\(account.toHex(includePrefix: true))"
        )
    }

    private func settleMainQueue() async {
        for _ in 0 ..< 3 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    private func assertUnknown(
        _ result: Result<String, Error>, _ hash: @autoclosure () throws -> String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        assert(result, .outcomeUnknown(hash: (try? hash()) ?? "no hash"), file: file, line: line)
    }

    private func assertHeld(_ result: Result<String, Error>, file: StaticString = #filePath, line: UInt = #line) {
        assert(result, .priorSendUnresolved(canReplace: false), file: file, line: line)
    }

    private func assertSettled(
        _ result: Result<String, Error>, _ hash: @autoclosure () throws -> String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        assert(result, .priorSendSucceeded(hash: (try? hash()) ?? "no hash"), file: file, line: line)
    }

    private func assert<Value>(
        _ result: Result<Value, Error>, _ expected: PendingSendError,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard case let .failure(error) = result else {
            return XCTFail("Expected \(expected), got \(result)", file: file, line: line)
        }
        XCTAssertEqual(error as? PendingSendError, expected, "\(error)", file: file, line: line)
    }
}

// MARK: - The screens' parts

/// What a staking strategy needs, with the wallet's account on the node's chain.
private final class StakingScreen {
    let node: TrackedOperationNode
    let wallet: fearless.MetaAccountModel
    let chainAsset: ChainAsset
    let kit: CovCUBStrategyKit
    let calls: SubstrateCallFactoryDefault
    let keystore = SeedKeystore()
    let validating = StakingDataValidatingFactory(presentable: CovCUBStakingErrorSpy())

    init(account: AccountId, node: TrackedOperationNode? = nil) throws {
        let node = try node ?? TrackedOperationNode.staking()
        self.node = node
        wallet = fearless.MetaAccountModel(
            metaId: UUID().uuidString, name: "wallet", substrateAccountId: account,
            substrateCryptoType: CryptoType.ed25519.rawValue, substratePublicKey: account,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: true, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: true, favouriteChainIds: []
        )
        let asset = CovCUBFixture.asset()
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: node.chainId, paraId: nil, name: "Asset Hub", assets: [asset],
            xcm: nil, nodes: [], addressPrefix: 42, icon: nil, iosMinAppVersion: nil, identityChain: nil
        )
        chainAsset = ChainAsset(chain: chain, asset: asset)
        kit = CovCUBStrategyKit(chainAsset: chainAsset, wallet: wallet)
        calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)
    }

    func stash() throws -> StashItem {
        CovCUBFixture.stashItem(controller: try CovCUBFixture.address(for: chainAsset, wallet: wallet))
    }
}

/// The relay unbond strategy after it found its controller: it then signs with a service it made itself.
private final class RelayUnbond {
    let screen: StakingScreen
    let output = CovCUBUnbondConfirmListenerSpy()
    private let state: StakingUnbondConfirmRelaychainViewModelState
    private let strategy: StakingUnbondConfirmRelaychainStrategy

    init(screen: StakingScreen, test: XCTestCase) async throws {
        self.screen = screen
        let state = StakingUnbondConfirmRelaychainViewModelState(
            chainAsset: screen.chainAsset, wallet: screen.wallet, dataValidatingFactory: screen.validating,
            inputAmount: 1, callFactory: screen.calls
        )
        state.setStateListener(output)
        self.state = state
        let strategy = StakingUnbondConfirmRelaychainStrategy(
            output: state,
            accountInfoSubscriptionAdapter: screen.kit.accountInfo,
            stakingLocalSubscriptionFactory: screen.kit.subscriptions,
            runtimeService: screen.node.runtime,
            operationManager: screen.kit.operations,
            feeProxy: screen.kit.feeProxy,
            chainAsset: screen.chainAsset,
            wallet: screen.wallet,
            connection: screen.node,
            keystore: screen.keystore,
            accountRepository: screen.kit.walletRepository,
            callFactory: screen.calls
        )
        self.strategy = strategy
        let stash = try screen.stash()
        await MainActor.run { strategy.handleStashItem(result: .success(stash), for: stash.stash) }
        await test.eventually("the controller is found") { state.controller != nil }
    }

    @MainActor
    func confirm() {
        strategy.submit(builderClosure: state.builderClosure)
    }
}

/// The confirmation of a cross-chain transfer, with its real executor; `System.remark` stands for the burn.
private final class CrossChainScreen {
    private let node: TrackedOperationNode
    private let account: AccountId
    private let journal: ReviewedCrossChainSubmissionJournal
    private let test: XCTestCase

    init(node: TrackedOperationNode, account: AccountId, test: XCTestCase) throws {
        self.node = node
        self.account = account
        self.test = test
        let suite = "cross-chain-\(UUID().uuidString)"
        journal = ReviewedCrossChainSubmissionJournal(
            userDefaults: try XCTUnwrap(UserDefaults(suiteName: suite)), logger: nil
        )
        test.addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }

    /// Confirms the transfer. The node takes it, and `outcome` is what the wallet sees of it on the chain.
    func send(
        amount: Int,
        outcome: ReviewedCrossChainDispatchOutcome
    ) async throws -> Result<ReviewedCrossChainSubmissionResult, Error> {
        let interactor = CrossChainConfirmationInteractor(
            teleportData: try CovHCCConfirmFixture.confirmationData(),
            submissionAuthorizer: CovHCCConfirmFixedAuthorizer(
                submission: ReviewedCrossChainAuthorizedSubmission(
                    builder: { try $0.adding(call: TrackedOperationNode.remark()) },
                    executor: ReviewedCrossChainExtrinsicExecutor(
                        service: node.makeService(account: account),
                        signer: try AuthorizedSigner(),
                        dispatchWatcher: CovHCCConfirmWatcher(result: outcome)
                    ),
                    finalGuard: {},
                    transferKey: "transfer of \(amount)",
                    intentSha256: AuthorizedSigner.intent
                )
            ),
            journal: journal,
            operationQueue: OperationQueue(),
            logger: Logger.shared,
            mutationsEnabled: { true }
        )
        let output = CovHCCConfirmInteractorOutputSpy()
        interactor.setup(with: output)
        interactor.submit(confirmingRepeat: false)
        await test.eventually("the transfer of \(amount) ends") { output.results.count == 1 }
        return try await MainActor.run { try XCTUnwrap(output.results.first) }
    }

    func unresolved(amount: Int) throws -> [ReviewedCrossChainSubmissionRecord] {
        try journal.unresolved(for: "transfer of \(amount)", now: Date())
    }
}

/// Carries the authorization a cross-chain transfer needs, for one signature.
private final class AuthorizedSigner: SigningWrapperProtocol {
    static let intent = String(repeating: "a", count: 64)
    let mutationAuthorization: MutationOperationAuthorization?

    init() throws {
        mutationAuthorization = try MutationOperationAuthorization(
            intentSha256: Self.intent, validateContext: {}, boundary: { try $0() }
        )
    }

    func sign(_ originalData: Data) throws -> IRSignatureProtocol {
        let authorization = try XCTUnwrap(mutationAuthorization)
        try authorization.withKeyAccess {}
        return try authorization.withSignature { try DummySigner(cryptoType: .sr25519).sign(originalData) }
    }
}

/// The transfers' own service, for the same account on the same chain.
private struct TransferScreen {
    let extrinsic = SubstrateTransferExtrinsicProbe()
    private let service: SubstrateTransferService
    private let asset: ChainAsset
    private let account: AccountId

    init(chainId: String, account: AccountId) {
        self.account = account
        asset = SendPresenterFixture.chainAsset(chainId: chainId, symbol: "TOK", precision: 12)
        extrinsic.sender = account
        service = SubstrateTransferService(
            extrinsicService: extrinsic,
            callFactory: SubstrateCallFactoryDefault(runtimeService: DummyRuntimeProvider()),
            signer: SubstrateTransferSignerProbe(),
            chainId: chainId
        )
    }

    func send() async -> Result<String, Error> {
        do {
            let receiver = try account.toAddress(using: .sfSubstrate(42))
            let transfer = Transfer(chainAsset: asset, amount: 10, receiver: receiver, tip: nil, appId: nil)
            return .success(try await service.submit(transfer: transfer))
        } catch {
            return .failure(error)
        }
    }
}

private struct SwapAuthorizer: PolkaswapSubmissionAuthorizing {
    let builder: ExtrinsicBuilderClosure
    let executor: PolkaswapExtrinsicExecuting

    func authorize(params _: PolkaswapPreviewParams) async throws -> PolkaswapAuthorizedSubmission {
        PolkaswapAuthorizedSubmission(builder: builder, executor: executor, finalGuard: {})
    }
}

private final class RebondResults: StakingRebondConfirmationModelStateListener {
    private(set) var submissions: [Result<String, Error>] = []
    private(set) var providedAccounts = 0

    func provideFeeViewModel() {}
    func provideAssetViewModel() {}
    func provideConfirmationViewModel() { providedAccounts += 1 }
    func didSubmitRebonding(result: Result<String, Error>) { submissions.append(result) }
    func feeParametersDidChanged() {}
}

/// The calls a submission added, by the builders it was given.
private final class RecordedCalls {
    private let lock = NSLock()
    private var builders: [CovCUBBuilderSpy] = []
    private var poolBuilders: [ReviewedPoolBuilderProbe] = []

    var names: [String] { lock.withLock { builders.flatMap(\.callNames) } }
    var poolPaths: [[String]] { lock.withLock { poolBuilders.map(\.paths) } }

    func makeBuilder() -> ExtrinsicBuilderProtocol {
        let builder = CovCUBBuilderSpy()
        lock.withLock { builders.append(builder) }
        return builder
    }

    func makePoolBuilder() -> ExtrinsicBuilderProtocol {
        let builder = ReviewedPoolBuilderProbe()
        lock.withLock { poolBuilders.append(builder) }
        return builder
    }
}

@MainActor
private final class Results {
    var values: [Result<String, Error>] = []
    nonisolated init() {}
}

/// Every key is one fixed seed.
private final class SeedKeystore: KeystoreProtocolStub, @unchecked Sendable {
    override func fetchKey(for _: String) throws -> Data {
        Data(repeating: 0x11, count: 32)
    }

    override func checkKey(for _: String) throws -> Bool {
        true
    }
}

private extension PendingSendJournal where Record == SubstratePendingSendRecord {
    /// The record of a journal that holds one, whatever its key.
    func onlyRecord() -> Record? {
        guard let data = UserDefaults.standard.data(forKey: SubstratePendingSendTestJournal.key),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let keys = Self.scopes(in: object)
        guard keys.count == 1 else {
            return nil
        }
        return try? record(for: keys[0])
    }

    private static func scopes(in object: [String: Any]) -> [String] {
        object.flatMap { key, value -> [String] in
            key.hasPrefix("substrate:") ? [key] : scopes(in: value as? [String: Any] ?? [:])
        }
    }
}
