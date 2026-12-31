import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

/// While one chain change waits for the registry, the others must not take the shared threads that
/// the registry itself needs to answer.
@MainActor
final class AccountInfoSubscriptionQueueTests: XCTestCase {
    func testManyChainChangesBehindASlowRegistryLeaveTheSharedThreadsFree() {
        let changes = 200
        let registry = SlowAccountInfoRegistry()
        let service = AccountInfoUpdatingService(
            selectedAccount: AccountInfoSubscriptionFixture.wallet(),
            chainRegistry: registry,
            remoteSubscriptionService: AccountInfoRemoteProbe(),
            ethereumRemoteSubscriptionService: AccountInfoRemoteProbe(),
            logger: nil,
            eventCenter: AccountInfoEventProbe(),
            environment: AccountInfoUpdatingEnvironment(launch: { _ in })
        )
        service.setup()

        let finished = expectation(description: "Every chain change was handled")
        finished.expectedFulfillmentCount = changes
        for index in 0 ..< changes {
            registry.deliver(
                [.update(newItem: AccountInfoSubscriptionFixture.chain("slow-\(index)"))]
            ) { finished.fulfill() }
        }
        wait(for: [registry.entered], timeout: 10)

        let other = expectation(description: "Other work on the shared threads runs")
        DispatchQueue.global().async { other.fulfill() }
        let result = XCTWaiter().wait(for: [other], timeout: 5)
        let handling = registry.handling

        registry.open()
        wait(for: [finished], timeout: 60)
        service.throttle()

        XCTAssertEqual(result, .completed, "Chain changes took every shared thread")
        XCTAssertEqual(handling, 1)
    }
}

private final class SlowAccountInfoRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    let entered = XCTestExpectation(description: "A chain change is waiting for the registry")
    private let gate = NSCondition()
    private var isOpen = false
    private var active = 0
    private var target: (queue: DispatchQueue, handler: ([DataProviderChange<ChainModel>]) -> Void)?
    var handling: Int { gate.withLock { active } }

    override var availableChainIds: Set<String>? {
        gate.withLock {
            if !isOpen { entered.fulfill() }
            while !isOpen { gate.wait() }
        }
        return []
    }

    override func chainsSubscribe(
        _: AnyObject,
        runningInQueue: DispatchQueue,
        updateClosure: @escaping ([DataProviderChange<ChainModel>]) -> Void
    ) {
        target = (runningInQueue, updateClosure)
    }

    override func chainsUnsubscribe(_: AnyObject) {}

    func deliver(_ changes: [DataProviderChange<ChainModel>], completion: @escaping () -> Void) {
        guard let target else { return completion() }
        target.queue.async { [self] in
            gate.withLock { active += 1 }
            target.handler(changes)
            gate.withLock { active -= 1 }
            completion()
        }
    }

    func open() {
        gate.withLock {
            isOpen = true
            gate.broadcast()
        }
    }
}
