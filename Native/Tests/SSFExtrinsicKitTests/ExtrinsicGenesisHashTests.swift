import XCTest

@testable import SSFExtrinsicKit

final class ExtrinsicGenesisHashTests: XCTestCase {
    // Catalog chain ids are the genesis hashes, written without a prefix.
    private let polkadot = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"
    private let kusama = "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe"

    func testCanonicalFormIsPrefixedAndLowercase() {
        let expected = "0x" + polkadot

        XCTAssertEqual(ExtrinsicGenesisHash.canonical(polkadot), expected)
        XCTAssertEqual(ExtrinsicGenesisHash.canonical("0x" + polkadot), expected)
        XCTAssertEqual(ExtrinsicGenesisHash.canonical("0X" + polkadot.uppercased()), expected)
        XCTAssertEqual(ExtrinsicGenesisHash.canonical(polkadot.uppercased()), expected)
    }

    func testCanonicalRejectsAnythingThatIsNotA32ByteHash() {
        let malformed = [
            "",
            "0x",
            "polkadot",
            "1",
            String(polkadot.dropLast()),
            polkadot + "0",
            "0x" + String(polkadot.dropLast()),
            "0x" + polkadot + "00",
            "0x0x" + polkadot,
            // 20-byte account style value and a 64-byte value
            String(polkadot.prefix(40)),
            polkadot + polkadot,
            // a single non-hex digit in an otherwise valid hash
            "g" + String(polkadot.dropFirst()),
            // whitespace around or inside the hash is not trimmed
            " " + polkadot,
            polkadot + "\n",
            String(polkadot.prefix(32)) + " " + String(polkadot.suffix(31))
        ]

        for value in malformed {
            XCTAssertNil(ExtrinsicGenesisHash.canonical(value), "\(value.debugDescription)")
        }
    }

    func testVerifyReturnsTheCanonicalExpectedHashForEverySpelling() throws {
        let spellings = [polkadot, "0x" + polkadot, polkadot.uppercased(), "0x" + polkadot.uppercased()]

        for expected in spellings {
            for reported in spellings {
                XCTAssertEqual(
                    try ExtrinsicGenesisHash.verify(reported: reported, expected: expected),
                    "0x" + polkadot
                )
            }
        }
    }

    func testVerifyRefusesAnotherNetwork() {
        XCTAssertThrowsError(
            try ExtrinsicGenesisHash.verify(reported: "0x" + kusama, expected: polkadot)
        ) { error in
            XCTAssertEqual(
                error as? ExtrinsicGenesisHashError,
                .mismatch(expected: "0x" + polkadot, reported: "0x" + kusama)
            )
        }
    }

    func testVerifyRefusesAHashThatDiffersInASingleDigit() {
        var reported = Array(polkadot)
        reported[63] = reported[63] == "0" ? "1" : "0"
        let regenesised = String(reported)

        XCTAssertThrowsError(
            try ExtrinsicGenesisHash.verify(reported: "0x" + regenesised, expected: polkadot)
        ) { error in
            XCTAssertEqual(
                error as? ExtrinsicGenesisHashError,
                .mismatch(expected: "0x" + polkadot, reported: "0x" + regenesised)
            )
        }
    }

    func testVerifyReportsAMalformedExpectationBeforeLookingAtTheNode() {
        XCTAssertThrowsError(try ExtrinsicGenesisHash.verify(reported: "nonsense", expected: "")) { error in
            XCTAssertEqual(error as? ExtrinsicGenesisHashError, .malformedExpectedHash(""))
        }

        XCTAssertThrowsError(
            try ExtrinsicGenesisHash.verify(reported: "0x" + polkadot, expected: "polkadot")
        ) { error in
            XCTAssertEqual(error as? ExtrinsicGenesisHashError, .malformedExpectedHash("polkadot"))
        }
    }

    func testVerifyRefusesAMalformedNodeAnswer() {
        for reported in ["", "0x", "0x1234", "null", "0x" + polkadot + "00"] {
            XCTAssertThrowsError(try ExtrinsicGenesisHash.verify(reported: reported, expected: polkadot)) {
                XCTAssertEqual($0 as? ExtrinsicGenesisHashError, .malformedReportedHash(reported))
            }
        }
    }
}
