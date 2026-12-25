import XCTest

// Shared with the Mac packages through a symbolic link.
#if canImport(WalletCore)
    @testable import WalletCore
#else
    @testable import fearless
#endif

/// The official vectors of hyperledger-iroha `fixtures/`, copied byte for byte.
enum IrohaFixture {
    static func load(_ name: String) throws -> [String: Any] {
        var folder = URL(fileURLWithPath: #filePath)
        while folder.path != "/" {
            folder.deleteLastPathComponent()
            let file = folder.appendingPathComponent("fearlessTests/Fixtures/Iroha/\(name).json")
            if FileManager.default.fileExists(atPath: file.path) {
                return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            }
        }
        throw CocoaError(.fileNoSuchFile)
    }

    static func bytes(_ hex: String) -> Data {
        let digits = Array(hex.utf8)
        return Data(stride(from: 0, to: digits.count, by: 2).map { offset in
            UInt8(String(decoding: digits[offset ..< offset + 2], as: UTF8.self), radix: 16) ?? 0
        })
    }

    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// An account of the Taira ledger on data model 5 and its recorded key, read from GET /v1/accounts on 2026-12-23.
    static let liveTairaAddress = "testQﾏｽjｺaｲヰ3ﾘYJzySdｴｺﾇﾒｸKjｱﾐﾄｼfkｴﾃcMSuiVヰ3jAAｼﾑﾀﾊｦDPﾀmykﾏNｳｸusLCCHMY"
    static let liveTairaKey = "28d8e89aedb292a7e5e4b5494122653600f27e9fe8d7ed9eb8800c5b9259b7d2"
}

final class IrohaAccountIDTests: XCTestCase {
    private let taira = 369, nexus = 753

    private func errorOf(_ action: () throws -> Void) -> String {
        do {
            try action()
            return "no error"
        } catch {
            return (error as? IrohaAddressError)?.code.rawValue ?? "\(error)"
        }
    }

    private func cases(_ file: String, _ name: String, count: Int) throws -> [[String: Any]] {
        let cases = try XCTUnwrap(IrohaFixture.load(file)[name] as? [[String: Any]])
        XCTAssertEqual(cases.count, count)
        return cases
    }

    private func text(_ value: Any?, _ key: String) throws -> String {
        try XCTUnwrap((value as? [String: Any])?[key] as? String, key)
    }

