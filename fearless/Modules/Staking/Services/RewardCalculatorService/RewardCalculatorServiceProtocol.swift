import Foundation
import RobinHood

protocol RewardCalculatorServiceProtocol: ApplicationServiceProtocol {
    func fetchCalculatorOperation() -> BaseOperation<RewardCalculatorEngineProtocol>
}

/// What a request still waiting on a staking service completes with when the service cannot answer it: an
/// operation awaiting the answer would otherwise never finish.
enum StakingServiceError: Error {
    /// The service was stopped, or released, before it had anything to answer with.
    case stopped
}
