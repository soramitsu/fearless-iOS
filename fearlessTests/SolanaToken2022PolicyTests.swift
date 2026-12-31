@testable import fearless
import XCTest

/// Each Token-2022 extension on a mint and on an account: sent with, or refused with its own reason.
final class SolanaToken2022PolicyTests: XCTestCase {
    private typealias Extensions = [(SolanaTokenExtension, [UInt8])]

    // MARK: - Mints

    func testAPlainMintAndEveryHarmlessExtensionAreSent() throws {
        XCTAssertEqual(try Self.mint([]), 170)
        let harmless: Extensions = [
            (.metadataPointer, Self.filled(64)), (.tokenMetadata, Self.filled(131)), (.groupPointer, Self.filled(64)),
            (.tokenGroup, Self.filled(80)), (.groupMemberPointer, Self.filled(64)), (.tokenGroupMember, Self.filled(72)),
            (.mintCloseAuthority, Self.filled(32)), (.permanentDelegate, Self.filled(32)),
            (.confidentialTransferMint, Self.filled(65))
        ]
        for item in harmless {
            XCTAssertEqual(try Self.mint([item]), 170, "\(item.0)")
        }
        XCTAssertEqual(try Self.mint(harmless), 170)
    }

    func testATransferFeeIsSentWithOnlyWhileBothRatesAreZero() throws {
        XCTAssertEqual(try Self.mint([(.transferFeeConfig, Self.fee())]), 182)
        for fee in [Self.fee(older: 1), Self.fee(newer: 1), Self.fee(older: 256), Self.fee(newer: 256)] {
            Self.refuses(.tokenChargesTransferFee) { try Self.mint([(.transferFeeConfig, fee)]) }
        }
    }

    func testTheConfidentialFeeIsSentWithOnlyNextToAZeroFee() throws {
        let confidential = (SolanaTokenExtension.confidentialTransferFeeConfig, Self.filled(129))
        XCTAssertEqual(try Self.mint([(.transferFeeConfig, Self.fee()), confidential]), 182)
        XCTAssertEqual(try Self.mint([confidential, (.transferFeeConfig, Self.fee())]), 182)
        Self.refuses(.tokenChargesTransferFee) { try Self.mint([(.transferFeeConfig, Self.fee(newer: 5)), confidential]) }
        Self.refuses(.unsupportedTokenExtension) { try Self.mint([confidential]) }
    }

    func testAHookIsSentWithOnlyWithoutAProgram() throws {
        XCTAssertEqual(try Self.mint([(.transferHook, Self.filled(32) + [UInt8](repeating: 0, count: 32))]), 175)
        for position in [32, 63] {
            var hook = [UInt8](repeating: 0, count: 64)
            hook[position] = 1
            Self.refuses(.tokenUsesTransferHook) { try Self.mint([(.transferHook, hook)]) }
        }
    }

    func testAPausableTokenIsSentOnlyWhileItIsNotPaused() throws {
        XCTAssertEqual(try Self.mint([(.pausableConfig, Self.filled(32) + [0])]), 174)
        Self.refuses(.tokenIsPaused) { try Self.mint([(.pausableConfig, Self.filled(32) + [1])]) }
    }

    func testATokenThatStartsFrozenIsSentOnlyToAnAccountThatExists() throws {
        XCTAssertEqual(try Self.mint([(.defaultAccountState, [1])]), 170)
        XCTAssertEqual(try Self.mint([(.defaultAccountState, [2])], recipientHasAccount: true), 170)
        Self.refuses(.tokenAccountsStartFrozen) { try Self.mint([(.defaultAccountState, [2])]) }
        Self.refuses(.tokenAccountsStartFrozen) { try Self.mint([(.defaultAccountState, [0])]) }
    }

    func testTokensThatDoNotMoveOrShowAnotherAmountAreRefused() {
        Self.refuses(.tokenNotTransferable) { try Self.mint([(.nonTransferable, [])]) }
        Self.refuses(.tokenAmountIsScaled) { try Self.mint([(.interestBearingConfig, Self.filled(52))]) }
        Self.refuses(.tokenAmountIsScaled) { try Self.mint([(.scaledUiAmountConfig, Self.filled(56))]) }
    }

