import XCTest
@testable import fearless

final class BitcoinTransactionHistorySyncTests: XCTestCase {
    func testNormalizesOutgoingAndIncomingTransactionsFromEsplora() async throws {
        let client = FakeBitcoinIndexerClient(
            transactions: [
                Self.transaction(
                    txid: Self.txid1,
                    fee: 141,
                    status: BitcoinEsploraTxStatus(
                        confirmed: true,
                        blockHash: Self.blockHash,
                        blockHeight: 100,
                        blockTime: 1_710_000_000
                    ),
                    vin: [Self.input(Self.mainnetAddress, 100_000)],
                    vout: [Self.output(Self.counterparty, 60_000), Self.output(Self.mainnetAddress, 39_859)]
                ),
                Self.transaction(
                    txid: Self.txid2,
                    fee: 200,
                    status: BitcoinEsploraTxStatus(confirmed: false, blockHash: nil, blockHeight: nil, blockTime: nil),
                    vin: [Self.input(Self.counterparty, 75_200)],
                    vout: [Self.output(Self.mainnetAddress, 75_000)]
                ),
                Self.transaction(
                    txid: Self.txid3,
                    vin: [Self.input(Self.counterparty, 10_000)],
                    vout: [Self.output(Self.counterparty, 9_900)]
                )
            ]
        )

        let history = try await BitcoinTransactionHistorySync(client: client).history(
            address: Self.mainnetAddress,
            baseURL: "https://bitcoin.example/api",
            lastSeenTxid: Self.txid0.uppercased()
        )

        XCTAssertEqual(history.address, Self.mainnetAddress)
        XCTAssertEqual(history.network, .mainnet)
        XCTAssertEqual(history.nextLastSeenTxid, Self.txid3)
        XCTAssertEqual(client.lastAddress, Self.mainnetAddress)
        XCTAssertEqual(client.lastBaseURL, "https://bitcoin.example/api")
        XCTAssertEqual(client.lastSeenTxid, Self.txid0.uppercased())
        XCTAssertEqual(history.entries.count, 2)

        let outgoing = history.entries[0]
        XCTAssertEqual(outgoing.txid, Self.txid1)
        XCTAssertEqual(outgoing.blockHash, Self.blockHash)
        XCTAssertEqual(outgoing.blockHeight, 100)
        XCTAssertEqual(outgoing.timestamp, 1_710_000_000)
        XCTAssertEqual(outgoing.amountSats, 60_000)
        XCTAssertEqual(outgoing.feeSats, 141)
        XCTAssertEqual(outgoing.from, Self.mainnetAddress)
        XCTAssertEqual(outgoing.to, Self.counterparty)
        XCTAssertTrue(outgoing.outgoing)
        XCTAssertTrue(outgoing.confirmed)

        let incoming = history.entries[1]
        XCTAssertEqual(incoming.txid, Self.txid2)
        XCTAssertEqual(incoming.blockHash, Self.txid2)
        XCTAssertEqual(incoming.amountSats, 75_000)
        XCTAssertEqual(incoming.feeSats, 0)
        XCTAssertEqual(incoming.from, Self.counterparty)
        XCTAssertEqual(incoming.to, Self.mainnetAddress)
        XCTAssertFalse(incoming.outgoing)
        XCTAssertFalse(incoming.confirmed)
    }

    func testFiltersMalformedNoMovementAndNonPositiveAmountTransactions() async throws {
        let client = FakeBitcoinIndexerClient(
            transactions: [
                Self.transaction(
                    txid: Self.txid1,
                    vin: [BitcoinEsploraTransactionInput(prevout: BitcoinEsploraTransactionOutput(scriptPubKeyAddress: Self.mainnetAddress, value: nil))],
                    vout: [Self.output(Self.mainnetAddress, 900)]
                ),
                Self.transaction(
                    txid: Self.txid2,
                    fee: 141,
                    vin: [Self.input(Self.mainnetAddress, 1_000)],
                    vout: [Self.output(Self.mainnetAddress, 859)]
                ),
                Self.transaction(
                    txid: "not-a-txid",
                    vin: [Self.input(Self.counterparty, 2_000)],
                    vout: [Self.output(Self.mainnetAddress, 1_000)]
                )
            ]
        )

        let history = try await BitcoinTransactionHistorySync(client: client).history(address: Self.mainnetAddress)

        XCTAssertEqual(history.entries.count, 0)
        XCTAssertEqual(history.nextLastSeenTxid, Self.txid2)
    }

