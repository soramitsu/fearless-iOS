import BigInt
@testable import fearless
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest

final class CrowdloanListFactoryCoverageTests: XCTestCase {
    private let locale = Locale(identifier: "en")
    private let asset = ChainModelGenerator.generateAssetWithId("dot", symbol: "DOT", assetPresicion: 2)
    private let chain = ChainModelGenerator.generateChain(generatingAssets: 0, addressPrefix: 42)
    private let factory = CrowdloansViewModelFactory(
        amountFormatterFactory: AssetBalanceFormatterFactory(), iconGenerator: UniversalIconGenerator()
    )

    func testEmptyListHasNoEmptySections() {
        let result = viewModel([])
        XCTAssertNil(result.active)
        XCTAssertNil(result.completed)
        XCTAssertEqual(result.tokenSymbol, "DOT")
    }

    func testOpenFundUsesActiveSection() throws {
        let result = viewModel([try fund(1)])
        XCTAssertEqual(result.active?.crowdloans.map(\.paraId), [1])
        XCTAssertNil(result.completed)
        XCTAssertTrue(result.active?.title.contains("1") == true)
    }

    func testEndBlockIsInclusiveCompletionBoundary() throws {
        let result = viewModel([try fund(1, end: 100), try fund(2, end: 101)])
        XCTAssertEqual(result.completed?.crowdloans.map(\.paraId), [1])
        XCTAssertEqual(result.active?.crowdloans.map(\.paraId), [2])
    }

    func testFundedAtOrAboveCapIsCompleted() throws {
        let result = viewModel([
            try fund(1, raised: 1000),
            try fund(2, raised: 1001),
            try fund(3, raised: 999)
        ])
        XCTAssertEqual(Set(result.completed?.crowdloans.map(\.paraId) ?? []), [1, 2])
        XCTAssertEqual(result.active?.crowdloans.map(\.paraId), [3])
    }

    func testZeroCapIsCompletedWithoutDivisionFailure() throws {
        let result = viewModel([try fund(1, raised: 0, cap: 0)])
        XCTAssertEqual(result.completed?.crowdloans.first?.paraId, 1)
        XCTAssertNil(result.active)
    }

    func testPastFirstLeasePeriodIsCompleted() throws {
        let result = viewModel([try fund(1, firstPeriod: 0), try fund(2, firstPeriod: 1)])
        XCTAssertEqual(result.completed?.crowdloans.map(\.paraId), [1])
        XCTAssertEqual(result.active?.crowdloans.map(\.paraId), [2])
    }

    func testWonLeaseCompletesAnOtherwiseOpenFund() throws {
        let lease = ParachainLeaseInfo(
            paraId: 1,
            fundAccountId: Data(repeating: 1, count: 32),
            leasedAmount: 0
        )
        let result = viewModel([try fund(1)], leases: [1: lease])
        XCTAssertEqual(result.completed?.crowdloans.map(\.paraId), [1])
        XCTAssertNil(result.active)
    }

    func testLeaseWithoutAwardDoesNotCompleteOpenFund() throws {
        let lease = ParachainLeaseInfo(paraId: 1, fundAccountId: Data(), leasedAmount: nil)
        XCTAssertEqual(viewModel([try fund(1)], leases: [1: lease]).active?.crowdloans.count, 1)
    }

    func testDisabledDisplayInfoCompletesFund() throws {
        let result = viewModel([try fund(1)], display: [1: display(disabled: true)])
        XCTAssertEqual(result.completed?.crowdloans.first?.paraId, 1)
    }

    func testDisplayEndingBlockIsInclusiveAndOverridesLaterOnChainEnd() throws {
        for (block, completed) in [(UInt32(99), true), (100, true), (101, false)] {
            let result = viewModel([try fund(1)], display: [1: display(ending: block)])
            XCTAssertEqual(result.completed != nil, completed, "\(block)")
        }
    }

    func testSortsRaisedDescendingAndEndAscendingWithinBothSections() throws {
        let funds = try [fund(1, raised: 100, end: 300), fund(2, raised: 200, end: 250),
                         fund(3, raised: 100, end: 200), fund(4, raised: 500, end: 99),
                         fund(5, raised: 900, end: 98)]
        let result = viewModel(funds)
        XCTAssertEqual(result.active?.crowdloans.map(\.paraId), [2, 3, 1])
        XCTAssertEqual(result.completed?.crowdloans.map(\.paraId), [5, 4])
    }