    func testEveryOtherExtensionOfAMintIsRefused() {
        let judged: Set<SolanaTokenExtension> = [
            .metadataPointer, .tokenMetadata, .groupPointer, .tokenGroup, .groupMemberPointer, .tokenGroupMember,
            .mintCloseAuthority, .permanentDelegate, .confidentialTransferMint, .transferFeeConfig,
            .confidentialTransferFeeConfig, .transferHook, .pausableConfig, .defaultAccountState, .nonTransferable,
            .interestBearingConfig, .scaledUiAmountConfig
        ]
        let others = SolanaTokenExtension.allCases.filter { !judged.contains($0) }
        XCTAssertEqual(others.count, 10)
        for kind in others {
            Self.refuses(.unsupportedTokenExtension, "\(kind)") { try Self.mint([(kind, Self.filled(kind.length ?? 1))]) }
        }
        // Numbers that did not exist when this version was written.
        for number in [UInt16(0), 28, 29, 500, .max] {
            Self.refuses(.unsupportedTokenExtension, "\(number)") {
                try SolanaToken2022Policy.checkMint(
                    Self.bytes(SolanaToken2022Policy.mintSize, 1, [(number, [1, 2, 3])]), recipientHasAccount: true
                )
            }
        }
    }

    func testTheNewAccountIsAsLargeAsItsExtensionsNeed() throws {
        let hook = (SolanaTokenExtension.transferHook, [UInt8](repeating: 0, count: 64))
        let pausable = (SolanaTokenExtension.pausableConfig, [UInt8](repeating: 0, count: 33))
        XCTAssertEqual(SolanaTokenProgram.splToken.associatedAccountSize, 165)
        XCTAssertEqual(try Self.mint([(.transferFeeConfig, Self.fee()), hook]), 187)
        XCTAssertEqual(try Self.mint([(.transferFeeConfig, Self.fee()), hook, pausable]), 191)
    }

    // MARK: - Accounts

    func testAnAccountMayCarryWhatDoesNotChangeATransfer() throws {
        let allowed: Extensions = [
            (.immutableOwner, []), (.transferFeeAmount, Self.filled(8)), (.transferHookAccount, [1]),
            (.pausableAccount, []), (.cpiGuard, [1])
        ]
        for side in [SolanaToken2022Policy.Side.sender, .recipient] {
            XCTAssertNoThrow(try Self.account([], side))
            for item in allowed {
                XCTAssertNoThrow(try Self.account([item], side), "\(item.0)")
            }
            XCTAssertNoThrow(try Self.account(allowed, side))
        }
    }

    func testOnlyTheRecipientsMemoSettingMatters() {
        XCTAssertNoThrow(try Self.account([(.memoTransfer, [0])], .recipient))
        XCTAssertNoThrow(try Self.account([(.memoTransfer, [1])], .sender))
        Self.refuses(.recipientRequiresMemo) { try Self.account([(.memoTransfer, [1])], .recipient) }
    }

    func testOnlyTheRecipientsConfidentialSettingMatters() {
        var closed = Self.filled(295)
        closed[262] = 0
        XCTAssertNoThrow(try Self.account([(.confidentialTransferAccount, Self.filled(295))], .recipient))
        XCTAssertNoThrow(try Self.account([(.confidentialTransferAccount, closed)], .sender))
        Self.refuses(.recipientTakesConfidentialOnly) {
            try Self.account([(.confidentialTransferAccount, closed)], .recipient)
        }
    }

    func testEveryOtherExtensionOfAnAccountIsRefusedOnBothSides() {
        let judged: Set<SolanaTokenExtension> = [
            .immutableOwner, .transferFeeAmount, .transferHookAccount, .pausableAccount, .cpiGuard, .memoTransfer,
            .confidentialTransferAccount
        ]
        for side in [SolanaToken2022Policy.Side.sender, .recipient] {
            for kind in SolanaTokenExtension.allCases where !judged.contains(kind) {
                Self.refuses(.unsupportedTokenExtension, "\(kind)") {
                    try Self.account([(kind, Self.filled(kind.length ?? 1))], side)
                }
            }
            Self.refuses(.unsupportedTokenExtension) {
                try SolanaToken2022Policy.checkAccount(
                    Self.bytes(SolanaToken2022Policy.accountSize, 2, [(28, [])]), side: side
                )
            }
        }
    }

