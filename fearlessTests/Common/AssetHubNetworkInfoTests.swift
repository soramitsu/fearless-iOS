import XCTest
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
@testable import fearless

final class AssetHubNetworkInfoTests: XCTestCase {
    private let hub = "68d56f15f85d3136970ec16946040bc1752654e906147f7e43e9d539d7c3de2f"

    func testSameAssetWalletSwitchRefetchesAccountDurationAndRejectsPreviousCompletion() throws {
        let fixture = try StakingMainFixture(hasRuntime: true)
        fixture.interactor.selectedChainAsset = StakingMainFixture.makeAsset(chainId: hub)
        fixture.interactor.provideNetworkStakingInfo()
        let previous = try XCTUnwrap(fixture.manager.batches.last?.last as? BaseOperation<NetworkStakingInfo>)
        let count = fixture.network.operations.count
        fixture.select(AccountGenerator.generateMetaAccount())
        XCTAssertEqual(fixture.network.operations.count, count + 1)
        // Other account subscriptions enqueue after the network request; identify its target by type.
        let network = try XCTUnwrap(fixture.manager.batches.flatMap { $0 }.compactMap { $0 as? BaseOperation<NetworkStakingInfo> }.last)
        fixture.finish(previous, .success(StakingMainNetwork.value))
        XCTAssertTrue(fixture.output.networks.isEmpty)
        fixture.finish(network, .success(StakingMainNetwork.value))
        XCTAssertEqual(fixture.output.networks.count, 1)
    }

    func testHubNetworkRequiresAccountAndConnectionWhileLegacyUsesOriginalOperation() throws {
        let fixture = try StakingMainFixture(hasRuntime: true)
        let base = fixture.network.networkStakingOperation(for: fixture.era, runtimeService: fixture.registry.runtime)
        XCTAssertTrue(try fixture.interactor.accountNetworkStakingInfo(base, chainId: "legacy", runtime: fixture.registry.runtime).targetOperation === base.targetOperation)
        fixture.registry.hasConnection = false
        XCTAssertThrowsError(try fixture.interactor.accountNetworkStakingInfo(base, chainId: hub, runtime: fixture.registry.runtime))
        fixture.registry.hasConnection = true
        fixture.interactor.selectedAccount = nil
        XCTAssertThrowsError(try fixture.interactor.accountNetworkStakingInfo(base, chainId: hub, runtime: fixture.registry.runtime))
    }

    func testWalletSwitchAndReadFailureClearDisplayedHubPeriod() throws {
        let fixture = StakingPresenterFixture()
        fixture.presenter.didReceive(newChainAsset: StakingMainFixture.makeAsset(chainId: hub))
        fixture.presenter.didReceive(networkStakingInfo: fixture.network())
        XCTAssertNotNil(fixture.view.networkModels.last.flatMap { $0 })
        fixture.presenter.didReceive(selectedWallet: AccountGenerator.generateMetaAccount())
        XCTAssertNil(fixture.view.networkModels.last.flatMap { $0 })
        fixture.presenter.didReceive(networkStakingInfo: fixture.network())
        fixture.presenter.didReceive(networkStakingInfoError: ChainRegistryError.connectionUnavailable)
        XCTAssertNil(fixture.view.networkModels.last.flatMap { $0 })
    }

    func testAccountPeriodUsesDurationAndRoundsPartialDayUpWithoutInventingZero() throws {
        let asset = StakingMainFixture.makeAsset(chainId: hub)
        let factory = NetworkInfoViewModelFactory()
        func rendered(_ duration: TimeInterval) -> String? {
            let info = NetworkStakingInfo.relaychain(
                baseInfo: StakingMainNetwork.value.baseInfo,
                relaychainInfo: RelaychainStakingInfo(stakingDuration: StakingDuration(session: 1, era: 86400, unlocking: duration), totalStake: 1, activeNominatorsCount: 1)
            )
            return factory.createNetworkStakingInfoViewModel(with: info, chainAsset: asset, minNominatorBond: nil, priceData: nil, selectedMetaAccount: AccountGenerator.generateMetaAccount()).value(for: Locale(identifier: "en_US")).lockUpPeriod
        }
        XCTAssertEqual(rendered(86401), R.string.localizable.commonDaysFormat(format: 2, preferredLanguages: ["en"]))
        XCTAssertNil(rendered(0))
        XCTAssertNil(rendered(.nan))
    }

