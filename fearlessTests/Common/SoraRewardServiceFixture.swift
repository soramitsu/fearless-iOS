import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class SoraRewardPipelineFixture {
    let manager = OperationManager()
    let era = RewardEraService()
    let performer = RewardPrefixPerformer()
    let catalog = SendCatalogProbe()
    let duration = RewardDurationFactory()
    let settings = SoraRewardSettingsRepository()
    let quotes = SoraRewardQuoteFactory()
    let facade = SubstrateStorageTestFacade()
    let registry: ParachainOperationRegistry
    let asset: ChainAsset
    let rewardAsset: ChainAsset
    let service: SoraRewardCalculatorService
    let failure = NSError(domain: "sora reward fixture", code: 23)
    init(precision: UInt16 = 18, rewardPrecision: UInt16? = nil, dexIds: [UInt32] = [0]) throws {
        registry = try ParachainOperationRegistry()
        asset = Self.makeAsset(symbol: "XOR", id: "xor", precision: precision)
        rewardAsset = Self.makeAsset(symbol: "VAL", id: "val", precision: rewardPrecision ?? precision)
        settings.models = [PolkaswapRemoteSettings(
            version: "1",
            availableDexIds: dexIds.map { PolkaswapDex(name: "dex", code: $0, assetId: "xor") },
            availableSources: [.smart],
            forceSmartIds: [],
            xstusdId: "xstusd"
        )]
        catalog.result = .success([rewardAsset])
        let unit = BigUInt(10).power(Int(precision))
        let rewardUnit = BigUInt(10).power(Int(rewardPrecision ?? precision))
        for dex in dexIds {
            quotes
                .responses[dex] =
                .success(SwapValues(dexId: nil, amount: String(2 * rewardUnit), rewards: []))
        }
        era.validators = [
            RewardEngineFixture.validator(stake: 300 * unit),
            RewardEngineFixture.validator(
                RewardEngineFixture.second,
                stake: 200 * unit,
                commission: 200_000_000
            )
        ]
        service = SoraRewardCalculatorService(
            chainAsset: asset,
            assetPrecision: Int16(precision),
            eraValidatorsService: era,
            operationManager: manager,
            providerFactory: SubstrateDataProviderFactory(facade: facade, operationManager: manager),
            chainRegistry: registry,
            stakingDurationFactory: duration,
            storageFacade: facade,
            polkaswapOperationFactory: quotes,
            chainAssetFetching: catalog,
            settingsRepository: AnyDataProviderRepository(settings),
            storageRequestFactory: PoolOperationStorage(),
            storageRequestPerformer: performer
        )
        try seedHistory(unit: unit, rewardUnit: rewardUnit)
    }

    private func seedHistory(unit: BigUInt, rewardUnit: BigUInt) throws {
        try performer.set("ErasTotalStake", value: ["1": String(500 * unit), "2": String(500 * unit)])
        try performer.set(
            "ErasValidatorReward",
            value: ["1": String(10 * rewardUnit), "2": String(10 * rewardUnit)]
        )
        let points: [String: Any] = [
            "total": "100",
            "individual": [
                [RewardEngineFixture.first.base64EncodedString(), "30"],
                [RewardEngineFixture.second.base64EncodedString(), "70"]
            ]
        ]
        try performer.set("ErasRewardPoints", value: ["1": points, "2": points])
    }

    static func makeAsset(symbol: String, id: String, precision: UInt16, offersStaking: Bool = false) -> ChainAsset {
        let asset = AssetModel(
            id: id,
            name: symbol,
            symbol: symbol,
            precision: precision,
            icon: nil,
            currencyId: id,
            existentialDeposit: nil,
            color: nil,
            isUtility: id == "xor",
            isNative: id == "xor",
            staking: offersStaking ? .relayChain : nil,
            purchaseProviders: nil,
            type: .normal,
            ethereumType: nil,
            priceProvider: nil,
            coingeckoPriceId: nil
        )
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "sora-reward-contract",
            paraId: nil,
            name: Chain.soraMain.rawValue,
            assets: [asset],
            xcm: nil,
            nodes: [],
            addressPrefix: 69,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        return ChainAsset(chain: chain, asset: asset)
    }

    func calculator(start: (() -> Void)? = nil) throws -> RewardCalculatorEngineProtocol {
        let operation = service.fetchCalculatorOperation()
        let completed = XCTestExpectation(description: "SORA calculator completes")
        operation.completionBlock = { completed.fulfill() }
        manager.enqueue(operations: [operation], in: .transient); start?()
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed)
        return try XCTUnwrap(operation.result).get()
    }

    func assertFailure(expected: NSError? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let operation = service.fetchCalculatorOperation()
        let completed = XCTestExpectation(description: "failed SORA dependency completes pending calculator")
        operation.completionBlock = { completed.fulfill() }
        manager.enqueue(operations: [operation], in: .transient); service.setup()
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed, file: file, line: line)
        guard status == .completed else { return }
        guard case let .failure(error)? = operation.result
        else {
            XCTFail("Failed dependency must not produce a reward estimate", file: file, line: line); return
        }
        if let expected { XCTAssertEqual(error as NSError, expected, file: file, line: line) }
    }

    func assertAverage(
        _ engine: RewardCalculatorEngineProtocol,
        _ expected: Double = 0.0095,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day),
            expected,
            file: file,
            line: line
        )
    }
}
