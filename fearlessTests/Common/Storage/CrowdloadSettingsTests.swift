//import XCTest
//@testable import fearless
//import SoraKeystore
//import RobinHood
//
//class CrowdloadSettingsTests: XCTestCase {
//    func testSetupWhenChainExists() throws {
//        // given
//
//        let (crowdloadSettings, chains) = prepare()
//
//        let settingValue = chains.first!
//        crowdloadSettings.settings.crowdloanChainId = settingValue.chainId
//
//        // when
//
//        crowdloadSettings.setup()
//
//        // then
//
//        XCTAssertEqual(settingValue, crowdloadSettings.value)
//    }
//
//    func testSetupWhenChainNotExists() throws {
//        // given
//
//        let (crowdloadSettings, chains) = prepare()
//
//        let settingValue = ChainModelGenerator.generateChain(generatingAssets: 2, addressPrefix: 42)
//        crowdloadSettings.settings.crowdloanChainId = settingValue.chainId
//
//        // when
//
//        crowdloadSettings.setup()
//
//        // then
//
//        XCTAssertNotEqual(settingValue, crowdloadSettings.value)
//        XCTAssertTrue(chains.contains(crowdloadSettings.value))
//    }
//
//    func testSetupWhenChainNotSelected() throws {
//        // given
//
//        let (crowdloadSettings, chains) = prepare()
//
//        // when
//
//        crowdloadSettings.setup()
//
//        // then
//
//        XCTAssertTrue(chains.contains(crowdloadSettings.value))
//    }
//
//    func testSaveWhenChainExists() throws {
//        // given
//
//        let (crowdloadSettings, chains) = prepare()
//
//        let settingValue = chains.first!
//        crowdloadSettings.settings.crowdloanChainId = settingValue.chainId
//
//        // when
//
//        crowdloadSettings.setup()
//
//        let newValue = chains.last!
//        crowdloadSettings.save(value: newValue)
//
//        // then
//
//        XCTAssertEqual(newValue, crowdloadSettings.value)
//        XCTAssertEqual(crowdloadSettings.settings.crowdloanChainId, newValue.chainId)
//    }
//
//    func testSaveWhenChainNotSet() throws {
//        // given
//
//        let (crowdloadSettings, chains) = prepare()
//
//        // when
//
//        crowdloadSettings.setup()
//
//        let newValue = chains.last!
//        crowdloadSettings.save(value: newValue)
//
//        // then
//
//        XCTAssertEqual(newValue, crowdloadSettings.value)
//        XCTAssertEqual(crowdloadSettings.settings.crowdloanChainId, newValue.chainId)
//    }
//
//    private func prepare() -> (CrowdloanChainSettings, [ChainModel]) {
//        let facade = SubstrateStorageTestFacade()
//
//        let chainMapper = AnyCoreDataMapper(ChainModelMapper())
//        let repository = facade.createRepository(mapper: chainMapper)
//
//        let prefs = InMemorySettingsManager()
//        let operationQueue = OperationQueue()
//
//        let settings = CrowdloanChainSettings(
//            storageFacade: facade,
//            settings: prefs,
//            operationQueue: operationQueue
//        )
//
//        let chains: [ChainModel] = (0..<10).map { index in
//            ChainModelGenerator.generateChain(
//                generatingAssets: 2,
//                addressPrefix: UInt16(index),
//                hasCrowdloans: true
//            )
//        }
//
//        let saveOperation = repository.saveOperation({ chains }, { [] })
//        operationQueue.addOperations([saveOperation], waitUntilFinished: true)
//
//        return (settings, chains)
//    }
//}

import RobinHood
import SoraKeystore
import SSFModels
import XCTest
@testable import fearless

/// Crowdloan settings never hand out a disabled network, and keep a saved one until its network returns.
final class CrowdloanChainSettingsAvailabilityTests: XCTestCase {
    private static let withdrawnGenesis = "7834781d38e4798d548e34ec947d19deea29df148a7bf32484b7b24dacf8d4b7"
    private static let healthyGenesis = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"