    func testRejectsWrongNetworkAddressBeforeFetchingHistory() async {
        let client = FakeBitcoinIndexerClient(transactions: [])

        do {
            _ = try await BitcoinTransactionHistorySync(client: client).history(address: Self.testnetAddress)
            XCTFail("Expected wrong-network Bitcoin address to be rejected")
        } catch {
            XCTAssertEqual(error as? BitcoinTransactionHistoryError, .invalidAddress)
            XCTAssertEqual(client.calls, 0)
        }

        let windowClient = FakeBitcoinIndexerClient()
        do {
            _ = try await BitcoinTransactionHistorySync(client: windowClient).historyWindow(address: Self.testnetAddress)
            XCTFail("Expected wrong-network Bitcoin address to be rejected")
        } catch {
            XCTAssertEqual(error as? BitcoinTransactionHistoryError, .invalidAddress)
            XCTAssertEqual(windowClient.calls, 0)
        }
    }

    func testHistoryWindowFollowsEsploraChainPagesUntilShortPage() async throws {
        let transactions = (1...27).map { Self.outgoingTransaction(txid: Self.txid(at: $0)) }
        let pageOneCursor = transactions[24].txid
        let client = FakeBitcoinIndexerClient(
            transactionProvider: { cursor in
                if cursor == nil {
                    return Array(transactions.prefix(25))
                }
                if cursor == pageOneCursor {
                    return Array(transactions.dropFirst(25))
                }

                return []
            }
        )

        let history = try await BitcoinTransactionHistorySync(client: client).historyWindow(
            address: Self.mainnetAddress,
            baseURL: "https://bitcoin.example/api"
        )

        XCTAssertEqual(client.calls, 2)
        XCTAssertEqual(client.lastSeenTxids, [nil, pageOneCursor])
        XCTAssertEqual(history.entries.count, 27)
        XCTAssertEqual(history.nextLastSeenTxid, transactions.last?.txid)
    }

    func testHistoryWindowStopsWhenPageRepeatsSameCursorAndEntries() async throws {
        let transactions = (1...25).map { Self.outgoingTransaction(txid: Self.txid(at: $0)) }
        let repeatedCursor = transactions.last?.txid
        let client = FakeBitcoinIndexerClient(
            transactionProvider: { cursor in
                if cursor == nil {
                    return transactions
                }
                if cursor == repeatedCursor {
                    return transactions
                }

                return []
            }
        )

        let history = try await BitcoinTransactionHistorySync(client: client).historyWindow(address: Self.mainnetAddress)

        XCTAssertEqual(client.calls, 2)
        XCTAssertEqual(client.lastSeenTxids, [nil, repeatedCursor])
        XCTAssertEqual(history.entries.count, 25)
        XCTAssertEqual(history.nextLastSeenTxid, repeatedCursor)
    }

    func testHistoryWindowCapsPaginationBeforeUnboundedEsploraTraversal() async throws {
        let transactions = (1...325).map { Self.outgoingTransaction(txid: Self.txid(at: $0)) }
        let client = FakeBitcoinIndexerClient(
            transactionProvider: { cursor in
                let startIndex = cursor.flatMap { previous in
                    transactions.firstIndex { $0.txid == previous }.map { $0 + 1 }
                } ?? 0

                return Array(transactions.dropFirst(startIndex).prefix(25))
            }
        )

        let history = try await BitcoinTransactionHistorySync(client: client).historyWindow(address: Self.mainnetAddress)

        XCTAssertEqual(client.calls, 12)
        XCTAssertEqual(history.entries.count, 300)
        XCTAssertEqual(history.nextLastSeenTxid, transactions[299].txid)
    }
}