    // MARK: - Layout

    func testBytesThatDoNotAddUpAreRefused() {
        let good = Self.bytes(SolanaToken2022Policy.mintSize, 1, [(18, Self.filled(64))])
        XCTAssertNoThrow(try SolanaToken2022Policy.checkMint(good, recipientHasAccount: false))
        var wrongType = good
        wrongType[165] = 2
        var dirtyPadding = good
        dirtyPadding[120] = 1
        let twice = Self.bytes(SolanaToken2022Policy.mintSize, 1, [(18, Self.filled(64)), (18, Self.filled(64))])
        let wrongLength = Self.bytes(SolanaToken2022Policy.mintSize, 1, [(18, Self.filled(63))])
        let layouts: [(String, Data)] = [
            ("wrong type", wrongType), ("padding", dirtyPadding), ("twice", twice), ("length", wrongLength),
            ("cut", good.dropLast()), ("one more byte", good + [0]), ("four more bytes cut", good + [18, 0, 64, 0]),
            ("one byte more than a plain mint", good.prefix(83)), ("no extension", good.prefix(166)), ("empty", Data())
        ]
        for (name, bytes) in layouts {
            Self.refuses(.unsupportedTokenProgram, name) {
                try SolanaToken2022Policy.checkMint(Data(bytes), recipientHasAccount: true)
            }
        }
    }

    func testTheTwoBytesThatKeepAnAccountApartFromAMultisignatureAreKnown() throws {
        // 166 + 4 + 185 = 355, the size of a multisignature account; the program makes it 357.
        let metadata = Self.bytes(SolanaToken2022Policy.mintSize, 1, [(19, Self.filled(185))])
        XCTAssertEqual(metadata.count, 355)
        XCTAssertEqual(try SolanaToken2022Policy.checkMint(metadata + [0, 0], recipientHasAccount: false), 170)
        Self.refuses(.unsupportedTokenProgram) {
            try SolanaToken2022Policy.checkMint(metadata + [0, 1], recipientHasAccount: false)
        }
    }

    // MARK: - Real mints, as api.mainnet-beta.solana.com returned them on 31 December 2026

    func testRealMintsAreJudgedByTheirOwnBytes() throws {
        let pyusd = try Self.live(LiveMint.pyusd)
        XCTAssertEqual(try SolanaToken2022Policy.checkMint(pyusd, recipientHasAccount: false), 187)
        XCTAssertEqual(
            try SolanaToken2022Policy.checkMint(Self.live(LiveMint.metadataOnly), recipientHasAccount: false), 170
        )
        Self.refuses(.tokenChargesTransferFee) {
            try SolanaToken2022Policy.checkMint(Self.live(LiveMint.bern), recipientHasAccount: true)
        }
        Self.refuses(.tokenAmountIsScaled) {
            try SolanaToken2022Policy.checkMint(Self.live(LiveMint.tslax), recipientHasAccount: true)
        }
        XCTAssertEqual(
            Set(try SolanaToken2022Policy.read(pyusd, plainSize: SolanaToken2022Policy.mintSize, type: 1).keys),
            [
                .mintCloseAuthority, .permanentDelegate, .transferFeeConfig, .confidentialTransferMint,
                .confidentialTransferFeeConfig, .transferHook, .metadataPointer, .tokenMetadata
            ]
        )
    }

    // MARK: - Helpers

    private static func mint(_ extensions: Extensions, recipientHasAccount: Bool = false) throws -> Int {
        try SolanaToken2022Policy.checkMint(
            bytes(SolanaToken2022Policy.mintSize, 1, extensions.map { ($0.0.rawValue, $0.1) }),
            recipientHasAccount: recipientHasAccount
        )
    }