    func testDisabledSavedNetworkIsNeverReturnedAndStaysSaved() throws {
        let withdrawn = try Self.chain(id: Self.withdrawnGenesis, disabled: true)
        let healthy = try Self.chain(id: Self.healthyGenesis, disabled: false)
        let (settings, preferences) = try prepare(chains: [withdrawn, healthy])
        preferences.crowdloanChainId = Self.withdrawnGenesis

        XCTAssertEqual(try setUp(settings)?.chainId, Self.healthyGenesis)
        XCTAssertEqual(preferences.crowdloanChainId, Self.withdrawnGenesis)

        try store([withdrawn.replacingDisabled(false)], in: settings)

        XCTAssertEqual(try setUp(settings)?.chainId, Self.withdrawnGenesis)
    }

    func testOnlyDisabledNetworksResolveToNothing() throws {
        let withdrawn = try Self.chain(id: Self.withdrawnGenesis, disabled: true)
        let (settings, preferences) = try prepare(chains: [withdrawn])

        XCTAssertNil(try setUp(settings))
        XCTAssertNil(preferences.crowdloanChainId)
    }

    func testWithoutASavedNetworkTheFirstEnabledOneIsSaved() throws {
        let withdrawn = try Self.chain(id: Self.withdrawnGenesis, disabled: true)
        let healthy = try Self.chain(id: Self.healthyGenesis, disabled: false)
        let (settings, preferences) = try prepare(chains: [withdrawn, healthy])

        XCTAssertEqual(try setUp(settings)?.chainId, Self.healthyGenesis)
        XCTAssertEqual(preferences.crowdloanChainId, Self.healthyGenesis)
    }

    private func prepare(chains: [ChainModel]) throws -> (CrowdloanChainSettings, InMemorySettingsManager) {
        let preferences = InMemorySettingsManager()
        let settings = CrowdloanChainSettings(
            storageFacade: SubstrateStorageTestFacade(),
            settings: preferences,
            operationQueue: OperationQueue()
        )
        try store(chains, in: settings)
        return (settings, preferences)
    }

    private func store(_ chains: [ChainModel], in settings: CrowdloanChainSettings) throws {
        let repository = ChainRepositoryFactory(storageFacade: settings.storageFacade).createRepository()
        let saveOperation = repository.saveOperation({ chains }, { [] })
        OperationQueue().addOperations([saveOperation], waitUntilFinished: true)
        _ = try saveOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
    }

    private func setUp(_ settings: CrowdloanChainSettings) throws -> ChainModel? {
        let done = XCTestExpectation(description: "setup")
        var outcome: Result<ChainModel?, Error>?
        settings.setup(runningCompletionIn: .main) { result in
            outcome = result
            done.fulfill()
        }
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed)
        return try XCTUnwrap(outcome).get()
    }

    /// A relay chain with crowdloans, shaped like the production chain catalog.
    private static func chain(id: String, disabled: Bool) throws -> ChainModel {
        let json = """
        {
          "disabled": \(disabled),
          "chainId": "\(id)",
          "name": "Crowdloan \(id.prefix(4))",
          "ecosystem": "substrate",
          "options": ["crowdloans"],
          "assets": [
            {
              "id": "asset-\(id.prefix(8))",
              "name": "Test token",
              "symbol": "tok",
              "precision": 12,
              "priceId": "public-test-token",
              "icon": "https://public.invalid/token.svg",
              "color": "C547CB",
              "isUtility": true,
              "type": "normal"
            }
          ],
          "nodes": [ { "url": "wss://public.invalid/\(id.prefix(8))", "name": "Public test node" } ],
          "icon": "https://public.invalid/chain.svg",
          "addressPrefix": 42
        }
        """
        return try JSONDecoder().decode(ChainModel.self, from: Data(json.utf8))
    }
}
