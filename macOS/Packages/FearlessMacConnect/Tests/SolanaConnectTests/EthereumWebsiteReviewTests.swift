import FearlessWalletConnect
import Foundation
import WalletCore
import XCTest
@testable import SolanaConnect

final class EthereumWebsiteReviewTests: XCTestCase {
    let a = "0x" + String(repeating: "1", count: 40)
    let b = "0x" + String(repeating: "2", count: 40)
    let c = "0x" + String(repeating: "3", count: 40)
    let chain: ChainID = "eip155:1"

    // ABI vectors are encoded independently by ethers using the router interfaces.
    func testERC20ApprovalSwapsAndEmbeddedPermissions() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "EthereumCalls", withExtension: "json", subdirectory: "Fixtures"))
        let vectors = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
        func review(_ name: String) throws -> EthereumCallReview { try details(XCTUnwrap(vectors[name])) }
        let approval = try review("approve")
        XCTAssertEqual(approval.title, "Token approval")
        XCTAssertEqual(approval.fields.first { $0.label == "Allowance" }?.value, "Unlimited")
        XCTAssertTrue(approval.fields.contains { $0.label == "Spender" && $0.value == b })
        XCTAssertTrue(try review("nft").caution?.contains("every token") == true)
        for name in ["v2", "v3", "multicall", "universal", "v4", "v4HopPrice", "aggregator"] {
            let swap = try review(name)
            XCTAssertTrue(swap.fields.contains { $0.label == "Input token" && $0.value == a }, name)
            XCTAssertTrue(swap.fields.contains { $0.label == "Output token" && $0.value == b }, name)
            XCTAssertTrue(swap.fields.contains { $0.label == "Minimum output" && $0.value == "800 base units" }, name)
            XCTAssertEqual(swap.isOpaque, name == "aggregator", name)
        }
        XCTAssertTrue(try review("universal").fields.contains { $0.label == "Spender" && $0.value == b })
        XCTAssertTrue(try review("v4HopPrice").fields.contains { $0.value == "173" })
        XCTAssertTrue(try review("unknownNested").isOpaque)
        let dynamic = try review("routerBalance")
        XCTAssertTrue(dynamic.fields.contains { $0.label == "Recipient" && $0.value == b + " (router)" })
        XCTAssertTrue(dynamic.fields.contains { $0.label == "Input" && $0.value == "Entire router token balance" })
        let partial = try review("partial")
        XCTAssertTrue(partial.fields.contains { $0.label == "Recipient" && $0.value == a })
        XCTAssertTrue(partial.fields.contains { $0.label == "Requested output (may partially fill)" })
        let prepaid = try review("prepaid").fields.map(\.value)
        for sentinel in ["Tokens already paid into the pair", "Entire router native balance", "Entire router token balance"] { XCTAssertTrue(prepaid.contains(sentinel)) }
        let delta = try review("delta").fields.map(\.value)
        for sentinel in ["Entire available pool credit", "Entire outstanding pool debt", "Entire router token balance"] { XCTAssertTrue(delta.contains(sentinel)) }
        let submit = try XCTUnwrap(vectors["submitPermit"])
        XCTAssertTrue(details(submit).isOpaque)
        let permit = details(submit, to: EVMPermit2Allowance.verifyingContract)
        XCTAssertEqual(permit.title, "Grant Permit2 allowance")
        XCTAssertTrue(permit.fields.contains { $0.label == "Token owner" && $0.value == c })
        XCTAssertTrue(details("0x095ea7b3").isOpaque)
        XCTAssertEqual(details("0x").title, "Send native currency")
    }

    private func details(_ data: String, to target: String? = nil) -> EthereumCallReview {
        .init(.init(chainID: chain, from: a, to: target ?? b, data: data, valueWei: "0", nonce: "0", gasLimit: "21000", maxFeePerGasWei: "1",
                    maxNetworkFeeWei: "21000", nativeSymbol: "ETH", maxPriorityFeePerGasWei: nil, nativeDecimals: 18), assets: [])
    }

    func testTransactionParametersBindAccountAndDoNotDropUnknownData() throws {
        func parse(_ fields: [String: JSONValue]) throws -> [String: String] {
            try EthereumWebsiteParameters.transaction(.array([.object(fields)]), address: a)
        }
        XCTAssertEqual(try parse(["from": .string(a), "to": .string(b), "accessList": .array([])]), ["from": a, "to": b])
        XCTAssertThrowsError(try parse(["from": .string(b)]))
        XCTAssertThrowsError(try parse(["from": .string(a), "accessList": .array([.object([:])])]))
        XCTAssertThrowsError(try parse(["from": .string(a), "value": .number(.init(1))]))
        XCTAssertThrowsError(try EthereumWebsiteParameters.transaction(.array([]), address: a))
    }

    func testPermit2SchemaChainSignerWidthsAndExpiryAreBound() throws {
        let doc = """
        {"primaryType":"PermitSingle","types":{
        "EIP712Domain":[{"name":"name","type":"string"},{"name":"chainId","type":"uint256"},{"name":"verifyingContract","type":"address"}],
        "PermitDetails":[{"name":"token","type":"address"},{"name":"amount","type":"uint160"},{"name":"expiration","type":"uint48"},{"name":"nonce","type":"uint48"}],
        "PermitSingle":[{"name":"details","type":"PermitDetails"},{"name":"spender","type":"address"},{"name":"sigDeadline","type":"uint256"}]},
        "domain":{"name":"Permit2","chainId":1,"verifyingContract":"\(EVMPermit2Allowance.verifyingContract)"},
        "message":{"details":{"token":"\(a)","amount":"0xff","expiration":2000000000,"nonce":0},"spender":"\(b)","sigDeadline":2000000010}}
        """
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        func permit(_ json: String, signer: String? = nil) throws -> EVMPermit2Allowance {
            try EthereumWebsiteParameters.permit2(.array([.string(signer ?? a), .string(json)]), address: a, chain: "1", now: now)
        }
        let value = try permit(doc)
        XCTAssertEqual(value.amount, "255")
        XCTAssertEqual(value.spender, b)
        XCTAssertEqual(try EthereumWebsiteParameters.permit2(.array([.string(a), try JSONParser.parse(doc)]), address: a, chain: "1", now: now), value)
        XCTAssertThrowsError(try permit(doc, signer: c))
        for (old, new) in [("uint160", "uint256"), ("\"chainId\":1", "\"chainId\":2"), (EVMPermit2Allowance.verifyingContract, c),
                           ("0xff", "0x1" + String(repeating: "0", count: 40)), ("0xff", "1.1"), ("2000000010", "10"),
                           ("\"nonce\":0", "\"nonce\":0,\"extra\":1")] {
            XCTAssertThrowsError(try permit(doc.replacingOccurrences(of: old, with: new)), old)
        }
        XCTAssertThrowsError(try EthereumWebsiteParameters.requireCurrent(value, now: Date(timeIntervalSince1970: 2_000_000_011)))
    }
}