    private static func account(_ extensions: Extensions, _ side: SolanaToken2022Policy.Side) throws {
        try SolanaToken2022Policy.checkAccount(
            bytes(SolanaToken2022Policy.accountSize, 2, extensions.map { ($0.0.rawValue, $0.1) }), side: side
        )
    }

    private static func bytes(_ plainSize: Int, _ type: UInt8, _ extensions: [(UInt16, [UInt8])]) -> Data {
        guard !extensions.isEmpty else { return Data(count: plainSize) }
        return extensions.reduce(into: Data(count: SolanaToken2022Policy.accountSize) + [type]) { data, item in
            data.append(contentsOf: [UInt8(item.0 & 0xFF), UInt8(item.0 >> 8)])
            data.append(contentsOf: [UInt8(item.1.count & 0xFF), UInt8(item.1.count >> 8)])
            data.append(contentsOf: item.1)
        }
    }

    private static func filled(_ count: Int) -> [UInt8] {
        [UInt8](repeating: 1, count: count)
    }

    /// Everything but the two rates is set, as an issuer that kept its authority and collected fees before would have it.
    private static func fee(older: UInt16 = 0, newer: UInt16 = 0) -> [UInt8] {
        var bytes = filled(108)
        bytes[88] = UInt8(older & 0xFF)
        bytes[89] = UInt8(older >> 8)
        bytes[106] = UInt8(newer & 0xFF)
        bytes[107] = UInt8(newer >> 8)
        return bytes
    }

    private static func live(_ base64: String) throws -> Data {
        try XCTUnwrap(Data(base64Encoded: base64))
    }

    private static func refuses<T>(
        _ expected: SolanaTransferRefusal, _ name: String = "", line: UInt = #line, _ check: () throws -> T
    ) {
        XCTAssertThrowsError(try check(), name, line: line) {
            XCTAssertEqual($0 as? SolanaTransferRefusal, expected, name, line: line)
        }
    }

