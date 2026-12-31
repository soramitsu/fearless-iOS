import Foundation
import SSFCrypto
import SSFModels
import WalletCore
import XCTest
@testable import WalletEngine

extension TransferReviewTests {
    private var websiteSender: String { "0x9d8A62f656a8d1615C1294fd71e9CFb3E4855A4F" }
    private var approveData: String {
        "0x095ea7b3" + String(repeating: "00", count: 12) + String(repeating: "45", count: 20)
            + String(repeating: "0", count: 61) + "4d2"
    }
    private var websiteFields: [String: String] {
        ["from": websiteSender, "to": destination, "data": approveData, "gas": "0xea60"]
    }

    func testWebsiteTransactionRejectsUnrepresentableOrAmbiguousRequests() throws {
        let fields = websiteFields
        let bad: [[String: String]] = [
            ["from": destination], ["from": websiteSender + "0"], ["to": "0x"], ["chainId": "0x38"],
            ["type": "0x1"], ["type": "0x3"], ["type": "0x2", "gasPrice": "0x1"],
            ["type": "0x0", "maxFeePerGas": "0x1"], ["gasPrice": "0x1", "maxFeePerGas": "0x2"],
            ["gasLimit": "0x1"], ["input": "0x0102"], ["value": "-2"], ["value": "0x01"],
            ["maxFeePerGas": "0x" + String(repeating: "f", count: 65)], ["data": "0x010"],
            ["data": "0xzz"], ["data": "0x" + String(repeating: "a", count: 256 * 1024 + 2)],
            ["authorizationList": "[]"], ["blobVersionedHashes": "[]"], ["accessList": "nonempty"]
        ]
        for change in bad {
            XCTAssertThrowsError(try EVMWebsiteCall(fields: fields.merging(change) { _, b in b }, address: websiteSender, chain: 1))
        }
        XCTAssertThrowsError(try EVMWebsiteCall(fields: ["from": websiteSender], address: websiteSender, chain: 1))
        let parsed = try EVMWebsiteCall(fields: ["from": websiteSender.lowercased(), "to": destination, "input": "0x", "chainId": "0x1",
                                                 "gas": "0x5208", "gasLimit": "0x5208"], address: websiteSender, chain: 1)
        XCTAssertEqual(parsed.gas, 21000)
        XCTAssertEqual(parsed.input, Data())
    }