    func testWestendNetworkPeriodUsesHoursForTwelveHourAndFractionalDayDurations() throws {
        let asset = StakingMainFixture.makeAsset(chainId: "67f9723393ef76214df0118c34bbbd3dbebc8ed46a10973a8c969d48fe7598c9")
        let factory = NetworkInfoViewModelFactory()
        for (duration, hours) in [(43200.0, 12), (43201, 13), (86400, 24)] {
            let info = NetworkStakingInfo.relaychain(
                baseInfo: StakingMainNetwork.value.baseInfo,
                relaychainInfo: RelaychainStakingInfo(stakingDuration: StakingDuration(session: 3600, era: 21600, unlocking: duration), totalStake: 1, activeNominatorsCount: 1)
            )
            let model = factory.createNetworkStakingInfoViewModel(with: info, chainAsset: asset, minNominatorBond: nil, priceData: nil, selectedMetaAccount: AccountGenerator.generateMetaAccount()).value(for: Locale(identifier: "en_US"))
            XCTAssertEqual(model.lockUpPeriod, R.string.localizable.commonHoursFormat(format: hours, preferredLanguages: ["en"]))
        }
    }

    func testWestendUnbondSetupShowsHoursAndRejectsInvalidDuration() throws {
        let runtime = try AssetHubRuntimeFixture(name: "westend")
        let state = StakingUnbondSetupRelaychainViewModelState(
            chainAsset: StakingMainFixture.makeAsset(chainId: runtime.chainId), wallet: AccountGenerator.generateMetaAccount(),
            dataValidatingFactory: StakingValidatorFixture().factory, callFactory: SubstrateCallFactoryDefault(runtimeService: runtime)
        )
        let factory = StakingUnbondSetupRelaychainViewModelFactory()
        for (duration, hours) in [(43200.0, 12), (43201, 13), (86400, 24)] {
            state.didReceiveUnbondingTime(result: .success(duration))
            let model = try XCTUnwrap(factory.buildBondingDurationViewModel(viewModelState: state)).value(for: Locale(identifier: "en_US"))
            XCTAssertEqual(model.subtitle, R.string.localizable.commonHoursFormat(format: hours, preferredLanguages: ["en"]))
        }
        state.didReceiveUnbondingTime(result: .success(86401))
        XCTAssertEqual(factory.buildBondingDurationViewModel(viewModelState: state)?.value(for: Locale(identifier: "en_US")).subtitle, R.string.localizable.commonDaysFormat(format: 2, preferredLanguages: ["en"]))
        for duration: TimeInterval in [0, -1, .infinity, .nan] {
            state.didReceiveUnbondingTime(result: .success(duration))
            XCTAssertEqual(factory.buildBondingDurationViewModel(viewModelState: state)?.value(for: Locale(identifier: "en_US")).title, "")
        }
    }

    func testConcurrentFixtureRequestsKeepUniqueIdentifiersAndCompleteHistory() throws {
        let fixture = try AssetHubStorageFixture()
        let identifiers = FixtureRequestIdentifiers()
        let expected = fixture.block.toHex(includePrefix: true)
        DispatchQueue.concurrentPerform(iterations: 128) { _ in
            do {
                let identifier = try fixture.callMethod(
                    RPCMethod.getFinalizedBlockHash, params: [String](),
                    options: JSONRPCOptions(resendOnReconnect: false)
                ) { (result: Result<String, Error>) in
                    XCTAssertEqual(try? result.get(), expected)
                }
                identifiers.append(identifier)
                XCTAssertLessThanOrEqual(fixture.requests.count, 128)
            } catch { XCTFail("Concurrent fixture request failed: \(error)") }
        }
        XCTAssertEqual(identifiers.values.count, 128)
        XCTAssertEqual(Set(identifiers.values).count, 128)
        XCTAssertEqual(fixture.requests.count, 128)
        XCTAssertTrue(fixture.requests.allSatisfy { $0.0 == RPCMethod.getFinalizedBlockHash })
    }

