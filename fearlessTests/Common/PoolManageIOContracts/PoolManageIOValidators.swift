import RobinHood
import XCTest
@testable import fearless

final class PoolManageIOValidators: ValidatorOperationFactoryProtocolStub, @unchecked Sendable {
    var electedFailure: Error?
    var nominationFailure: Error?
    var selected: Nomination?
    var accounts: [Data] = []
    var electedRequests = 0
    var nominations: [BaseOperation<Nomination?>] = []

    override func allElectedOperation() -> CompoundOperationWrapper<[ElectedValidatorInfo]> {
        electedRequests += 1
        let failure = electedFailure
        return CompoundOperationWrapper(targetOperation: ClosureOperation {
            if let failure { throw failure }
            return []
        })
    }

    override func nomination(accountId: AccountId) -> CompoundOperationWrapper<Nomination?> {
        accounts.append(accountId)
        let value = selected
        let failure = nominationFailure
        let operation = ClosureOperation<Nomination?> {
            if let failure { throw failure }
            return value
        }
        nominations.append(operation)
        return CompoundOperationWrapper(targetOperation: operation)
    }
}
