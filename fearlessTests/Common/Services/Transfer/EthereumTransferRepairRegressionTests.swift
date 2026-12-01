import XCTest
import Web3
@testable import fearless

@MainActor
final class EthereumTransferRepairRegressionTests: EthereumTransferTestCase {
    func testTokenSubmissionUsesTheQueriedPriorityFee() async throws {
        let context = try fixture()
        _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer(.erc20))
        let envelope = try context.broadcast()
        XCTAssertEqual(try envelope.number(2), 3)
        XCTAssertEqual(try envelope.number(3), 100)
        XCTAssertEqual(context.provider.requests.filter { $0.method == "eth_maxPriorityFeePerGas" }.count, 1)
    }

    func testWalletConnectEstimateAndSignedEnvelopeCarryTheSameAccessList() async throws {
        let context = try fixture()
        var transaction = try context.transaction()
        let address = try EthereumAddress(hex: EthereumTransferFixture.contract, eip55: false)
        let storageKey = EthereumData(Array(repeating: 0x44, count: 32))
        transaction.accessList[address] = [storageKey]
        _ = try await context.service.send(transaction: transaction, chain: EthereumTransferFixture.chain())
        let list = try XCTUnwrap(context.call()["accessList"] as? [[String: Any]])
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?["address"] as? String, address.hex(eip55: false))
        XCTAssertEqual(list.first?["storageKeys"] as? [String], [storageKey.hex()])
        let envelope = try context.broadcast()
        XCTAssertEqual(try envelope.number(2), 3)
        XCTAssertEqual(envelope.fields[8].array?.count, 1)
    }

    func testUnsupportedAccessListCannotBeSilentlyDowngradedToLegacy() async throws {
        let context = try fixture()
        var transaction = try context.transaction()
        let address = try EthereumAddress(hex: EthereumTransferFixture.contract, eip55: false)
        transaction.accessList[address] = []
        context.provider.reply(
            "eth_maxPriorityFeePerGas",
            with: .failure(EthereumTransferProbeError.rpc("unsupported"))
        )
        do {
            _ = try await context.service.send(transaction: transaction, chain: EthereumTransferFixture.chain())
            XCTFail("Unsupported access list must be rejected")
        } catch TransferServiceError.transferFailed {}
        XCTAssertFalse(context.provider.requests.contains { $0.method == "eth_sendRawTransaction" })
    }

    func testWalletConnectWithoutAccessListCanUseLegacyWhenPriorityRpcIsUnsupported() async throws {
        let context = try fixture()
        context.provider.reply(
            "eth_maxPriorityFeePerGas",
            with: .failure(EthereumTransferProbeError.rpc("unsupported"))
        )
        _ = try await context.service.send(
            transaction: context.transaction(),
            chain: EthereumTransferFixture.chain("137")
        )
        let envelope = try context.broadcast()
        XCTAssertFalse(envelope.typed)
        XCTAssertEqual(try envelope.chainId(), 137)
        XCTAssertEqual(try envelope.number(1), 100)
        XCTAssertEqual(envelope.value, 12345)
        XCTAssertEqual(envelope.data, [0xDE, 0xAD])
        XCTAssertEqual(try envelope.signer(), context.sender)
    }

    func testCancellationDuringTokenGasReadPreventsBroadcast() async throws {
        let context = try fixture()
        let held = expectation(description: "token gas held")
        context.provider.holdNext("eth_estimateGas") { held.fulfill() }
        let task = Task { try await context.service.submit(transfer: EthereumTransferFixture.transfer(.erc20)) }
        await fulfillment(of: [held], timeout: 3)
        task.cancel()
        context.provider.releaseHeld(.success("0x5208"))
        do {
            _ = try await task.value
            XCTFail("Cancelled token transfer must fail")
        } catch is CancellationError {}
        XCTAssertFalse(context.provider.requests.contains { $0.method == "eth_sendRawTransaction" })
        XCTAssertFalse(context.provider.requests.contains { $0.method == "eth_maxPriorityFeePerGas" })
    }

    func testCancellationDuringWalletConnectNonceReadPreventsBroadcast() async throws {
        let context = try fixture()
        let held = expectation(description: "WalletConnect nonce held")
        context.provider.holdNext("eth_getTransactionCount") { held.fulfill() }
        let transaction = try context.transaction()
        let task = Task {
            try await context.service.send(transaction: transaction, chain: EthereumTransferFixture.chain())
        }
        await fulfillment(of: [held], timeout: 3)
        task.cancel()
        context.provider.releaseHeld(.success("0x7"))
        do {
            _ = try await task.value
            XCTFail("Cancelled WalletConnect transfer must fail")
        } catch is CancellationError {}
        XCTAssertEqual(context.provider.requests.map(\.method), ["eth_getTransactionCount"])
    }

    func testPriorityCancellationCannotBecomeLegacySuccess() async throws {
        let context = try fixture()
        context.provider.reply("eth_maxPriorityFeePerGas", with: .failure(CancellationError()))
        do {
            _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer())
            XCTFail("Cancellation must not select a legacy transaction")
        } catch is CancellationError {}
        XCTAssertFalse(context.provider.requests.contains { $0.method == "eth_sendRawTransaction" })
    }

    func testOldStreamErrorsCannotReachAReplacedListener() async throws {
        let context = try fixture()
        let old = EthereumTransferListener()
        let current = EthereumTransferListener()
        let ready = expectation(description: "current fee")
        current.onEvent = { ready.fulfill() }
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: old)
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: current)
        context.provider.emit(.failure(EthereumTransferProbeError.rpc("obsolete")), id: "subscription-1")
        context.provider.emit(.success(EthereumTransferFixture.head()), id: "subscription-2")
        await fulfillment(of: [ready], timeout: 3)
        XCTAssertTrue(old.errors.isEmpty)
        XCTAssertTrue(old.fees.isEmpty)
        XCTAssertEqual(current.fees, [903_000])
    }

    func testLateAcknowledgementAfterServiceDeinitIsDisposed() throws {
        let context = try fixture()
        context.provider.holdAcknowledgement = true
        var service: EthereumTransferService? = EthereumTransferService(
            ws: Web3(provider: context.provider).eth, privateKey: context.key, senderAddress: context.sender
        )
        let listener = EthereumTransferListener()
        service?.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        weak var weakService = service
        service = nil
        XCTAssertNil(weakService)
        context.provider.acknowledge()
        XCTAssertEqual(context.provider.unsubscribed, ["subscription-1"])
    }

    func testNewerHeadSupersedesAnOlderHeldQuoteOnTheSameSubscription() async throws {
        let context = try fixture()
        let listener = EthereumTransferListener()
        let held = expectation(description: "old head gas held")
        let current = expectation(description: "new head quote")
        context.provider.holdNext("eth_estimateGas") { held.fulfill() }
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        context.provider.emit(.success(EthereumTransferFixture.head()))
        await fulfillment(of: [held], timeout: 3)
        listener.onEvent = { current.fulfill() }
        context.provider.emit(.success(EthereumTransferFixture.head(baseFee: "0x32")))
        await fulfillment(of: [current], timeout: 3)
        let stale = expectation(description: "obsolete old quote")
        stale.isInverted = true
        listener.onEvent = { stale.fulfill() }
        context.provider.releaseHeld(.success("0x5208"))
        await fulfillment(of: [stale], timeout: 0.5)
        XCTAssertEqual(listener.fees, [1_113_000])
        XCTAssertTrue(listener.errors.isEmpty)
    }

    func testListenerCanSynchronouslyUnsubscribeDuringDelivery() throws {
        let context = try fixture()
        let listener = EthereumTransferListener()
        listener.onEvent = { context.service.unsubscribe() }
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        context.provider.emit(.success(EthereumTransferFixture.head(baseFee: nil)))
        context.provider.emit(.failure(EthereumTransferProbeError.rpc("after cancellation")))
        XCTAssertEqual(listener.errors.count, 1)
        XCTAssertEqual(context.provider.unsubscribed, ["subscription-1"])
    }

    func testCancelledHttpFallbackCannotDeliverAHeldFee() async throws {
        let context = try fixture(httpOnly: true)
        let listener = EthereumTransferListener()
        let held = expectation(description: "fallback gas held")
        let stale = expectation(description: "cancelled fallback")
        stale.isInverted = true
        listener.onEvent = { stale.fulfill() }
        context.provider.holdNext("eth_estimateGas") { held.fulfill() }
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        await fulfillment(of: [held], timeout: 3)
        context.service.unsubscribe()
        context.provider.releaseHeld(.success("0x5208"))
        await fulfillment(of: [stale], timeout: 0.5)
        XCTAssertTrue(listener.fees.isEmpty)
        XCTAssertTrue(listener.errors.isEmpty)
    }

    func testOfflineInvalidDecimalChainCannotProduceASignature() throws {
        let context = try fixture()
        XCTAssertThrowsError(
            try context.service
                .sign(transaction: context.transaction(), chain: EthereumTransferFixture.chain("not-a-chain"))
        )
        XCTAssertTrue(context.provider.requests.isEmpty)
    }

    func testCapturedAddressCannotBorrowAnotherPrivateKey() throws {
        let context = try fixture()
        let service = EthereumTransferService(
            ws: Web3(provider: context.provider).eth, privateKey: context.key,
            senderAddress: EthereumTransferFixture.receiver
        )
        var transaction = try context.transaction()
        transaction.from = try EthereumAddress(hex: EthereumTransferFixture.receiver, eip55: false)
        XCTAssertThrowsError(try service.sign(transaction: transaction, chain: EthereumTransferFixture.chain()))
        XCTAssertTrue(context.provider.requests.isEmpty)
    }

    func testIndependentPublishedLegacyRecoveryVector() throws {
        // Published EIP-155 example, independently recovered with ethers 6.17.0.
        // https://eips.ethereum.org/EIPS/eip-155
        let signed = try EthereumTransferEnvelope(
            hex:
            "0xf86c098504a817c800825208943535353535353535353535353535353535353535880de0b6b3a764000080" +
                "25a028ef61340bd939bc2195fe537567866003e1a15d3c71ff63e1590620aa636276a067cbe9d8997f761aec" +
                "b703304b3800ccf555c9f3dc64214b297fb1966a3b6d83"
        )
        XCTAssertEqual(try signed.signer(), "0x9d8a62f656a8d1615c1294fd71e9cfb3e4855a4f")
        XCTAssertEqual(try signed.chainId(), 1)
    }

    func testIndependentTypedNativeRecoveryVector() throws {
        // offline ethers public-scalar vector; generated and recovered independently with ethers 6.17.0.
        let signed = try EthereumTransferEnvelope(
            hex:
            "0x02f86783aa36a707036482520894222222222222222222222222222222222222222282303980c001a022f4" +
                "b07ed487e0afcb73b09fb85477a1155a7107fc144df775b19591fb173c21a01d16e527857518dc48759299f6" +
                "2460af8da2d8191acc20254fecd26f81dd398c"
        )
        XCTAssertEqual(try signed.signer(), "0x7e5f4552091a69125d5dfcb7b8c2659029395bdf")
        XCTAssertEqual(try signed.chainId(), 11_155_111)
    }

    func testIndependentTypedDataSecondSignerRecoveryVector() throws {
        // offline ethers public-scalar vector; generated and recovered independently with ethers 6.17.0.
        let signed = try EthereumTransferEnvelope(
            hex:
            "0x02f86783aa36a70703648252089422222222222222222222222222222222222222228082deadc001a0ab9d" +
                "aeb0d0b1acdd118045c0ba4dd1b613176a4260fa88330da2087421973ed7a025b3488bb34748240a605e76f7" +
                "85cb0c1144f2ff1a0bd8ce0bf4e0e3d1872790"
        )
        XCTAssertEqual(try signed.signer(), "0x2b5ad5c4795c026514f8317c7a215e218dccd6cf")
        XCTAssertEqual(try signed.chainId(), 11_155_111)
    }

    func testIndependentTypedAccessListRecoveryVector() throws {
        // offline ethers public-scalar vector; generated and recovered independently with ethers 6.17.0.
        let signed = try EthereumTransferEnvelope(
            hex:
            "0x02f8a083aa36a707036482753094222222222222222222222222222222222222222282303980f838f79433" +
                "33333333333333333333333333333333333333e1a04444444444444444444444444444444444444444444444" +
                "44444444444444444401a080535d8c69c57d0adfb22377d7af4cf16659fcc9969a81d1b38dc2e0d95652d3a0" +
                "39788202b5c9bd54d458c94f9b0b27b362b682944ada1ce81ba678626294fbe1"
        )
        XCTAssertEqual(try signed.signer(), "0x7e5f4552091a69125d5dfcb7b8c2659029395bdf")
        XCTAssertEqual(try signed.chainId(), 11_155_111)
    }
}
