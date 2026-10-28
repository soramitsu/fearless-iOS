import RobinHood
import XCTest
@testable import fearless

final class RelayValidatorMergeFailureTests: XCTestCase {
    func testEveryRequiredAllValidatorDependencyFailurePropagates() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        for failing in 0 ..< 5 {
            let all = fixture.result([validator])
            let era = fixture.result(EraStakersInfo(activeEra: 10, validators: [validator]))
            let engine: RewardCalculatorEngineProtocol = RewardEngineFixture.relay(validators: [validator])
            let rewards = fixture.result(engine)
            let slashes = fixture.result([StorageResponse<[UnappliedSlash]>]())
            let identities = fixture.result([String: AccountIdentity]())
            let error = NSError(domain: "dependency", code: failing)
            switch failing {
            case 0: all.result = .failure(error)
            case 1: era.result = .failure(error)
            case 2: rewards.result = .failure(error)
            case 3: slashes.result = .failure(error)
            default: identities.result = .failure(error)
            }
            let operation = fixture.factory().createAllValidatorsMergeOperation(
                dependingOn: all, electedValidatorOperation: era, rewardOperation: rewards,
                maxNominatorsOperation: fixture.result(1), slashesOperation: slashes,
                identitiesOperation: identities
            )
            operation.start()
            XCTAssertThrowsError(try XCTUnwrap(operation.result).get()) { received in
                XCTAssertEqual((received as NSError).domain, "dependency")
                XCTAssertEqual((received as NSError).code, failing)
            }
        }
    }

    func testEveryRequiredElectedValidatorDependencyFailurePropagates() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        for failing in 0 ..< 4 {
            let era = fixture.result(EraStakersInfo(activeEra: 10, validators: [validator]))
            let engine: RewardCalculatorEngineProtocol = RewardEngineFixture.relay(validators: [validator])
            let rewards = fixture.result(engine)
            let slashes = fixture.result([StorageResponse<[UnappliedSlash]>]())
            let identities = fixture.result([String: AccountIdentity]())
            let error = NSError(domain: "dependency", code: failing)
            switch failing {
            case 0: era.result = .failure(error)
            case 1: rewards.result = .failure(error)
            case 2: slashes.result = .failure(error)
            default: identities.result = .failure(error)
            }
            let operation = fixture.factory().createElectedValidatorsMergeOperation(
                dependingOn: era, rewardOperation: rewards, maxNominatorsOperation: fixture.result(1),
                slashesOperation: slashes, identitiesOperation: identities
            )
            operation.start()
            XCTAssertThrowsError(try XCTUnwrap(operation.result).get()) { received in
                XCTAssertEqual((received as NSError).domain, "dependency")
                XCTAssertEqual((received as NSError).code, failing)
            }
        }
    }
}
