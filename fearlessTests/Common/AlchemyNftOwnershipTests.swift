import Foundation
import XCTest
@testable import fearless

final class AlchemyNftOwnershipTests: AlchemyNftTestCase {
    func testHexTokenIdIsNotRoundedOrReencodedDuringOwnerLookup() async throws {
        let probe = fixture(); let token = "0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
        try probe.queue.respond(
            .init(endpoint: .owners, address: AlchemyNftFixture.contract, token: token),
            with: .json(["owners": [AlchemyNftFixture.otherOwner]])
        )
        let owners = try await result(probe.owners(token: token))
        XCTAssertEqual(owners, [AlchemyNftFixture.otherOwner])
        XCTAssertEqual(probe.queue.requests.first?.route.token, token)
        XCTAssertEqual(probe.queue.requests.first?.route.address, AlchemyNftFixture.contract)
    }

    func testEmptyOwnersIsAValidResultWithoutLoggedFailure() async throws {
        let probe = fixture()
        try probe.queue.respond(
            .init(endpoint: .owners, address: AlchemyNftFixture.otherContract, token: "42"),
            with: .json(["owners": [], "pageKey": NSNull()])
        )
        let owners = try await result(probe.owners(contract: AlchemyNftFixture.otherContract))
        XCTAssertTrue(owners.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 0)
        XCTAssertEqual(probe.queue.requests.first?.route.address, AlchemyNftFixture.otherContract)
    }
}