    func testWebsiteTransactionEthersVectorsAuthenticationAndCancellation() async throws {
        let request = try await request()
        let wireHashes = [
            "0x0": "0x617a21076e22e29f5a9e22dbecea0e41316c76cb1b4075b442c8a8bdad5be2a6",
            "0x2": "0x2799b7feec34f348e68eb0cae418ee04983184c2e46713cb453e7f3492749676"
        ]
        var writes = 0, nonce = "0x1", code = "0x6000", balance = "0x1000000000000", estimate = "0xc350"
        let block = self.block
        install { method, params in
            switch method {
            case "eth_chainId": return "0x1"
            case "eth_getTransactionCount": return nonce
            case "eth_getBlockByNumber": return ["baseFeePerGas": "0xa", "number": "0x10", "hash": block]
            case "eth_gasPrice": return "0x16"
            case "eth_maxPriorityFeePerGas": return "0x2"
            case "eth_getCode": return code
            case "eth_getBalance": return balance
            case "eth_estimateGas": return estimate
            case "eth_sendRawTransaction":
                writes += 1
                let raw = try XCTUnwrap(params.first as? String)
                return try Data(hexStringSSF: raw).keccak256().toHex(includePrefix: true)
            case "eth_getTransactionReceipt": return NSNull()
            default: throw URLError(.unsupportedURL)
            }
        }
        func review(_ changes: [String: String] = [:]) async throws -> EVMWebsiteTransactionReview {
            try await network.prepare(fields: websiteFields.merging(changes) { _, b in b }, chainID: chain, address: websiteSender, walletID: request.walletID)
        }
        for type in ["0x0", "0x2"] {
            let auth = try await review(["type": type])
            XCTAssertEqual(auth.maxNetworkFeeWei, "1320000")
            XCTAssertEqual(auth.data, approveData)
            XCTAssertEqual(auth.nonce, "1")
            XCTAssertEqual(auth.maxPriorityFeePerGasWei, type == "0x0" ? nil : "2")
            let raw = try await network.execute(auth, walletID: request.walletID, approval: .password(password), broadcast: false, validate: {})
            XCTAssertEqual(try Data(hexStringSSF: raw).keccak256().toHex(includePrefix: true), wireHashes[type])
            do {
                _ = try await network.execute(auth, walletID: request.walletID, approval: .password(password), broadcast: true, validate: {})
                XCTFail("Reused a consumed review")
            } catch { guard case WalletError.transferRejected = error else { throw error } }
        }
        let reviewed = try await review()
        do {
            _ = try await network.execute(reviewed, walletID: request.walletID, approval: .password("wrong"), broadcast: true, validate: {})
            XCTFail("Signed without authentication")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        nonce = "0x2"
        do {
            _ = try await network.execute(reviewed, walletID: request.walletID, approval: .password(password), broadcast: true, validate: {})
            XCTFail("Changed the reviewed nonce")
        } catch { guard case WalletError.transferRejected = error else { throw error } }
        nonce = "0x1"
        estimate = "0xea61"
        do { _ = try await review(); XCTFail("Allowed insufficient gas") }
        catch { guard case WalletError.transferRejected = error else { throw error } }
        estimate = "0xc350"
        balance = "0x1"
        do { _ = try await review(); XCTFail("Allowed an unfunded transaction") }
        catch { guard case WalletError.transferRejected = error else { throw error } }
        balance = "0x1000000000000"
        code = "0x"
        do { _ = try await review(); XCTFail("Called an address without deployed contract code") }
        catch { guard case WalletError.transferRejected = error else { throw error } }
        code = "0x6000"
        let checks = WebsiteValidationCounter()
        do {
            _ = try await network.execute(reviewed, walletID: request.walletID, approval: .password(password), broadcast: true) {
                try await checks.rejectWrite()
            }
            XCTFail("Broadcast after request withdrawal")
        } catch { guard case WalletError.transferRejected = error else { throw error } }
        XCTAssertEqual(writes, 0)
        let fresh = try await review()
        let hash = try await network.execute(fresh, walletID: request.walletID, approval: .password(password), broadcast: true, validate: {})
        XCTAssertEqual(hash, wireHashes["0x2"])
        XCTAssertEqual(writes, 1)
    }

    func testWebsitePermit2EthersSignatureAndInvalidWidths() async throws {
        let request = try await request()
        let spender = "0x" + String(repeating: "45", count: 20)
        func permit(_ amount: String = "123456789012345678901234", expiration: String = "2800000000", nonce: String = "17",
                    deadline: String = "2750000000") -> EVMPermit2Allowance {
            .init(chainID: 1, token: destination, spender: spender, amount: amount, expiration: expiration, nonce: nonce, sigDeadline: deadline)
        }
        // ethers 6.17 Wallet.signTypedData with the reference PermitSingle schema.
        let signature = try await store.sign(permit: permit(), address: websiteSender, walletID: request.walletID, approval: .password(password))
        XCTAssertEqual(signature, "0x8fa9f3b6e1a426f1cca63f184e84eee0d23baee92daef0c419e97409f0e2881f180a1302d9bcf980abc2014203f67ee96d802fa5104b99c57414264fd975830a1c")
        for bad in [permit("-1"), permit(String(repeating: "9", count: 50)), permit(expiration: "281474976710656"),
                    permit(nonce: "281474976710656"), permit(deadline: String(repeating: "9", count: 78))] {
            XCTAssertThrowsError(try bad.signingPreimage())
        }
        do {
            _ = try await store.sign(permit: permit(), address: destination, walletID: request.walletID, approval: .password(password))
            XCTFail("Signed permit for another address")
        } catch { guard case WalletError.transferRejected = error else { throw error } }
    }
}

private actor WebsiteValidationCounter {
    var checks = 0
    func rejectWrite() throws {
        checks += 1
        if checks >= 3 { throw WalletError.transferRejected("Request withdrawn") }
    }
}
