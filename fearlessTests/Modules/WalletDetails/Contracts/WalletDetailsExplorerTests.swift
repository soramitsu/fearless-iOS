import Foundation
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class WalletDetailsExplorerTests: XCTestCase {
    func testSubscanRoutesTheExactAccountURL() throws {
        try verify(.subscan, resource: .account, action: "subscan")
    }

    func testPolkascanRoutesTheExactAccountURL() throws {
        try verify(.polkascan, resource: .account, action: "polkascan")
    }

    func testEtherscanRoutesTheExactAddressURL() throws {
        try verify(.etherscan, resource: .address, action: "etherscan")
    }

    func testReefRoutesTheExactAccountURL() throws { try verify(.reef, resource: .account, action: "reef") }
    func testOklinkRoutesTheExactAddressURL() throws { try verify(.oklink, resource: .address, action: "oklink") }

    func testUnknownAndWrongResourceExplorersAreOmitted() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain(explorers: [
            .init(type: .unknown, types: [.account], url: "https://synthetic.invalid/{value}"),
            .init(type: .subscan, types: [.extrinsic], url: "https://synthetic.invalid/{value}"),
            .init(type: .etherscan, types: [.tx], url: "https://synthetic.invalid/{value}")
        ])
        try context.showMenu(WalletDetailsContractFixture.account(chain: chain))
        let menu = try XCTUnwrap(context.router.menus.first)
        XCTAssertEqual(
            menu.items.map(WalletDetailsContractFixture.actionName),
            ["copy", "node", "export", "replace"]
        )
    }

    func testMalformedExplorerURLDoesNotProduceAnAction() throws {
        let context = try WalletDetailsContractFixture()
        let invalid = "https://[invalid"
        XCTAssertNil(URL(string: invalid))
        let chain = WalletDetailsContractFixture.chain(explorers: [
            .init(type: .subscan, types: [.account], url: invalid)
        ])
        try context.showMenu(WalletDetailsContractFixture.account(chain: chain))
        let menu = try XCTUnwrap(context.router.menus.first)
        XCTAssertFalse(menu.items.contains { WalletDetailsContractFixture.actionName($0) == "subscan" })
    }

    private func verify(
        _ kind: ChainModel.ExternalApiExplorerType,
        resource: ChainModel.SubscanType,
        action: String
    ) throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain(explorers: [
            .init(type: kind, types: [resource], url: "https://synthetic.invalid/{type}/{value}")
        ])
        let account = try WalletDetailsContractFixture.account(chain: chain)
        let address = try XCTUnwrap(account.account.toAddress())
        try context.showMenu(account)
        try context.choose(action)
        XCTAssertEqual(
            context.router.urls.map(\.absoluteString),
            ["https://synthetic.invalid/\(resource.rawValue)/\(address)"]
        )
    }
}