extension BitcoinTransactionHistorySyncTests {
    func testConfirmedAndPendingAccountCursorsAreIndependentAndScopeBound() async throws {
        let wrapped = "3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy"
        let discovery = Self.discovery(wrapped)
        let pending = Self.transaction(
            txid: Self.txid1, fee: 100,
            status: BitcoinEsploraTxStatus(confirmed: false, blockHash: nil, blockHeight: nil, blockTime: nil),
            vin: [Self.input(Self.counterparty, 1_000)], vout: [Self.output(wrapped, 900)]
        )
        let mixedSpend = Self.transaction(
            txid: Self.txid2, fee: 100,
            status: BitcoinEsploraTxStatus(confirmed: true, blockHash: nil, blockHeight: 7, blockTime: 70),
            vin: [Self.input(Self.mainnetAddress, 1_000), Self.input(wrapped, 2_000)],
            vout: [Self.output(Self.mainnetAddress, 200), Self.output(Self.counterparty, 2_700)]
        )
        let previous = Self.transaction(
            txid: Self.txid3, fee: 100,
            status: BitcoinEsploraTxStatus(confirmed: true, blockHash: nil, blockHeight: 6, blockTime: 60),
            vin: [Self.input(Self.counterparty, 1_100)], vout: [Self.output(wrapped, 1_000)]
        )
        let client = FakeBitcoinIndexerClient()
        client.feed = { source, before in
            if source == Self.mainnetAddress {
                XCTAssertNil(before)
                return [mixedSpend]
            }
            XCTAssertEqual(source, wrapped)
            if let before {
                XCTAssertEqual(before, Self.txid2, "Chain cursors never use unconfirmed IDs")
                return [previous]
            }
            return [pending, mixedSpend, previous]
        }
        let sync = BitcoinTransactionHistorySync(client: client)
        func page(_ cursor: String?, scope: String = "wallet1") async throws -> BitcoinTransactionHistoryPage {
            try await sync.accountPage(
                .init(
                    address: Self.mainnetAddress, network: .mainnet, baseURL: nil,
                    discovery: discovery, scope: scope
                ),
                cursor: cursor, limit: 1
            )
        }
        let first = try await page(nil)
        XCTAssertEqual(first.entries.map(\.txid), [Self.txid1])
        XCTAssertEqual(first.entries.first?.amountSats, 900)
        let cursor = try XCTUnwrap(first.nextLastSeenTxid)
        XCTAssertFalse(cursor.contains(wrapped))
        XCTAssertFalse(cursor.contains(Self.mainnetAddress))
        do {
            _ = try await page(cursor, scope: "wallet2")
            XCTFail("A different wallet cannot inherit the cursor")
        } catch {
            XCTAssertEqual(error as? BitcoinTransactionHistoryError, .invalidCursor)
            XCTAssertEqual(client.calls, 2)
        }
        let second = try await page(cursor)
        XCTAssertEqual(second.entries.map(\.txid), [Self.txid2])
        XCTAssertEqual(second.entries.first?.amountSats, 2_700)
        XCTAssertEqual(second.entries.first?.feeSats, 100)
        let last = try await page(XCTUnwrap(second.nextLastSeenTxid))
        XCTAssertEqual(last.entries.map(\.txid), [Self.txid3])
        XCTAssertNil(last.nextLastSeenTxid)
        XCTAssertEqual(client.lastSeenTxids, [nil, nil, nil, nil, Self.txid2])
    }

