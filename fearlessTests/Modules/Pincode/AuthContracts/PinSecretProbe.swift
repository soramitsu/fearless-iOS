import Foundation
import SoraKeystore
import XCTest
@testable import fearless

final class PinSecretProbe: SecretStoreManagerProtocol {
    struct Save {
        let value: String?
        let tag: String
        let queue: DispatchQueue
        var reply: ((Bool) -> Void)?
    }

    struct Load {
        let tag: String
        let queue: DispatchQueue
        var reply: ((SecretDataRepresentable?) -> Void)?
    }

    private let lock = NSLock()
    private var writes: [Save] = []
    private var reads: [Load] = []
    private var checked = 0
    private var removed = 0
    var saves: [Save] { lock.withLock { writes } }
    var loads: [Load] { lock.withLock { reads } }
    var checkCount: Int { lock.withLock { checked } }
    var removeCount: Int { lock.withLock { removed } }

    func saveSecret(
        _ secret: SecretDataRepresentable, for identifier: String, completionQueue: DispatchQueue,
        completionBlock: @escaping (Bool) -> Void
    ) {
        lock.withLock {
            writes.append(Save(
                value: secret.toUTF8String(), tag: identifier, queue: completionQueue, reply: completionBlock
            ))
        }
    }

    func loadSecret(
        for identifier: String, completionQueue: DispatchQueue,
        completionBlock: @escaping (SecretDataRepresentable?) -> Void
    ) {
        lock.withLock { reads.append(Load(tag: identifier, queue: completionQueue, reply: completionBlock)) }
    }

    func finishSave(_ result: Bool, at index: Int = 0) throws -> XCTestExpectation {
        let call = try lock.withLock { () throws -> Save in
            let value = try XCTUnwrap(writes.indices.contains(index) ? writes[index] : nil)
            _ = try XCTUnwrap(value.reply)
            writes[index].reply = nil
            return value
        }
        let delivered = XCTestExpectation(description: "Secret save callback delivered")
        call.queue.async { call.reply?(result); delivered.fulfill() }
        return delivered
    }

    func finishLoad(_ result: SecretDataRepresentable?, at index: Int = 0) throws -> XCTestExpectation {
        let call = try lock.withLock { () throws -> Load in
            let value = try XCTUnwrap(reads.indices.contains(index) ? reads[index] : nil)
            _ = try XCTUnwrap(value.reply)
            reads[index].reply = nil
            return value
        }
        let delivered = XCTestExpectation(description: "Secret load callback delivered")
        call.queue.async { call.reply?(result); delivered.fulfill() }
        return delivered
    }

    func checkSecret(for _: String) -> Bool {
        lock.withLock { checked += 1 }
        return false
    }

    func checkSecret(
        for identifier: String, completionQueue: DispatchQueue, completionBlock: @escaping (Bool) -> Void
    ) {
        let result = checkSecret(for: identifier)
        completionQueue.async { completionBlock(result) }
    }

    func removeSecret(for _: String, completionQueue: DispatchQueue, completionBlock: @escaping (Bool) -> Void) {
        lock.withLock { removed += 1 }
        completionQueue.async { completionBlock(false) }
    }
}

final class PinBiometryProbe: BiometryAuthProtocol {
    struct Request {
        let reason: String
        let queue: DispatchQueue
        var reply: ((Bool) -> Void)?
    }

    var availableBiometryType: AvailableBiometryType
    private let lock = NSLock()
    private var recorded: [Request] = []
    var requests: [Request] { lock.withLock { recorded } }

    init(_ type: AvailableBiometryType = .none) { availableBiometryType = type }

    func authenticate(
        localizedReason: String, completionQueue: DispatchQueue, completionBlock: @escaping (Bool) -> Void
    ) {
        lock.withLock {
            recorded.append(Request(reason: localizedReason, queue: completionQueue, reply: completionBlock))
        }
    }

    func finish(_ result: Bool, at index: Int = 0) throws -> XCTestExpectation {
        let call = try lock.withLock { () throws -> Request in
            let value = try XCTUnwrap(recorded.indices.contains(index) ? recorded[index] : nil)
            _ = try XCTUnwrap(value.reply)
            recorded[index].reply = nil
            return value
        }
        let delivered = XCTestExpectation(description: "Biometry callback delivered")
        call.queue.async { call.reply?(result); delivered.fulfill() }
        return delivered
    }
}