    func testIndexedDepositorAddressKeepsNeighboringFunds() throws {
        let result = viewModel([try fund(1, depositor: Data([1])), try fund(2)])
        XCTAssertEqual(result.active?.crowdloans.map(\.paraId), [1, 2])
    }

    func testDisplayInfoSuppliesNameDescriptionAndRemoteIcon() throws {
        let item = try XCTUnwrap(viewModel([try fund(1)], display: [1: display()]).active?.crowdloans.first?
            .content)
        XCTAssertEqual(item.title, "Project")
        guard case let .text(text) = item.description else { return XCTFail("Expected project description") }
        XCTAssertEqual(text, "Description")
        XCTAssertTrue(item.iconViewModel is RemoteImageViewModel)
    }

    func testMissingDisplayInfoFallsBackToParaIdAddressAndGeneratedIcon() throws {
        let item = try XCTUnwrap(viewModel([try fund(7)]).active?.crowdloans.first?.content)
        XCTAssertEqual(item.title, "7")
        guard case let .address(address) = item.description
        else { return XCTFail("Expected depositor address") }
        XCTAssertEqual(
            address,
            try Data(repeating: 7, count: 32).toAddress(using: fearless.ChainFormat.substrate(42))
        )
        XCTAssertTrue(item.iconViewModel is BundleImageViewModel)
    }

    func testContributionsAreMatchedByTrieIndexAndFormattedInTokens() throws {
        let result = viewModel(
            [try fund(1), try fund(2)],
            contributions: [.trieIndex(1): try contribution(250)]
        )
        let first = try XCTUnwrap(result.active?.crowdloans.first { $0.paraId == 1 }?.content)
        XCTAssertTrue(first.contribution?.contains("2.5") == true)
        XCTAssertTrue(first.contribution?.contains("DOT") == true)
        XCTAssertNil(result.active?.crowdloans.first { $0.paraId == 2 }?.content.contribution)
    }

    func testFundIndexContributionsRemainDistinctFromTrieIndex() throws {
        let result = viewModel(
            [try fund(1, useFundIndex: true)],
            contributions: [.trieIndex(1): try contribution(250)]
        )
        XCTAssertNil(result.active?.crowdloans.first?.content.contribution)
        let matching = viewModel(
            [try fund(1, useFundIndex: true)],
            contributions: [.fundIndex(1): try contribution(350)]
        )
        XCTAssertTrue(matching.active?.crowdloans.first?.content.contribution?.contains("3.5") == true)
    }

    func testProgressUsesScaledRaisedAndCapAmounts() throws {
        let item = try XCTUnwrap(viewModel([try fund(1, raised: 125, cap: 2500)]).active?.crowdloans.first?
            .content)
        XCTAssertTrue(item.progress.contains("1.25"))
        XCTAssertTrue(item.progress.contains("25"))
        XCTAssertTrue(item.progress.contains("DOT"))
    }

    func testLessThanDayUsesTimeRemainingAndLongFundUsesDays() throws {
        let short = try XCTUnwrap(viewModel([try fund(1, end: 110)]).active?.crowdloans.first?.content)
        let long = try XCTUnwrap(viewModel([try fund(1, end: 20000)]).active?.crowdloans.first?.content)
        XCTAssertTrue(short.timeleft.contains("00:01:00"), short.timeleft)
        XCTAssertTrue(long.timeleft.lowercased().contains("day"), long.timeleft)
    }

    func testCompletedViewKeepsContributionAndDisplayDetails() throws {
        let result = viewModel(
            [try fund(1, end: 99)],
            contributions: [.trieIndex(1): try contribution(250)],
            display: [1: display()]
        )
        let item = try XCTUnwrap(result.completed?.crowdloans.first?.content)
        XCTAssertEqual(item.title, "Project")
        XCTAssertNotNil(item.contribution)
        XCTAssertTrue(item.iconViewModel is RemoteImageViewModel)
    }