    func testBoundedFullInternalPageAdvancesToExternalReceiptWithoutDoubleCountingChange() async throws {
        let client = FakeBitcoinIndexerClient()
        let sameBlock = BitcoinEsploraTxStatus(confirmed: true, blockHash: nil, blockHeight: 90, blockTime: 900)
        let change = BitcoinTestWallet.recipient
        let rows = (1...25).map { index in
            Self.transaction(
                txid: Self.txid(at: index), fee: 100, status: sameBlock,
                vin: [Self.input(Self.mainnetAddress, 1_100)], vout: [Self.output(change, 1_000)]
            )
        }
        let receipt = Self.transaction(
            txid: Self.txid1, fee: 100, status: sameBlock,
            vin: [Self.input(Self.counterparty, 2_100)], vout: [Self.output(change, 2_000)]
        )
        client.feed = { source, cursor in
            if let cursor {
                XCTAssertEqual(cursor, rows.last?.txid)
                return source == change ? [receipt] : []
            }
            return rows
        }
        let sync = BitcoinTransactionHistorySync(client: client)
        let first = try await sync.accountPage(
            .init(
                address: Self.mainnetAddress, network: .mainnet, baseURL: nil,
                discovery: Self.discovery(change), scope: "scope"
            ),
            cursor: nil, limit: 100
        )
        XCTAssertTrue(first.entries.isEmpty)
        XCTAssertEqual(client.calls, 2)
        let next = try await sync.accountPage(
            .init(
                address: Self.mainnetAddress, network: .mainnet, baseURL: nil,
                discovery: Self.discovery(change), scope: "scope"
            ),
            cursor: XCTUnwrap(first.nextLastSeenTxid), limit: 100
        )
        XCTAssertEqual(next.entries.map(\.txid), [Self.txid1])
        XCTAssertEqual(next.entries.first?.amountSats, 2_000)
        XCTAssertNil(next.nextLastSeenTxid)
        XCTAssertEqual(client.calls, 4)
    }

    func testConflictingCopiesAndInvalidOwnershipNeverInventAccountTransfers() async throws {
        let change = BitcoinTestWallet.recipient
        let status = BitcoinEsploraTxStatus(confirmed: true, blockHash: nil, blockHeight: 9, blockTime: 90)
        let receipt = Self.transaction(
            txid: Self.txid1, fee: 100, status: status,
            vin: [Self.input(Self.counterparty, 1_100)],
            vout: [Self.output(change, 500), Self.output(Self.mainnetAddress, 500)]
        )
        let conflicting = Self.transaction(
            txid: Self.txid1, fee: 100, status: status,
            vin: [Self.input(Self.counterparty, 2_100)],
            vout: [Self.output(change, 1_500), Self.output(Self.mainnetAddress, 500)]
        )
        let client = FakeBitcoinIndexerClient()
        client.feed = { source, _ in source == change ? [receipt] : [conflicting] }
        let sync = BitcoinTransactionHistorySync(client: client)
        do {
            _ = try await sync.accountPage(
                .init(
                    address: Self.mainnetAddress, network: .mainnet, baseURL: nil,
                    discovery: Self.discovery(change), scope: "account"
                ),
                cursor: nil, limit: 20
            )
            XCTFail("Inconsistent copies of a transaction cannot define the same history row")
        } catch {
            XCTAssertEqual(error as? BitcoinTransactionHistoryError, .inconsistentPage)
        }

        let joint = Self.transaction(
            txid: Self.txid2, fee: 100, status: status,
            vin: [Self.input(Self.mainnetAddress, 1_000), Self.input(Self.counterparty, 2_000)],
            vout: [Self.output(Self.counterparty, 2_900)]
        )
        let wrongFee = Self.transaction(
            txid: Self.txid3, fee: Int64.max, status: status,
            vin: [Self.input(Self.mainnetAddress, 1_000)], vout: [Self.output(Self.counterparty, 900)]
        )
        client.feed = { source, _ in source == change ? [receipt] : [joint, wrongFee, receipt] }
        let safe = try await sync.accountPage(
            .init(
                address: Self.mainnetAddress, network: .mainnet, baseURL: nil,
                discovery: Self.discovery(change), scope: "account"
            ),
            cursor: nil, limit: 20
        )
        XCTAssertEqual(safe.entries.map(\.amountSats), [1_000])
        XCTAssertNil(safe.nextLastSeenTxid)
    }

    private static func discovery(_ address: String) -> BitcoinReceiveDiscoveryResult {
        let item = BitcoinReceiveDiscoveredAddress(
            address: address, index: 0, path: "", confirmedSats: 0,
            mempoolSats: 0, totalSats: 0, txCount: 1, used: true
        )
        return BitcoinReceiveDiscoveryResult(
            addresses: [item], gapLimit: 20, lastUsedIndex: 0, nextReceiveAddress: mainnetAddress,
            nextReceiveIndex: 1, usedAddresses: [item]
        )
    }
}