    private enum LiveMint {
        /// 2b1kV6DkPAnxd5ixfnxCpjxmKwqjjaYmCZfHsFu24GXo
        static let pyusd =
            "AQAAALiUR3j6qjM6rsRVVI5a6c6J+J3BH9vQQ7CNu0TnqQE4mvG6ZBd+AgAGAQEAAAAXhTJh72q4Uypn8FOGWq0xKT/PB88SCrW5oVcGVI3AKw" +
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "AQMAIAAXhTJh72q4Uypn8FOGWq0xKT/PB88SCrW5oVcGVI3AKwwAIAAXhTJh72q4Uypn8FOGWq0xKT/PB88SCrW5oVcGVI3AKwEAbAAXhTJh72" +
            "q4Uypn8FOGWq0xKT/PB88SCrW5oVcGVI3AKxeFMmHvarhTKmfwU4ZarTEpP88HzxIKtbmhVwZUjcArAAAAAAAAAABdAgAAAAAAAAAAAAAAAAAA" +
            "AABdAgAAAAAAAAAAAAAAAAAAAAAEAEEAF4UyYe9quFMqZ/BThlqtMSk/zwfPEgq1uaFXBlSNwCsAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "AAAAAAAAAQAIEAF4UyYe9quFMqZ/BThlqtMSk/zwfPEgq1uaFXBlSNwCscN+ZDO3ME3YJzeuQNm4vzxJ9bDmxJqNUzKLPlBpAcVwEAAAAAAAAA" +
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADgBAABeFMmHvarhTKmfwU4ZarTEpP88Hzx" +
            "IKtbmhVwZUjcArAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAASAEAAF4UyYe9quFMqZ/BThlqtMSk/zwfPEgq1uaFXBlSNwCsXkkg7" +
            "bIoqh7dHHYFPlZH5OVyECpzj2fTVun06S4p0nhMArgAXhTJh72q4Uypn8FOGWq0xKT/PB88SCrW5oVcGVI3AKxeSSDtsiiqHt0cdgU+Vkfk5XI" +
            "QKnOPZ9NW6fTpLinSeCgAAAFBheVBhbCBVU0QFAAAAUFlVU0RPAAAAaHR0cHM6Ly90b2tlbi1tZXRhZGF0YS5wYXhvcy5jb20vcHl1c2RfbWV0" +
            "YWRhdGEvcHJvZC9zb2xhbmEvcHl1c2RfbWV0YWRhdGEuanNvbgAAAAA="
        /// CKfatsPMUf8SkiURsDXs7eK6GWb4Jsd6UDbs7twMCWxo
        static let bern =
            "AAAAAF6FlBDp84quKJTnIC3eZq7d8SbOoKlPCfCAsA30E9mWwtqIs7xVAAAFAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "AQEAbACeKux3o+tagQ3C+8+h6rzjZF5OhOga4vLWDtM8fM7af54q7Hej61qBDcL7z6HqvONkXk6E6Bri8tYO0zx8ztp/evwDAAAAAABwAgAAAA" +
            "AAAACg3sWtyTU2pAG6AgAAAAAAAACg3sWtyTU2DQE="
        /// HeLp6NuQkmYB4pYWo2zYs22mESHXPQYzXbB8n4V98jwC
        static let metadataOnly =
            "AQAAAI4mbkn9A3MZoHEBhbNp4L4Bi7srG6orJA5rhPGDewHv71GuCx1KQw8JAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "ARIAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPdL4ddquabCvkmZZj/GoOGZdAAOg27zDFtihvQsAg+HEwCqAI4mbkn9A3MZoH" +
            "EBhbNp4L4Bi7srG6orJA5rhPGDewHv90vh12q5psK+SZlmP8ag4Zl0AA6DbvMMW2KG9CwCD4cFAAAAYWkxNnoFAAAAYWkxNnpQAAAAaHR0cHM6" +
            "Ly9pcGZzLmlvL2lwZnMvYmFma3JlaWdhZjRtbWlia21qbXo0bW40b3BzdnpiY3A3NGsyZWRsZHVpMmh4dGVjb2ZsYWx0b2c3eDQAAAAA"
        /// XsDoVfqeBukxuZHWhdvWHBhgEHjGNst4MLodqsJHzoB
        static let tslax =
            "AQAAAGVqQkIv6okUBqQZ0dHeCPQqhHlBtaGulevOYZrDFyk0BxZgjOIUAAAIAQEAAAB3AIFDZ6NnaT+OVNGHU009i1Jy4lYfCo9kFHlnTpMlIQ" +
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "ARIAQADU3/lsZTjnMy8xxz8JLyP0lGCJJgSEIQhzEt5loblMgwfoNYJBH+oUgvCZS4CqUSqXyU8l3yg77Fpno4H8hitKDAAgANTf+WxlOOczLz" +
            "HHPwkvI/SUYIkmBIQhCHMS3mWhuUyDBgABAAEZADgABm9ZIlHMR3R4JaWa0UIupDVz9SjaXe4q94ErMU+ZReMAAAAAAADwPwAAAAAAAAAAAAAA" +
            "AAAA8D8aACEAdwCBQ2ejZ2k/jlTRh1NNPYtScuJWHwqPZBR5Z06TJSEABABBANTf+WxlOOczLzHHPwkvI/SUYIkmBIQhCHMS3mWhuUyDAAAAAA" +
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADgBAANTf+WxlOOczLzHHPwkvI/SUYIkmBIQhCHMS3mWhuUyDAAAAAAAAAAAAAAAAAAAAAAAA" +
            "AAAAAAAAAAAAAAAAAAATAKUA1N/5bGU45zMvMcc/CS8j9JRgiSYEhCEIcxLeZaG5TIMH6DWCQR/qFILwmUuAqlEql8lPJd8oO+xaZ6OB/IYrSg" +
            "wAAABUZXNsYSB4U3RvY2sFAAAAVFNMQXhEAAAAaHR0cHM6Ly94c3RvY2tzLW1ldGFkYXRhLmJhY2tlZC5maS90b2tlbnMvU29sYW5hL1RTTEF4" +
            "L21ldGFkYXRhLmpzb24AAAAA"
    }
}
