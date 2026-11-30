import FearlessWalletConnect
import Foundation
import WalletCore
import XCTest
@testable import SolanaConnect

final class EthereumWebsiteReviewTests: XCTestCase {
    let a = "0x" + String(repeating: "1", count: 40)
    let b = "0x" + String(repeating: "2", count: 40)
    let c = "0x" + String(repeating: "3", count: 40)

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

    func testNativeWrapperReviewBindsNetworkTargetValueAndRecipient() {
        let deployments: [(ChainID, String, String, String)] = [
            ("eip155:1", "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2", "ETH", "WETH"),
            ("eip155:56", "0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c", "BNB", "WBNB"),
            ("eip155:137", "0x0d500B1d8E8eF31E21C99d1Db9A6444d3ADf1270", "POL", "WPOL"),
            ("eip155:11155111", "0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14", "ETH", "WETH")
        ]
        for (network, contract, native, wrapped) in deployments {
            for deposit in ["0xd0e30db0", "0x"] {
                let review = details(deposit, to: contract, chain: network, nativeSymbol: native, value: "1500000000000000000")
                XCTAssertFalse(review.isOpaque)
                XCTAssertEqual(review.title, "Wrap " + native)
                XCTAssertEqual(review.fields, [.init("You spend", "1.5 " + native), .init("You receive", "1.5 " + wrapped),
                                              .init("Recipient", a), .init("Wrapper contract", contract)])
            }
            let withdraw = "0x2e1a7d4d" + String(repeating: "0", count: 48) + "14D1120D7B160000"
            let review = details(withdraw, to: contract, chain: network, nativeSymbol: native)
            XCTAssertFalse(review.isOpaque)
            XCTAssertEqual(review.title, "Unwrap " + wrapped)
            XCTAssertEqual(review.fields, [.init("You spend", "1.5 " + wrapped), .init("You receive", "1.5 " + native),
                                          .init("Recipient", a), .init("Wrapper contract", contract)])
            XCTAssertTrue(details(withdraw, to: contract, chain: network, value: "1").isOpaque)
        }
    }

    func testUnknownOrNestedCallsCannotClaimToWrap() {
        let wrapper = "0xfff9976782d46cc05630d1f6ebab18b2324d6b14"
        let sepolia: ChainID = "eip155:11155111"
        let deposit = "0xd0e30db0"
        let withdraw = "0x2e1a7d4d" + String(repeating: "0", count: 63) + "1"
        for call in [deposit, withdraw] {
            XCTAssertTrue(details(call, to: b, chain: sepolia).isOpaque)
            XCTAssertTrue(details(call, to: wrapper, chain: "eip155:1").isOpaque)
            XCTAssertTrue(details(call + "00", to: wrapper, chain: sepolia).isOpaque)
        }
        XCTAssertTrue(details("0x2e1a7d4d", to: wrapper, chain: sepolia).isOpaque)
        func word(_ hex: String) -> String { String(repeating: "0", count: 64 - hex.count) + hex }
        let nested = "0xac9650d8" + word("20") + word("1") + word("20") + word("4") + "d0e30db0" + String(repeating: "0", count: 56)
        for target in [b, wrapper] { XCTAssertTrue(details(nested, to: target, chain: sepolia, value: "7").isOpaque) }
    }

    private func details(_ data: String, to target: String? = nil, chain: ChainID = "eip155:1",
                         nativeSymbol: String = "ETH", value: String = "0") -> EthereumCallReview {
        .init(.init(chainID: chain, from: a, to: target ?? b, data: data, valueWei: value, nonce: "0", gasLimit: "21000", maxFeePerGasWei: "1",
                    maxNetworkFeeWei: "21000", nativeSymbol: nativeSymbol, maxPriorityFeePerGasWei: nil, nativeDecimals: 18), assets: [])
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

    func testUniswapTransactionPreservesCalldataAndNormalizesOnlyQuantities() throws {
        // The hosted Sepolia swap sends a numeric chainId and ethers-style byte-padded quantities.
        let data = "0x00359356" + String(repeating: "00", count: 2614)
        let from = "0x0012345678901234567890123456789012345678"
        let params: JSONValue = .array([.object([
            "chainId": .number(.init(11_155_111)), "type": .number(.init(2)), "from": .string(from), "to": .string(b),
            "data": .string(data), "value": .string("0x038d7ea4c68000"), "gasLimit": .string("0x06abce"),
            "maxFeePerGas": .string("0x045678ab"), "maxPriorityFeePerGas": .string("0x02345678"),
            "nonce": .string("0x00")
        ])])
        let fields = try EthereumWebsiteParameters.transaction(params, address: from)
        XCTAssertEqual(fields, ["chainId": "0xaa36a7", "type": "0x2", "from": from, "to": b, "data": data,
                                "value": "0x38d7ea4c68000", "gasLimit": "0x6abce", "maxFeePerGas": "0x45678ab",
                                "maxPriorityFeePerGas": "0x2345678", "nonce": "0x0"])
        let aliases: JSONValue = .array([.object(["from": .string(a), "input": .string("0x0001"),
                                                 "gas": .string("0x01"), "gasLimit": .string("0x02"), "gasPrice": .string("0x00")])])
        // Preserve both aliases so the engine still detects conflicting values.
        XCTAssertEqual(try EthereumWebsiteParameters.transaction(aliases, address: a),
                       ["from": a, "input": "0x0001", "gas": "0x1", "gasLimit": "0x2", "gasPrice": "0x0"])
    }

    func testUniswapFormattingDoesNotAcceptLossyOrAmbiguousNumbers() throws {
        func parse(_ key: String, _ value: JSONValue) throws -> [String: String] {
            try EthereumWebsiteParameters.transaction(.array([.object(["from": .string(a), key: value])]), address: a)
        }
        for key in ["chainId", "type"] {
            for raw in ["-1", "-0", "2.0", "1e3", "9007199254740992", "18446744073709551616"] {
                let number = try XCTUnwrap(JSONNumber(text: raw))
                XCTAssertThrowsError(try parse(key, .number(number)), "\(key) = \(raw)")
            }
        }
        for key in ["value", "nonce", "gas", "gasLimit", "gasPrice", "maxPriorityFeePerGas", "maxFeePerGas", "data"] {
            XCTAssertThrowsError(try parse(key, .number(.init(0))), key)
        }
        for bad in ["0x", "0x0001", "0x000", "0x0z", "0x-1", "-1", "0.5", "42", "0x" + String(repeating: "a", count: 65)] {
            XCTAssertThrowsError(try parse("value", .string(bad)), bad)
        }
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