extension BitcoinTransactionHistorySyncTests {
    private final class FakeBitcoinIndexerClient: BitcoinIndexerClientProtocol {
        private let transactionsResponse: [BitcoinEsploraTransaction]
        private let transactionProvider: ((String?) -> [BitcoinEsploraTransaction])?
        var feed: ((String, String?) -> [BitcoinEsploraTransaction])?
        private(set) var calls = 0
        private(set) var lastAddress: String?
        private(set) var lastBaseURL: String?
        private(set) var lastSeenTxid: String?
        private(set) var lastSeenTxids: [String?] = []

        init(
            transactions: [BitcoinEsploraTransaction] = [],
            transactionProvider: ((String?) -> [BitcoinEsploraTransaction])? = nil
        ) {
            transactionsResponse = transactions
            self.transactionProvider = transactionProvider
        }

        func address(
            address: String,
            network: BitcoinIndexerNetwork,
            baseURL: String?
        ) async throws -> BitcoinEsploraAddress {
            fatalError("Not used")
        }

        func utxos(
            address: String,
            network: BitcoinIndexerNetwork,
            baseURL: String?
        ) async throws -> [BitcoinEsploraUtxo] {
            return []
        }

        func transactions(
            address: String,
            network: BitcoinIndexerNetwork,
            baseURL: String?,
            lastSeenTxid: String?,
            mempool: Bool
        ) async throws -> [BitcoinEsploraTransaction] {
            calls += 1
            lastAddress = address
            lastBaseURL = baseURL
            self.lastSeenTxid = lastSeenTxid
            lastSeenTxids.append(lastSeenTxid)

            return feed?(address, lastSeenTxid) ?? transactionProvider?(lastSeenTxid) ?? transactionsResponse
        }

        func feeEstimates(
            network: BitcoinIndexerNetwork,
            baseURL: String?
        ) async throws -> [String: Double] {
            return [:]
        }

        func broadcastTransaction(
            txHex: String,
            network: BitcoinIndexerNetwork,
            baseURL: String?
        ) async throws -> String {
            return BitcoinTransactionHistorySyncTests.txid1
        }
    }

    private static let mainnetAddress = "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu"
    private static let testnetAddress = "tb1q6rz28mcfaxtmd6v789l9rrlrusdprr9pqcpvkl"
    private static let counterparty = "bc1q6rz28mcfaxtmd6v789l9rrlrusdprr9pkv76kj"
    private static let blockHash = String(repeating: "aa", count: 32)
    private static let txid0 = String(repeating: "00", count: 32)
    private static let txid1 = String(repeating: "11", count: 32)
    private static let txid2 = String(repeating: "22", count: 32)
    private static let txid3 = String(repeating: "33", count: 32)

    private static func txid(at index: Int) -> String {
        let hex = String(index, radix: 16)
        return String(repeating: "0", count: 64 - hex.count) + hex
    }

    private static func outgoingTransaction(txid: String) -> BitcoinEsploraTransaction {
        transaction(
            txid: txid,
            fee: 100,
            vin: [input(mainnetAddress, 1_000)],
            vout: [output(counterparty, 800), output(mainnetAddress, 100)]
        )
    }

    private static func transaction(
        txid: String,
        fee: Int64? = nil,
        status: BitcoinEsploraTxStatus = BitcoinEsploraTxStatus(confirmed: true, blockHash: nil, blockHeight: nil, blockTime: nil),
        vin: [BitcoinEsploraTransactionInput],
        vout: [BitcoinEsploraTransactionOutput]
    ) -> BitcoinEsploraTransaction {
        BitcoinEsploraTransaction(
            txid: txid,
            status: status,
            fee: fee,
            vin: vin,
            vout: vout
        )
    }

    private static func input(_ address: String, _ value: Int64) -> BitcoinEsploraTransactionInput {
        BitcoinEsploraTransactionInput(prevout: output(address, value))
    }

    private static func output(_ address: String, _ value: Int64) -> BitcoinEsploraTransactionOutput {
        BitcoinEsploraTransactionOutput(scriptPubKeyAddress: address, value: value)
    }
}
