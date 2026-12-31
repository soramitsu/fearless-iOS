import Foundation
import TonAPI
import TonSwift
import XCTest
@testable import fearless

enum TonEventModelFixture {
    static let owner = "0:" + String(repeating: "11", count: 32)
    static let peer = "0:" + String(repeating: "22", count: 32)
    static let contract = "0:" + String(repeating: "33", count: 32)
    static let token = "0:" + String(repeating: "44", count: 32)
    static let hugeAmount = "340282366920938463463374607431768211457"

    static func account(_ address: String = owner) -> Components.Schemas.AccountAddress {
        .init(address: address, name: "Named account", is_scam: true, is_wallet: false)
    }

    static func preview() -> Components.Schemas.ActionSimplePreview {
        .init(
            name: "Action",
            description: "Description",
            action_image: "https://example.org/action.png",
            value: "12 TON",
            value_image: "https://example.org/value.png",
            accounts: [account()]
        )
    }

    static func action() -> Components.Schemas.Action {
        .init(status: .ok, simple_preview: preview())
    }

    static func jetton() -> Components.Schemas.JettonPreview {
        .init(
            address: token,
            name: "Token",
            symbol: "JET",
            decimals: 9,
            image: "https://example.org/token.png",
            verification: "whitelist"
        )
    }

    static func transfer(amount: String = hugeAmount) -> Components.Schemas.JettonTransferAction {
        .init(
            sender: account(),
            recipient: account(peer),
            senders_wallet: owner,
            recipients_wallet: peer,
            amount: amount,
            comment: "memo",
            jetton: jetton()
        )
    }

    static func nft(metadata: [String: Any] = ["image": "https://example.org/metadata.png"])
        throws -> Components.Schemas.NftItem {
        let object: [String: Any] = ["address": contract, "index": 7, "verified": true,
                                     "metadata": metadata, "approved_by": []]
        return try JSONDecoder().decode(
            Components.Schemas.NftItem.self,
            from: JSONSerialization.data(withJSONObject: object)
        )
    }

    static func assertAddress(
        _ address: TonSwift.Address?,
        equals raw: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(address?.toRaw(), raw, file: file, line: line)
    }
}