    func testChainViewFormatsBalanceUsingPrecisionAndKeepsNetworkIdentity() {
        let result = factory.createChainViewModel(from: chain, asset: asset, balance: 125, locale: locale)
        XCTAssertEqual(result.networkName, chain.name)
        XCTAssertTrue(result.balance.contains("1.25"), result.balance)
        XCTAssertTrue(result.balance.contains("DOT"))
        XCTAssertNotNil(result.imageViewModel)
        XCTAssertFalse(result.description.isEmpty)
    }

    func testChainViewDistinguishesUnknownAndZeroBalance() {
        XCTAssertEqual(
            factory.createChainViewModel(from: chain, asset: asset, balance: nil, locale: locale).balance,
            ""
        )
        XCTAssertTrue(factory.createChainViewModel(from: chain, asset: asset, balance: 0, locale: locale)
            .balance.contains("0"))
    }

    func testMetadataHandlesOffsetAndZeroLeasePeriod() {
        XCTAssertEqual(
            CrowdloanMetadata(blockNumber: 9, blockDuration: 6000, leasingPeriod: 10, leasingOffset: 10)
                .leasingIndex,
            0
        )
        XCTAssertEqual(
            CrowdloanMetadata(blockNumber: 20, blockDuration: 6000, leasingPeriod: 10, leasingOffset: 10)
                .leasingIndex,
            1
        )
        XCTAssertEqual(
            CrowdloanMetadata(blockNumber: 20, blockDuration: 6000, leasingPeriod: 0, leasingOffset: 10)
                .leasingIndex,
            0
        )
    }

    func testRemainingTimeClampsExpiredFundsAtZero() throws {
        let model = try fund(1, end: 100)
        XCTAssertEqual(model.remainedTime(at: 99, blockDuration: 6000), 6)
        XCTAssertEqual(model.remainedTime(at: 100, blockDuration: 6000), 0)
        XCTAssertEqual(model.remainedTime(at: 101, blockDuration: 6000), 0)
    }

    private func viewModel(
        _ funds: [Crowdloan],
        contributions: CrowdloanContributionDict = [:],
        leases: ParachainLeaseInfoDict = [:],
        display: CrowdloanDisplayInfoDict? = nil
    ) -> CrowdloansViewModel {
        factory.createViewModel(
            from: funds,
            viewInfo: CrowdloansViewInfo(
                contributions: contributions, leaseInfo: leases, displayInfo: display,
                metadata: CrowdloanMetadata(
                    blockNumber: 100,
                    blockDuration: 6000,
                    leasingPeriod: 100,
                    leasingOffset: 0
                )
            ),
            chainAsset: ChainAssetDisplayInfo(
                asset: asset.displayInfo,
                chain: fearless.ChainFormat.substrate(42)
            ),
            locale: locale
        )
    }

    private func fund(
        _ id: UInt32,
        raised: UInt64 = 100,
        cap: UInt64 = 1000,
        end: UInt32 = 200,
        firstPeriod: UInt32 = 1,
        depositor: Data? = nil,
        useFundIndex: Bool = false
    ) throws -> Crowdloan {
        let fields: [String: Any] = [
            "depositor": (depositor ?? Data(repeating: UInt8(id), count: 32)).base64EncodedString(),
            "deposit": "0", "raised": String(raised), "end": String(end), "cap": String(cap),
            "lastContribution": ["Never"], "firstPeriod": String(firstPeriod), "lastPeriod": "2",
            useFundIndex ? "fundIndex" : "trieIndex": String(id)
        ]
        let data = try JSONSerialization.data(withJSONObject: fields)
        return Crowdloan(paraId: id, fundInfo: try JSONDecoder().decode(CrowdloanFunds.self, from: data))
    }

    private func contribution(_ amount: UInt64) throws -> CrowdloanContribution {
        try JSONDecoder().decode(
            CrowdloanContribution.self,
            from: Data("{\"balance\":\"\(amount)\",\"memo\":[]}".utf8)
        )
    }

    private func display(ending: UInt32? = nil, disabled: Bool? = nil) -> CrowdloanDisplayInfo {
        CrowdloanDisplayInfo(
            paraid: "1",
            name: "Project",
            token: "PRJ",
            description: "Description",
            website: "https://example.invalid",
            icon: "https://example.invalid/icon.png",
            rewardRate: nil,
            endingBlock: ending,
            disabled: disabled,
            flow: nil
        )
    }
}