    func testReproducesEveryPositiveVector() throws {
        for vector in try cases("id_commitment_vectors", "positive", count: 10) {
            let name = try text(vector, "case_id")
            let id = try text(vector, "id_hex"), canonical = try text(vector, "canonical_hex")
            let preimage = try IrohaFixture.bytes(text(vector, "preimage_hex"))
            let kind = try text(vector, "class")
            let head = Data([try XCTUnwrap(preimage.first), kind == "single" ? IrohaFixture.bytes(id)[1] : 0])
            XCTAssertEqual(IrohaFixture.hex(head + IrohaAccountID.digest(preimage)), id, name)
            XCTAssertEqual(canonical, "0x" + id, name)
            XCTAssertEqual("\(try IrohaAddressCodec.parseAccountIDHex(canonical).accountClass)", kind, name)

            for (sentinel, network) in [("sora", nexus), ("test", taira)] {
                let address = try text(vector["i105"], sentinel)
                XCTAssertEqual(address.unicodeScalars.count, vector["i105_chars"] as? Int, name)
                XCTAssertEqual(try IrohaAddressCodec.encodeCanonicalHex(canonical, chainDiscriminant: network), address, name)
                let parsed = try IrohaAddressCodec.parse(address, expectedDiscriminant: network, dataModel: .committed)
                XCTAssertEqual("\(parsed.accountClass)", kind, name)
                XCTAssertEqual(parsed.canonicalHex, canonical, name)
                XCTAssertEqual(IrohaFixture.hex(parsed.accountID), id, name)
                XCTAssertNil(parsed.publicKeyHex, "\(name): nothing can read a key from the address")
            }

            let controller = vector["controller"] as? [String: Any]
            guard controller?["kind"] as? String == "single",
                  let algorithm = NexusKeyAlgorithm(rawValue: try text(controller, "algorithm")) else { continue }
            let key = try text(controller, "public_key_hex"), address = try text(vector["i105"], "test")
            XCTAssertEqual(try IrohaAddressCodec.canonicalHex(publicKeyHex: key, dataModel: .committed), canonical, name)
            XCTAssertEqual(try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: taira, dataModel: .committed), address, name)
            XCTAssertEqual(
                try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: nexus, dataModel: .committed),
                try text(vector["i105"], "sora"), name
            )
            XCTAssertEqual(try IrohaAddressCodec.parse(address, expectedDiscriminant: taira, dataModel: .committed).algorithm, algorithm, name)
        }
    }

    func testHandlesEveryNegativeVector() throws {
        let positive = try cases("id_commitment_vectors", "positive", count: 10)
        var refusedByNode = [String]()
        for vector in try cases("id_commitment_vectors", "negative", count: 22) {
            let name = try text(vector, "case_id"), layer = try text(vector, "layer")
            guard layer != "admission" else {
                // Refusals of a node about a transaction's witness; `NativeXorTransfer` writes the only one this wallet
                // sends. The wallet never makes the ID that N15 forbids.
                refusedByNode.append(name)
                if let forbidden = vector["forbidden_id_hex"] as? String {
                    XCTAssertFalse(positive.contains { $0["id_hex"] as? String == forbidden })
                }
                continue
            }
            let parse = {
                switch layer {
                case "i105":
                    _ = try IrohaAddressCodec.parse(
                        self.text(vector, "input"),
                        expectedDiscriminant: vector["chain_discriminant"] as? Int,
                        dataModel: .committed
                    )
                case "hex": _ = try IrohaAddressCodec.parseAccountIDHex(self.text(vector, "input"))
                default: _ = try IrohaAddressCodec.parseAccountID([UInt8](IrohaFixture.bytes(self.text(vector, "input_hex"))))
                }
            }
            if vector["outcome"] as? String == "error" {
                XCTAssertEqual(errorOf(parse), try text(vector, "expected_error"), name)
                continue
            }

            XCTAssertEqual(vector["outcome"] as? String, "parses", name)
            let id = try text(vector, "input_hex")
            let parsed = try IrohaAddressCodec.parseAccountID([UInt8](IrohaFixture.bytes(id)))
            let expected = try XCTUnwrap(vector["parsed"] as? [String: Any])
            XCTAssertEqual("\(parsed.accountClass)", expected["class"] as? String, name)
            XCTAssertEqual(Int(IrohaFixture.bytes(id)[1]), expected["curve_id"] as? Int, name)
            // N13 and N14 hash a key under another suite's curve: the key does not control the account they name.
            let address = try IrohaAddressCodec.encodeCanonicalHex("0x" + id, chainDiscriminant: taira)
            for other in positive {
                guard let key = (other["controller"] as? [String: Any])?["public_key_hex"] as? String else { continue }
                XCTAssertFalse(IrohaAddressCodec.accountHasKey(address, publicKeyHex: key, chainDiscriminant: taira), name)
            }
        }
        XCTAssertEqual(refusedByNode, ["N15", "N16", "N17", "N18", "N19", "N20"])
    }

    func testMovesEveryEarlierSingleKeyAddressToItsNewOne() throws {
        var moved = 0
        for vector in try cases("rekey_vectors", "positive", count: 30) {
            let name = try text(vector, "case_id")
            let networks = [("sora", nexus), ("test", taira)]
            for (sentinel, network) in networks {
                guard let retired = (vector["retired_i105"] as? [String: Any])?[sentinel] as? String else { continue }
                // Only the suites this wallet has keys for can be stored in it or paid.
                guard (try? IrohaAddressCodec.parse(retired, dataModel: .keyed)) != nil else {
                    XCTAssertNil(IrohaAddressCodec.committedAddress(retired), name)
                    continue
                }
                let new = try text(vector["new_i105"], sentinel)
                XCTAssertEqual(IrohaAddressCodec.committedAddress(retired), new, name)
                XCTAssertEqual(IrohaAddressCodec.committedAddress(new), new, name)
                XCTAssertEqual(IrohaAddressCodec.format(of: retired, chainDiscriminant: network), .current, name)
                XCTAssertEqual(IrohaAddressCodec.format(of: new, chainDiscriminant: network), .newer, name)
                moved += 1
            }
        }
        XCTAssertGreaterThan(moved, 0)
        // The value only compares accounts, so it does not check that a key can exist. The rest of the refusals are about
        // the network and the form that a ledger remark expects.
        let malformed = ["non_canonical_encoding", "invalid_multisig_policy", "unassigned_curve", "malformed_literal", "bad_checksum"]
        let refused = try cases("rekey_vectors", "negative", count: 23).filter { malformed.contains($0["refusal"] as? String ?? "") }
        XCTAssertEqual(refused.count, 13)
        for vector in refused {
            let address = try text(vector, "i105"), name = try text(vector, "case_id")
            XCTAssertNil(IrohaAddressCodec.committedAddress(address), name)
        }
    }

    func testReproducesTheCommittedAddressOfALedgerAccountFromItsKey() throws {
        let address = IrohaFixture.liveTairaAddress, key = IrohaFixture.liveTairaKey
        XCTAssertEqual(try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: taira, dataModel: .committed), address)
        XCTAssertEqual(try IrohaAddressCodec.parse(address, expectedDiscriminant: taira, dataModel: .committed), IrohaAddressDetails(
            chainDiscriminant: taira,
            network: .taira,
            canonicalHex: "0x040104a9d5bd5e83192809348457835fdd1381bb36c813f1e3682102e3351217c1766b3f82263ecd0e0cc4e6439fd554a85d",
            dataModel: .committed,
            publicKeyHex: nil,
            i105: address
        ))
        // Taira runs data model 4, so this wallet signs for no account that is written this way.
        XCTAssertFalse(IrohaAddressCodec.accountHasKey(address, publicKeyHex: key, chainDiscriminant: taira))
        let current = try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: taira)
        XCTAssertTrue(IrohaAddressCodec.accountHasKey(current, publicKeyHex: key, chainDiscriminant: taira))
    }

    /// taira.sora.org answers for the ledger of October 2026 on data model 4 (read on 2026-12-25). The ledger that the
    /// reset of 22 December founded has its own host.
    func testPinsTheLedgerThatAnswersAtThePublicHost() {
        XCTAssertEqual(
            IrohaPinnedLedger.taira.genesis, "hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774"
        )
        XCTAssertEqual(IrohaPinnedLedger.taira.dataModel, .keyed)
        XCTAssertEqual(IrohaPinnedLedger.minamoto.dataModel, .keyed)
    }

    func testWritesAndReadsEachNetworkOnlyInItsOwnFormat() throws {
        let key = IrohaFixture.liveTairaKey
        let test = try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: taira)
        let main = try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: nexus)
        let newerTest = try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: taira, dataModel: .committed)
        let newerMain = try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: nexus, dataModel: .committed)
        XCTAssertTrue(test.hasPrefix("testuﾛ1"))
        XCTAssertTrue(main.hasPrefix("sorauﾛ1"))
        let problem = { IrohaRecipientProblem.find(in: $0, chainDiscriminant: $1) }
        for (network, address, newer, others) in [(taira, test, newerTest, [main, newerMain]), (nexus, main, newerMain, [test, newerTest])] {
            XCTAssertNil(problem(address, network))
            XCTAssertEqual(errorOf { _ = try IrohaAddressCodec.parse(newer, expectedDiscriminant: network) }, "ERR_INVALID_NORM_VERSION")
            XCTAssertEqual(problem(newer, network), .newer)
            for other in others {
                XCTAssertEqual(
                    errorOf { _ = try IrohaAddressCodec.parse(other, expectedDiscriminant: network) }, "ERR_UNEXPECTED_NETWORK_PREFIX"
                )
                XCTAssertEqual(problem(other, network), .invalid)
            }
            for text in [String(address.dropLast()) + "1", "not an address"] { XCTAssertEqual(problem(text, network), .invalid) }
            XCTAssertNil(IrohaAddressCodec.retiredAddress(publicKeyHex: key, chainDiscriminant: network))
            XCTAssertEqual(IrohaAddressCodec.committedAddress(address), newer)
        }
        XCTAssertNotEqual(IrohaAddressCodec.committedAddress(main), newerTest, "one network's address never names another's account")
    }

    func testAsksForTheDataModelOfANetworkTheWalletDoesNotPin() throws {
        let key = IrohaFixture.liveTairaKey
        XCTAssertEqual(errorOf { _ = try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: 0) }, "ERR_UNKNOWN_DATA_MODEL")
        let dev = try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: 0, dataModel: .committed)
        XCTAssertEqual(errorOf { _ = try IrohaAddressCodec.parse(dev) }, "ERR_UNKNOWN_DATA_MODEL")
        XCTAssertEqual(try IrohaAddressCodec.parse(dev, expectedDiscriminant: 0, dataModel: .committed).dataModel, .committed)
        XCTAssertNil(IrohaAddressCodec.format(of: dev, chainDiscriminant: 0))
    }

    func testRefusesOverlongTextBeforeDoingWorkOnIt() {
        for (count, code) in [(16_385, "ERR_DECODE_RESOURCE_LIMIT"), (16_384, "ERR_INVALID_LENGTH")] {
            let text = "test" + String(repeating: "1", count: count)
            XCTAssertEqual(errorOf { _ = try IrohaAddressCodec.parse(text, expectedDiscriminant: 369) }, code)
        }
    }
}