    func testNativeAccountDurationsReplaceOnlyNetworkLockupAndPropagateReadFailure() async throws {
        let fixture = try AssetHubStorageFixture()
        fixture.allowsUnpinnedReads = true
        let first = Data(repeating: 1, count: 32), second = Data(repeating: 2, count: 32)
        _ = try fixture.put(.activeEra, json: "{\"index\":\"100\",\"start\":null}")
        _ = try fixture.put(.areNominatorsSlashable, json: "false")
        _ = try fixture.put(.lastValidatorEra, json: "\"99\"", account: first)
        let factory = AssetHubUnbondingOperationFactory(storage: StorageRequestFactory(remoteFactory: StorageKeyFactory(), operationManager: OperationManager()), duration: Duration())
        for (account, periods) in [(first, UInt32(28)), (second, UInt32(2))] {
            let base = CompoundOperationWrapper(targetOperation: ClosureOperation { StakingMainNetwork.value })
            let wrapper = factory.applying(duration: factory.create(accountId: account, runtime: fixture.runtime, connection: fixture), to: base)
            let info = try await run(wrapper)
            XCTAssertEqual(info.baseInfo.lockUpPeriod, periods)
            XCTAssertEqual(info.relaychainInfo?.stakingDuration.unlocking, Double(periods) * 86400)
            XCTAssertEqual(info.baseInfo.minimalBalance, StakingMainNetwork.value.baseInfo.minimalBalance)
            XCTAssertEqual(info.relaychainInfo?.totalStake, StakingMainNetwork.value.relaychainInfo?.totalStake)
        }
        fixture.error = ChainRegistryError.connectionUnavailable
        let base = CompoundOperationWrapper(targetOperation: ClosureOperation { StakingMainNetwork.value })
        do {
            _ = try await run(factory.applying(duration: factory.create(accountId: second, runtime: fixture.runtime, connection: fixture), to: base))
            XCTFail("Failed account reads must not publish a zero or generic lockup")
        } catch {}
    }

    func testInvalidEraDurationCannotPublishZeroAccountLockup() async throws {
        let factory = AssetHubUnbondingOperationFactory(storage: StorageRequestFactory(remoteFactory: StorageKeyFactory(), operationManager: OperationManager()), duration: Duration())
        for era: TimeInterval in [.infinity, .nan, 0, -1] {
            let base = CompoundOperationWrapper(targetOperation: ClosureOperation { StakingMainNetwork.value })
            let duration = CompoundOperationWrapper(targetOperation: ClosureOperation { StakingDuration(session: 1, era: era, unlocking: 100) })
            do {
                _ = try await run(factory.applying(duration: duration, to: base))
                XCTFail("Invalid era duration must not publish account timing")
            } catch {}
        }
    }

    private func run(_ wrapper: CompoundOperationWrapper<NetworkStakingInfo>) async throws -> NetworkStakingInfo {
        let done = expectation(description: "network period")
        wrapper.targetOperation.completionBlock = { done.fulfill() }
        OperationManager().enqueue(operations: wrapper.allOperations, in: .transient)
        await fulfillment(of: [done], timeout: 5)
        return try XCTUnwrap(wrapper.targetOperation.result).get()
    }

    private final class FixtureRequestIdentifiers {
        private let lock = NSLock()
        private var stored: [UInt16] = []
        var values: [UInt16] { lock.lock(); defer { lock.unlock() }; return stored }
        func append(_ identifier: UInt16) {
            lock.lock(); defer { lock.unlock() }
            stored.append(identifier)
        }
    }

    private struct Duration: StakingDurationOperationFactoryProtocol {
        func createDurationOperation(from _: SSFRuntimeCodingService.RuntimeCodingServiceProtocol) -> CompoundOperationWrapper<StakingDuration> {
            CompoundOperationWrapper(targetOperation: ClosureOperation { StakingDuration(session: 14400, era: 86400, unlocking: 2_419_200) })
        }
    }
}
