import BigInt
import SSFModels
import XCTest
@testable import fearless

@MainActor
class TonBalanceTestCase: XCTestCase {
    func fixture(
        assets: [AssetModel]? = nil,
        chainId: String = "ton:mainnet",
        account: Data? = TonBalanceModels.account,
        currency: Currency = .defaultCurrency()
    ) throws -> TonBalanceFixture {
        try TonBalanceFixture(in: self, assets: assets, chainId: chainId, account: account, currency: currency)
    }

    func expectFailure(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            XCTFail("Failed or unverified endpoint data must not become a successful balance")
        } catch {}
    }

    func assertCached(_ value: BigUInt, id: String, native: Bool = false, fixture: TonBalanceFixture) async throws {
        let rows = try await fixture.persisted()
        let info = try XCTUnwrap(rows[fixture.key(id, native: native)] ?? nil)
        XCTAssertEqual(info.data.sendAvailable, value)
    }
}
