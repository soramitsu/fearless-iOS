import Foundation
import XCTest
import Web3
import SSFModels
@testable import fearless

final class EthereumTransferFixture {
    static let receiver = "0x" + String(repeating: "22", count: 20)
    static let contract = "0x" + String(repeating: "33", count: 20)
    static let hash = "0x" + String(repeating: "ab", count: 32)
    let provider = EthereumTransferProvider()
    let key: EthereumPrivateKey
    let service: EthereumTransferService
    var sender: String {
        key.address.hex(eip55: false)
    }

    init(scalar: UInt8 = 1, httpOnly: Bool = false) throws {
        // Public scalar test vectors; the injected provider has no network transport.
        key = try EthereumPrivateKey(privateKey: Array(repeating: 0, count: 31) + [scalar])
        let transport: Web3Provider = httpOnly ? EthereumTransferHTTPProvider(probe: provider) : provider
        service = EthereumTransferService(
            ws: Web3(provider: transport).eth,
            privateKey: key,
            senderAddress: key.address.hex(eip55: false)
        )
    }

    static func chain(_ id: String = "11155111") -> ChainModel {
        ChainModel(
            rank: nil, disabled: false, chainId: id, paraId: nil, name: "Synthetic Ethereum",
            xcm: nil, nodes: [], addressPrefix: 0, icon: nil, options: [.ethereum, .testnet],
            iosMinAppVersion: nil, identityChain: nil
        )
    }

    static func asset(_ type: EthereumAssetType? = .normal, precision: UInt16 = 18) -> AssetModel {
        AssetModel(
            id: type == .normal ? "native" : contract, name: "Synthetic asset", symbol: "TEST",
            precision: precision, isUtility: type == .normal, isNative: type == .normal, ethereumType: type
        )
    }

    static func transfer(
        _ type: EthereumAssetType? = .normal,
        amount: BigUInt = 12345,
        receiver: String = receiver,
        chainId: String = "11155111"
    ) -> Transfer {
        Transfer(
            chainAsset: ChainAsset(chain: chain(chainId), asset: asset(type)),
            amount: amount, receiver: receiver, tip: nil, appId: nil
        )
    }

    func transaction() throws -> EthereumTransaction {
        try EthereumTransaction(
            nonce: 7, gasPrice: 100, maxFeePerGas: 100, maxPriorityFeePerGas: 3,
            gasLimit: 21000, from: key.address,
            to: EthereumAddress(hex: Self.receiver, eip55: false), value: 12345,
            data: EthereumData([0xDE, 0xAD]), transactionType: .eip1559
        )
    }

    func reviewedQuote(
        for transaction: EthereumTransaction,
        chain: ChainModel
    ) throws -> WalletConnectEthereumTransactionQuote {
        let from = try XCTUnwrap(transaction.from)
        let to = try XCTUnwrap(transaction.to)
        let fee: WalletConnectEthereumTransactionQuote.Fee
        switch transaction.transactionType {
        case .legacy:
            fee = try .legacy(gasPrice: XCTUnwrap(transaction.gasPrice).quantity)
        case .eip1559:
            fee = try .eip1559(
                maxFeePerGas: XCTUnwrap(transaction.maxFeePerGas).quantity,
                maxPriorityFeePerGas: XCTUnwrap(transaction.maxPriorityFeePerGas).quantity
            )
        default:
            throw WalletConnectRequestError.unsupported
        }
        return try WalletConnectEthereumTransactionQuote(
            chainId: WalletConnectEthereumChainId.value(of: chain),
            from: Data(from.rawAddress),
            to: Data(to.rawAddress),
            value: XCTUnwrap(transaction.value).quantity,
            data: Data(transaction.data.bytes),
            nonce: XCTUnwrap(transaction.nonce).quantity,
            gasLimit: XCTUnwrap(transaction.gasLimit).quantity,
            fee: fee,
            tokenCall: nil
        )
    }

    func call() throws -> [String: Any] {
        let request = try XCTUnwrap(provider.requests.last { $0.method == "eth_estimateGas" })
        return try XCTUnwrap(request.params.first as? [String: Any])
    }

    func broadcast() throws -> EthereumTransferEnvelope {
        let request = try XCTUnwrap(provider.requests.last { $0.method == "eth_sendRawTransaction" })
        return try EthereumTransferEnvelope(hex: XCTUnwrap(request.params.first as? String))
    }

    /// The hash of the last broadcast transaction: keccak-256 of its signed encoding.
    func broadcastHash() throws -> String {
        let request = try XCTUnwrap(provider.requests.last { $0.method == "eth_sendRawTransaction" })
        let raw = try EthereumData(ethereumValue: .string(XCTUnwrap(request.params.first as? String))).bytes
        return try Data(raw).keccak256().toHex(includePrefix: true)
    }

    static func abi(amount: BigUInt, receiver: String = receiver) -> String {
        let value = String(amount, radix: 16)
        return "0xa9059cbb" + String(repeating: "0", count: 24) + receiver.dropFirst(2) +
            String(repeating: "0", count: 64 - value.count) + value
    }

    static func head(baseFee: String? = "0x28") -> [String: Any] {
        var result: [String: Any] = [
            "parentHash": hash, "sha3Uncles": hash, "transactionsRoot": hash, "stateRoot": hash,
            "receiptsRoot": hash, "miner": receiver, "difficulty": "0x0", "extraData": "0x",
            "gasLimit": "0x5208", "gasUsed": "0x0", "timestamp": "0x1"
        ]
        result["baseFeePerGas"] = baseFee
        return result
    }

    func close() {
        service.unsubscribe()
        provider.close()
    }
}

final class EthereumTransferListener: TransferFeeEstimationListener {
    private let lock = NSLock()
    private var receivedFees: [BigUInt] = []
    private var receivedErrors: [Error] = []
    var onEvent: (() -> Void)?
    var fees: [BigUInt] {
        lock.withLock { receivedFees }
    }

    var errors: [Error] {
        lock.withLock { receivedErrors }
    }

    func didReceiveFee(fee: BigUInt) {
        lock.withLock { receivedFees.append(fee) }
        onEvent?()
    }

    func didReceiveFeeError(feeError: Error) {
        lock.withLock { receivedErrors.append(feeError) }
        onEvent?()
    }
}

@MainActor
class EthereumTransferTestCase: XCTestCase {
    private var fixtures: [EthereumTransferFixture] = []

    func fixture(scalar: UInt8 = 1, httpOnly: Bool = false) throws -> EthereumTransferFixture {
        let result = try EthereumTransferFixture(scalar: scalar, httpOnly: httpOnly)
        fixtures.append(result)
        return result
    }

    override func setUp() {
        super.setUp()
        EvmPendingSendTestJournal.reset()
    }

    override func tearDown() {
        fixtures.forEach { $0.close() }
        fixtures.removeAll()
        EvmPendingSendTestJournal.reset()
        super.tearDown()
    }

    func expectRPCFailure(_ operation: () async throws -> Void, message: String) async {
        do {
            try await operation()
            XCTFail("Expected the injected RPC failure")
        } catch {
            XCTAssertEqual(error as? EthereumTransferProbeError, .rpc(message))
        }
    }
}
